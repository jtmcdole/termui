import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter/services.dart'
    show
        Clipboard,
        ClipboardData,
        HardwareKeyboard,
        KeyDownEvent,
        KeyEvent,
        KeyRepeatEvent,
        KeyUpEvent,
        LogicalKeyboardKey,
        MethodCall,
        MethodChannel,
        MissingPluginException,
        PlatformException;
import 'package:material_ui/material_ui.dart';
import 'package:termui/terminal/event.dart' as ev;
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart'
    show SessionSummary;
import 'package:termui_flutter/termui_flutter.dart';

import '../automation/automation_models.dart';
import '../file_drop_bridge.dart';
import '../font_loader.dart';
import '../fonts/system_font_models.dart';
import '../settings_storage.dart';
import '../shader_editor/shader_editor_controller.dart';
import '../shader_editor/shader_editor_pane.dart';
import '../workspace/cli_shader_state.dart';
import '../workspace/fterm_pane_controller.dart';
import '../workspace/fterm_workspace_controller.dart';
import '../workspace/local_host_driver.dart';
import '../workspace/split_tree_model.dart';
import '../workspace/tab_color_palette.dart';
import '../workspace/tab_shader_rules.dart';
import 'fterm_overlays.dart';
import 'fterm_perf_hud.dart';
import 'fterm_shortcut_dispatcher.dart';
import 'linux_window_chrome.dart';
import 'remote_connection_chrome.dart';
import 'settings/auto_shader_rule_dialog.dart' show showPinTabShaderDialog;
import 'settings/settings_primitives.dart'
    show
        BlenderButton,
        ftermPopupMenuAnimationStyle,
        settingsContrastingOnColor;
import 'tab_color_menu_entry.dart';
import 'tab_shader_menu_entry.dart';
import 'window_chrome_state.dart';
import 'windows_window_chrome.dart';

/// Root Flutter shell hosting the 28px tab bar, recursive binary split trees
/// of [TerminalSurface] panes sharing one [GlyphAtlasController], and overlays.
final class FtermShellScaffold extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Monospace cell point size passed to the shared [GlyphAtlasController].
  final double fontSize;

  /// External URL launcher invoked on `Ctrl/Cmd+Click`.
  final UrlOpener onOpenUrl;

  /// Native file picker invoked from the Connect overlay for custom TLS CA certs.
  final TlsCaFilePicker onPickTlsCaFile;

  /// Optional platform override for testing macOS vs Linux/Windows chrome.
  final TargetPlatform? platformOverride;

  /// Optional Web polarity override for testing Web vs Desktop behavior.
  final bool? isWebOverride;

  /// Optional drag-over indicator shown during file drag-and-drop hover.
  final bool isDraggingOverFiles;

  /// Creates the main `fterm` workspace scaffold.
  const FtermShellScaffold({
    super.key,
    required this.workspace,
    required this.onOpenUrl,
    this.onPickTlsCaFile = pickTlsCaCertificatePath,
    this.fontSize = 13.0,
    this.platformOverride,
    this.isWebOverride,
    this.isDraggingOverFiles = false,
  });

  @override
  State<FtermShellScaffold> createState() => _FtermShellScaffoldState();
}

sealed class _TabContextAction {
  const _TabContextAction();
}

final class _SaveShaderTabAction extends _TabContextAction {
  const _SaveShaderTabAction();
}

final class _SaveShaderAsTabAction extends _TabContextAction {
  const _SaveShaderAsTabAction();
}

final class _CopyShaderSourceTabAction extends _TabContextAction {
  const _CopyShaderSourceTabAction();
}

final class _PreviewSoloTabAction extends _TabContextAction {
  const _PreviewSoloTabAction();
}

final class _PreviewBlendTabAction extends _TabContextAction {
  const _PreviewBlendTabAction();
}

final class _PreviewOffTabAction extends _TabContextAction {
  const _PreviewOffTabAction();
}

final class _SetTabColorAction extends _TabContextAction {
  final String name;
  final int argb;

  const _SetTabColorAction(this.name, this.argb);
}

final class _ClearTabColorAction extends _TabContextAction {
  const _ClearTabColorAction();
}

final class _GroupTabsByColorAction extends _TabContextAction {
  const _GroupTabsByColorAction();
}

final class _CustomizeTabColorsAction extends _TabContextAction {
  const _CustomizeTabColorsAction();
}

final class _DisableTabShaderAction extends _TabContextAction {
  const _DisableTabShaderAction();
}

final class _ClearTabShaderAction extends _TabContextAction {
  const _ClearTabShaderAction();
}

final class _PinCustomTabShaderAction extends _TabContextAction {
  const _PinCustomTabShaderAction();
}

final class _CustomizeTabShadersAction extends _TabContextAction {
  const _CustomizeTabShadersAction();
}

final class _RenameTabAction extends _TabContextAction {
  const _RenameTabAction();
}

final class _CloseTabAction extends _TabContextAction {
  const _CloseTabAction();
}

sealed class _NewTabMenuAction {
  const _NewTabMenuAction();
}

final class _NewLocalShellMenuAction extends _NewTabMenuAction {
  const _NewLocalShellMenuAction();
}

final class _SpawnRemoteShellMenuAction extends _NewTabMenuAction {
  final RemoteSessionRef sessionRef;

  const _SpawnRemoteShellMenuAction(this.sessionRef);
}

final class _OpenSessionsPickerMenuAction extends _NewTabMenuAction {
  const _OpenSessionsPickerMenuAction();
}

enum _CaptionStyle { none, gtk, windows }

final class _FtermShellScaffoldState extends State<FtermShellScaffold>
    with WidgetsBindingObserver {
  static const double tabBarHeight = 28.0;
  static const double leftRailWidth = 172.0;
  static const double macOsTrafficLightInset = 72.0;
  static const MethodChannel _windowChannel = MethodChannel('fterm/window');
  static const Duration _windowBoundsMetricsDebounce = Duration(
    milliseconds: 350,
  );

  GlyphAtlasController? _atlasController;
  Timer? _windowBoundsDebounceTimer;
  bool _inNativeSizeMove = false;
  WindowChromeState _chrome = WindowChromeState.initial;
  WindowsWindowDecorationMode? _nativeWindowsMode;
  bool _windowsModeRequestInFlight = false;
  late FtermShortcutDispatcher _shortcutDispatcher;
  late final TerminalService _terminalService;
  late final AutomationPointerDispatcher _automationPointerDispatcher;
  final Map<String, FocusNode> _paneFocusNodes = {};
  final Map<String, GlobalKey<State<TerminalSurface>>> _paneSurfaceKeys = {};
  final Map<String, GlobalKey> _paneBoundaryKeys = {};
  final Set<String> _suppressMiddleReleasePaneIds = {};
  final FocusNode _emptyWorkspaceFocusNode = FocusNode(
    debugLabel: 'fterm-empty-focus',
  );
  String? _lastRequestedFocusedPaneId;
  Object? _lastLayoutSignature;
  bool _hadBakedAtlas = false;
  bool _atlasInitRequested = false;
  bool _passedThroughEarlyF12 = false;
  DateTime? _lastTabTapAt;
  String? _lastTabTapId;

  TargetPlatform get _platform =>
      widget.platformOverride ?? defaultTargetPlatform;
  bool get _isWeb => widget.isWebOverride ?? kIsWeb;
  bool get _isWindowsDesktop => !_isWeb && _platform == TargetPlatform.windows;
  _CaptionStyle get _captionStyle =>
      !_chrome.integratedChrome ? .none : (_isWindowsDesktop ? .windows : .gtk);
  ResolvedTerminalFont get _resolvedTerminalFont =>
      widget.workspace.resolvedTerminalFont;

  List<String> _fallbackChainFor(ResolvedTerminalFont font) =>
      resolveCastFontFallbackChain(
        font.primaryFontFamily,
        platform: _platform,
        isWeb: _isWeb,
      );

  double _resolvedFontSize(BuildContext context) {
    final baseFontSize = widget.workspace.preferences.effectiveFontSize(
      widget.fontSize,
    );
    final scaler =
        MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    return scaler
        .scale(baseFontSize)
        .clamp(FtermPreferences.minFontSize, FtermPreferences.maxFontSize)
        .toDouble();
  }

  double? _resolveDevicePixelRatio() {
    final dpr =
        MediaQuery.maybeDevicePixelRatioOf(context) ??
        View.maybeOf(context)?.devicePixelRatio;
    return (dpr != null && dpr.isFinite && dpr > 0) ? dpr : null;
  }

  void _syncAtlasConfig() {
    final ctrl = _atlasController;
    if (!mounted || ctrl == null) return;
    final font = _resolvedTerminalFont;
    unawaited(
      ctrl.updateConfig(
        fontSize: _resolvedFontSize(context),
        lineHeight: widget.workspace.preferences.effectiveLineHeight,
        fontFamily: font.primaryFontFamily,
        fontFamilyFallback: _fallbackChainFor(font),
        updateFallbackList: true,
        fontFamilyByVariant: font.fontFamilyByVariant,
        updateVariantFamilies: true,
        devicePixelRatio: _resolveDevicePixelRatio(),
      ),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final initialFontSize = widget.workspace.preferences.effectiveFontSize(
      widget.fontSize,
    );
    _shortcutDispatcher = FtermShortcutDispatcher(
      workspace: widget.workspace,
      platformOverride: widget.platformOverride,
      isWebOverride: widget.isWebOverride,
    );
    _terminalService = _FtermTerminalService(onOpenUrl: widget.onOpenUrl);
    _automationPointerDispatcher = _ScaffoldAutomationPointerDispatcher(
      surfaceKeys: _paneSurfaceKeys,
      isMounted: () => mounted,
    );
    widget.workspace.attachAutomationPointerDispatcher(
      _automationPointerDispatcher,
    );
    widget.workspace.chromeNotifier.addListener(_onWorkspaceChromeChanged);
    widget.workspace.fontCatalog.addListener(_onFontCatalogChanged);
    _lastLayoutSignature = _computeLayoutSignature(
      resolvedFontSize: initialFontSize,
    );
    FocusManager.instance.addEarlyKeyEventHandler(_handleEarlyF12Event);
    _windowChannel.setMethodCallHandler(_handleWindowChannelCall);
    if (!_isWeb) {
      unawaited(_queryGraphicsAdapterInfo());
      if (_platform == TargetPlatform.linux ||
          _platform == TargetPlatform.windows) {
        unawaited(_queryWindowChromeState());
      }
    }
  }

  WindowsWindowDecorationMode _resolveWindowsMode(
    WindowChromeState state, {
    required WindowsWindowDecorationMode fallback,
  }) => state.decorationMode != null
      ? WindowsWindowDecorationMode.fromWireName(state.decorationMode)
      : fallback;

  Future<void> _queryWindowChromeState() async {
    try {
      final initialActiveMode =
          widget.workspace.activeWindowsWindowDecorationMode;
      final info = await _windowChannel.invokeMapMethod<String, Object?>(
        'getWindowChromeState',
      );
      if (!mounted || info == null) return;
      final next = WindowChromeState.fromChannelMap(info);
      final needsModeSync = _adoptInitialChromeMode(next, initialActiveMode);
      if (next != _chrome) {
        setState(() => _chrome = next);
      }
      if (needsModeSync) {
        _syncWindowsDecorationMode();
      }
    } on Object {
      // Non-supporting runners and unit tests may not register this method.
    }
  }

  bool _adoptInitialChromeMode(
    WindowChromeState next,
    WindowsWindowDecorationMode initialActiveMode,
  ) {
    if (!_isWindowsDesktop) {
      widget.workspace.setInitialLinuxWindowDecorationMode(
        next.integratedChrome ? .integrated : .system,
      );
      return false;
    }
    final activeMode = _resolveWindowsMode(
      next,
      fallback: next.integratedChrome ? .integrated : .system,
    );
    _nativeWindowsMode = activeMode;
    if (widget.workspace.activeWindowsWindowDecorationMode ==
        initialActiveMode) {
      widget.workspace.syncNativeWindowsWindowDecorationMode(activeMode);
      return false;
    }
    return true;
  }

  void _syncWindowsDecorationMode() {
    if (!_isWindowsDesktop || _windowsModeRequestInFlight) return;
    final currentNative = _nativeWindowsMode;
    if (currentNative == null) return;
    final target = widget.workspace.activeWindowsWindowDecorationMode;
    if (target == currentNative) return;
    unawaited(_applyWindowsDecorationMode(target));
  }

  void _reconcileWindowsMode(
    WindowsWindowDecorationMode requested,
    WindowsWindowDecorationMode? actual,
  ) {
    if (!mounted || actual == null || actual == requested) return;
    if (widget.workspace.activeWindowsWindowDecorationMode == requested) {
      widget.workspace.syncNativeWindowsWindowDecorationMode(actual);
    }
  }

  Future<void> _applyWindowsDecorationMode(
    WindowsWindowDecorationMode target,
  ) async {
    final previousNative = _nativeWindowsMode;
    _windowsModeRequestInFlight = true;
    try {
      final resp = await _windowChannel.invokeMapMethod<String, Object?>(
        'setWindowDecorationMode',
        <String, Object?>{'mode': target.wireName},
      );
      if (!mounted) return;
      if (resp != null) {
        final next = WindowChromeState.fromChannelMap(resp);
        final resolved = _resolveWindowsMode(next, fallback: target);
        _nativeWindowsMode = resolved;
        if (next != _chrome) {
          setState(() => _chrome = next);
        }
        _reconcileWindowsMode(target, resolved);
      } else {
        _nativeWindowsMode = target;
      }
    } on MissingPluginException {
      _nativeWindowsMode = null;
      _reconcileWindowsMode(target, previousNative);
    } on PlatformException {
      _reconcileWindowsMode(target, previousNative);
    } finally {
      _windowsModeRequestInFlight = false;
    }
    if (mounted &&
        widget.workspace.activeWindowsWindowDecorationMode != target) {
      _syncWindowsDecorationMode();
    }
  }

  void _invokeWindowMethod(String method, [Object? arguments]) {
    unawaited(
      _windowChannel.invokeMethod<void>(method, arguments).catchError((_) {}),
    );
  }

  void _startWindowResize(String edge) {
    _invokeWindowMethod('startResize', <String, Object?>{'edge': edge});
  }

  Future<void> _queryGraphicsAdapterInfo() async {
    try {
      final info = await _windowChannel.invokeMapMethod<String, Object?>(
        'getGraphicsAdapterInfo',
      );
      if (!mounted || info == null) return;
      final description = info['description'] is String
          ? info['description']! as String
          : null;
      final vramMb = info['dedicatedVideoMemoryMB'] is int
          ? info['dedicatedVideoMemoryMB']! as int
          : null;
      widget.workspace.setActiveGpuAdapterInfo(
        name: description,
        dedicatedVramMb: vramMb,
      );
    } on Object {
      // Non-Windows runners and unit tests may not register this method.
    }
  }

  Future<Object?> _handleWindowChannelCall(MethodCall call) async {
    if (!mounted) return null;
    switch (call.method) {
      case 'windowSizeMoveChanged':
        _onNativeSizeMoveChanged(call.arguments == true);
      case 'windowStateChanged':
        _onNativeWindowStateChanged(call.arguments);
    }
    return null;
  }

  void _onNativeSizeMoveChanged(bool inSizeMove) {
    _inNativeSizeMove = inSizeMove;
    widget.workspace.setWindowSizeMoveActive(inSizeMove);
    _windowBoundsDebounceTimer?.cancel();
    _windowBoundsDebounceTimer = null;
    if (!inSizeMove && !_isWeb) {
      unawaited(widget.workspace.captureAndPersistWindowGeometry());
    }
  }

  void _onNativeWindowStateChanged(Object? arguments) {
    if (arguments case final Map<Object?, Object?> payload) {
      final next = _chrome.mergeStateChanged(payload);
      if (next != _chrome) {
        setState(() => _chrome = next);
      }
    }
  }

  void _scheduleWindowBoundsCapture() {
    if (_isWeb ||
        _inNativeSizeMove ||
        !widget.workspace.supportsWindowGeometryBridge ||
        widget.workspace.windowStartupPolicy != .rememberLast) {
      return;
    }
    _windowBoundsDebounceTimer?.cancel();
    _windowBoundsDebounceTimer = Timer(_windowBoundsMetricsDebounce, () {
      _windowBoundsDebounceTimer = null;
      if (!mounted || _inNativeSizeMove) return;
      unawaited(widget.workspace.captureAndPersistWindowGeometry());
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_atlasInitRequested) {
      _atlasInitRequested = true;
      final font = _resolvedTerminalFont;
      final ctrl = GlyphAtlasController(
        fontSize: _resolvedFontSize(context),
        lineHeight: widget.workspace.preferences.effectiveLineHeight,
        devicePixelRatio: _resolveDevicePixelRatio() ?? 1.0,
        fontFamily: font.primaryFontFamily,
        fontFamilyFallback: _fallbackChainFor(font),
        fontFamilyByVariant: font.fontFamilyByVariant,
      )..addListener(_onAtlasChanged);
      _atlasController = ctrl;
      unawaited(ctrl.ensureInitialized());
    } else {
      _syncAtlasConfig();
    }
    _lastLayoutSignature = _computeLayoutSignature();
  }

  @override
  void didChangeMetrics() {
    _syncAtlasConfig();
    _scheduleWindowBoundsCapture();
    if (_isWeb && mounted) {
      setState(() {});
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _syncAtlasConfig();
      if (_isWeb && mounted) {
        setState(() {});
      }
    }
  }

  void _onAtlasChanged() {
    final hasAtlas = _atlasController?.atlas != null;
    if (hasAtlas && !_hadBakedAtlas) {
      _hadBakedAtlas = true;
      _lastRequestedFocusedPaneId = null;
      _syncKeyboardFocus();
    } else if (!hasAtlas) {
      _hadBakedAtlas = false;
    }
  }

  @override
  void didUpdateWidget(FtermShellScaffold oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.fontSize != widget.fontSize) {
      _syncAtlasConfig();
    }
    if (!identical(oldWidget.workspace, widget.workspace) ||
        oldWidget.platformOverride != widget.platformOverride ||
        oldWidget.isWebOverride != widget.isWebOverride) {
      _shortcutDispatcher = FtermShortcutDispatcher(
        workspace: widget.workspace,
        platformOverride: widget.platformOverride,
        isWebOverride: widget.isWebOverride,
      );
    }
    if (!identical(oldWidget.workspace, widget.workspace)) {
      oldWidget.workspace.attachAutomationPointerDispatcher(null);
      oldWidget.workspace.chromeNotifier.removeListener(
        _onWorkspaceChromeChanged,
      );
      oldWidget.workspace.fontCatalog.removeListener(_onFontCatalogChanged);
      if (_inNativeSizeMove) {
        oldWidget.workspace.setWindowSizeMoveActive(false);
        widget.workspace.setWindowSizeMoveActive(true);
      }
      widget.workspace.attachAutomationPointerDispatcher(
        _automationPointerDispatcher,
      );
      widget.workspace.chromeNotifier.addListener(_onWorkspaceChromeChanged);
      widget.workspace.fontCatalog.addListener(_onFontCatalogChanged);
      _lastRequestedFocusedPaneId = null;
      _syncAtlasConfig();
      _lastLayoutSignature = _computeLayoutSignature();
    }
  }

  bool get _hasActiveModal =>
      widget.workspace.activeOverlay != FtermOverlay.none ||
      widget.workspace.pendingShareTargetCandidates != null;

  Object _computeLayoutSignature({double? resolvedFontSize}) {
    final ws = widget.workspace;
    return Object.hashAll([
      ws.activeTabIndex,
      ws.dockPosition,
      ws.shouldShowTabBar,
      _hasActiveModal,
      ws.activeTerminalTheme,
      ws.preferences.effectiveLineHeight,
      ws.workspaceSettings.themeSettings.faintOpacity,
      ws.backgroundOpacity,
      ws.activeShaderConfig,
      ws.shadersEmergencyStopped,
      ws.shaderEmergencyStopReason,
      ws.shaderController.backendKind,
      ws.localCliShaderPolicy,
      ws.remoteCliShaderPolicy,
      ws.cliFullPaneShaderMode,
      ws.pendingCliShaderApprovals.length,
      ws.activeCliFullPaneConflict?.shaderLabel,
      ws.showPerfHud,
      ws.maxShaderFps,
      ws.preferences.macosOptionAsAlt,
      ws.preferences.metaKeyMode,
      Object.hashAll(ws.preferences.passthroughShortcuts),
      ws.preferences.fontSize,
      ws.resolvedTerminalFont,
      ws.preferences.effectiveKittyGpuCacheImages,
      ws.preferences.effectiveKittyGpuCacheBytes,
      ws.updateViewModel.status,
      ws.automationDriver.isRunning,
      ws.automationDriver.allowPty,
      ws.automationDriver.port,
      resolvedFontSize ?? _resolvedFontSize(context),
      for (final tab in ws.tabs) ...[
        tab.tabId,
        identityHashCode(tab.splitTree),
      ],
      _activeTabShaderSignature(ws),
    ]);
  }

  Object? _activeTabShaderSignature(FtermWorkspaceController ws) {
    final activeTab = ws.activeTab;
    if (activeTab == null) return null;
    return Object.hashAll([
      activeTab.tabId,
      for (final paneId in activeTab.splitTree.paneIds)
        if (ws.paneById(paneId) case final pane?) ...[
          paneId,
          pane.resolveShaderConfig(
            ws.resolvePaneUserShaderConfig(activeTab, pane),
          ),
        ] else if (ws.shaderEditorPaneById(paneId) != null) ...[
          paneId,
          ws.resolveTabBaseShaderConfig(activeTab, paneId: paneId),
        ],
    ]);
  }

  void _onWorkspaceChromeChanged() {
    if (!mounted) return;
    _syncWindowsDecorationMode();
    _pruneDisposedFocusNodes();
    _syncAtlasConfig();
    final nextSignature = _computeLayoutSignature();
    if (nextSignature != _lastLayoutSignature) {
      _lastLayoutSignature = nextSignature;
      setState(() {});
    }
    _syncKeyboardFocus();
  }

  void _onFontCatalogChanged() {
    if (!mounted) return;
    _syncAtlasConfig();
    final nextSignature = _computeLayoutSignature();
    if (nextSignature != _lastLayoutSignature) {
      _lastLayoutSignature = nextSignature;
      setState(() {});
    }
  }

  void _pruneDisposedFocusNodes() {
    final activeIds = <String>{
      for (final tab in widget.workspace.tabs) ...tab.splitTree.paneIds,
    };
    _suppressMiddleReleasePaneIds.removeWhere((id) => !activeIds.contains(id));
    final stale = [
      for (final id in _paneFocusNodes.keys)
        if (!activeIds.contains(id)) id,
    ];
    for (final id in stale) {
      _paneFocusNodes.remove(id)?.dispose();
    }
    final staleSurfaceKeys = [
      for (final id in _paneSurfaceKeys.keys)
        if (!activeIds.contains(id)) id,
    ];
    for (final id in staleSurfaceKeys) {
      _paneSurfaceKeys.remove(id);
      _paneBoundaryKeys.remove(id);
    }
  }

  void _syncKeyboardFocus() {
    if (_hasActiveModal) {
      _lastRequestedFocusedPaneId = null;
      _unfocusWorkspacePanes();
      return;
    }
    if (_atlasController?.atlas == null) {
      _lastRequestedFocusedPaneId = null;
      return;
    }
    final targetId = widget.workspace.focusedPaneId;
    if (targetId == null || targetId == _lastRequestedFocusedPaneId) return;
    _lastRequestedFocusedPaneId = targetId;
    WidgetsBinding.instance.addPostFrameCallback(
      (_) => _applyPostFramePaneFocus(targetId),
    );
  }

  void _unfocusWorkspacePanes() {
    for (final node in _paneFocusNodes.values) {
      if (node.hasFocus) {
        node.unfocus();
      }
    }
    if (_emptyWorkspaceFocusNode.hasFocus) {
      _emptyWorkspaceFocusNode.unfocus();
    }
  }

  void _applyPostFramePaneFocus(String targetId) {
    if (!mounted || _hasActiveModal) {
      return;
    }
    final node = _paneFocusNodes[targetId];
    if (node == null || node.context == null) {
      _lastRequestedFocusedPaneId = null;
      return;
    }
    node.requestFocus();
  }

  FocusNode _focusNodeForPane(String paneId) => _paneFocusNodes.putIfAbsent(
    paneId,
    () => FocusNode(debugLabel: 'fterm-pane-$paneId'),
  );

  GlobalKey<State<TerminalSurface>> _surfaceKeyForPane(String paneId) =>
      _paneSurfaceKeys.putIfAbsent(
        paneId,
        () => GlobalKey<State<TerminalSurface>>(
          debugLabel: 'fterm-pane-surface-$paneId',
        ),
      );

  GlobalKey _boundaryKeyForPane(String paneId) => _paneBoundaryKeys.putIfAbsent(
    paneId,
    () => GlobalKey(debugLabel: 'fterm-pane-boundary-$paneId'),
  );

  Future<ui.Image?> _captureFocusedPaneScreenshot() async {
    final paneId = widget.workspace.focusedPaneId;
    if (paneId == null) return null;
    final boundary =
        _paneBoundaryKeys[paneId]?.currentContext?.findRenderObject()
            as RenderRepaintBoundary?;
    if (boundary == null) return null;
    return boundary.toImage(pixelRatio: 2.0);
  }

  static Set<ev.Modifier> _collectHardwareModifiers() {
    final kb = HardwareKeyboard.instance;
    return {
      if (kb.isShiftPressed) ev.Modifier.shift,
      if (kb.isAltPressed) ev.Modifier.alt,
      if (kb.isControlPressed) ev.Modifier.control,
      if (kb.isMetaPressed) ev.Modifier.meta,
    };
  }

  bool _shouldPassThroughEarlyF12(KeyEvent event, Set<ev.Modifier> mods) {
    final matches = _shortcutDispatcher.isPassthroughShortcut(
      event.logicalKey,
      mods,
    );
    if (event is KeyDownEvent) {
      _passedThroughEarlyF12 = matches;
      return matches;
    }
    if (event is KeyUpEvent) {
      final wasPassedThrough = _passedThroughEarlyF12;
      _passedThroughEarlyF12 = false;
      return matches || wasPassedThrough;
    }
    return matches || _passedThroughEarlyF12;
  }

  KeyEventResult _handleEarlyF12Event(KeyEvent event) {
    if (_hasActiveModal) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.f12) {
      return KeyEventResult.ignored;
    }
    final mods = _collectHardwareModifiers();
    if (_shouldPassThroughEarlyF12(event, mods)) {
      return KeyEventResult.ignored;
    }
    if (widget.workspace.f12ShortcutsEnabled &&
        mods.difference(const <ev.Modifier>{.shift}).isEmpty) {
      return KeyEventResult.ignored;
    }
    final pane = widget.workspace.focusedPane;
    if (pane == null) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      pane.sendInputEvent(ev.KeyEvent('f12', ev.KeyType.f12, modifiers: mods));
    } else if (event is KeyRepeatEvent) {
      pane.sendInputEvent(
        ev.KeyEvent(
          'f12',
          ev.KeyType.f12,
          modifiers: mods,
          eventType: ev.KeyEventType.repeat,
        ),
      );
    } else if (event is KeyUpEvent && pane.reportKeyReleaseEvents) {
      pane.sendInputEvent(
        ev.KeyEvent(
          'f12',
          ev.KeyType.f12,
          modifiers: mods,
          eventType: ev.KeyEventType.release,
        ),
      );
    }
    return KeyEventResult.handled;
  }

  KeyEventResult _handleRootKeyEvent(KeyEvent event) {
    final mods = _collectHardwareModifiers();
    return switch (_shortcutDispatcher.handleHostShortcut(event, mods)) {
      .handled => .handled,
      .passThrough || .unhandled => .ignored,
    };
  }

  Future<void> _pasteClipboardToPane(FtermPaneController pane) async {
    final String? text;
    try {
      text = await _terminalService.getClipboard();
    } on Object catch (_) {
      return;
    }
    if (!mounted || text == null || text.isEmpty) return;
    pane.sendInputEvent(ev.PasteEvent(text));
  }

  void _handlePaneInputEvent(FtermPaneController pane, ev.InputEvent event) {
    if (event case ev.MouseEvent() when _handleMiddleMousePaste(pane, event)) {
      return;
    }
    pane.sendInputEvent(event);
  }

  bool _handleMiddleMousePaste(FtermPaneController pane, ev.MouseEvent event) {
    final isMiddlePress =
        event.button == ev.MouseButton.middle &&
        event.type == ev.MouseEventType.press;
    final bypassMouseTracking =
        !pane.mouseTracking || event.modifiers.contains(ev.Modifier.shift);
    if (isMiddlePress && bypassMouseTracking) {
      _suppressMiddleReleasePaneIds.add(pane.paneId);
      unawaited(_pasteClipboardToPane(pane));
      return true;
    }
    if (!_suppressMiddleReleasePaneIds.contains(pane.paneId)) {
      return false;
    }
    switch (event.type) {
      case ev.MouseEventType.drag:
        return event.button == ev.MouseButton.middle;
      case ev.MouseEventType.release:
        _suppressMiddleReleasePaneIds.remove(pane.paneId);
        return true;
      case ev.MouseEventType.press:
        _suppressMiddleReleasePaneIds.remove(pane.paneId);
        return false;
      default:
        return false;
    }
  }

  @override
  void dispose() {
    _windowBoundsDebounceTimer?.cancel();
    _windowBoundsDebounceTimer = null;
    _windowChannel.setMethodCallHandler(null);
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeEarlyKeyEventHandler(_handleEarlyF12Event);
    _atlasController?.removeListener(_onAtlasChanged);
    widget.workspace.attachAutomationPointerDispatcher(null);
    widget.workspace.chromeNotifier.removeListener(_onWorkspaceChromeChanged);
    widget.workspace.fontCatalog.removeListener(_onFontCatalogChanged);
    widget.workspace.setWindowSizeMoveActive(false);
    for (final node in _paneFocusNodes.values) {
      node.dispose();
    }
    _paneFocusNodes.clear();
    _paneSurfaceKeys.clear();
    _paneBoundaryKeys.clear();
    _emptyWorkspaceFocusNode.dispose();
    _atlasController?.dispose();
    _atlasController = null;
    super.dispose();
  }

  double _topOverlayInset(bool hasTopChrome) => hasTopChrome ? 36.0 : 12.0;

  double _automationPillTop(bool hasTopChrome) {
    if (widget.workspace.showPerfHud) {
      return hasTopChrome ? 92.0 : 68.0;
    }
    return hasTopChrome ? 36.0 : 8.0;
  }

  Widget _buildWorkspaceLayout(
    tui.TerminalColorTheme theme,
    double resolvedFontSize, {
    required bool showBar,
    required DockPosition dock,
  }) {
    final bgColor = Color(theme.background.argb);
    final isMacOsDesktop = !_isWeb && _platform == TargetPlatform.macOS;
    final hasIntegratedChrome = _captionStyle != .none;
    final Widget mainContent = Expanded(
      child: _buildActiveTabBody(theme, resolvedFontSize),
    );

    return switch ((showBar, dock)) {
      (true, DockPosition.top) => Column(
        children: [_buildTopTabBar(theme), mainContent],
      ),
      (true, DockPosition.left) when hasIntegratedChrome => Column(
        children: [
          _buildPlatformTitlebarStrip(theme),
          Expanded(
            child: Row(children: [_buildLeftTabRail(theme), mainContent]),
          ),
        ],
      ),
      (true, DockPosition.left) => Row(
        children: [_buildLeftTabRail(theme), mainContent],
      ),
      _ when isMacOsDesktop => Column(
        children: [
          ColoredBox(
            color: bgColor,
            child: _buildMacOsSafeDragRow(
              key: const ValueKey('fterm-macos-titlebar-strip'),
            ),
          ),
          mainContent,
        ],
      ),
      _ when hasIntegratedChrome => Column(
        children: [_buildPlatformTitlebarStrip(theme), mainContent],
      ),
      _ => _buildActiveTabBody(theme, resolvedFontSize),
    };
  }

  List<Widget> _buildWindowFrameDecorations(tui.TerminalColorTheme theme) {
    final style = _captionStyle;
    if (style == .none || _chrome.maximized || _chrome.fullscreen) {
      return const [];
    }
    final borderColor = Color(theme.foreground.argb)
        .withValues(alpha: _chrome.focused ? 0.24 : 0.12);
    if (style == .windows) {
      if (_chrome.nativeTopBorder) return const [];
      return [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 1,
          child: IgnorePointer(
            child: ColoredBox(
              key: const ValueKey('fterm-windows-top-border'),
              color: borderColor,
            ),
          ),
        ),
      ];
    }
    return [
      IgnorePointer(
        child: DecoratedBox(
          key: const ValueKey('fterm-linux-window-border'),
          decoration: BoxDecoration(border: Border.all(color: borderColor)),
        ),
      ),
      if (!_chrome.nativeResizeBorders)
        LinuxWindowResizeBorders(onStartResize: _startWindowResize),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final theme = widget.workspace.activeTerminalTheme;
    final bgColor = Color(theme.background.argb);
    final showBar = widget.workspace.shouldShowTabBar;
    final dock = widget.workspace.dockPosition;
    final hasTopChrome =
        (showBar && dock == DockPosition.top) || _captionStyle != .none;
    final topInset = _topOverlayInset(hasTopChrome);
    final workspaceLayout = _buildWorkspaceLayout(
      theme,
      _resolvedFontSize(context),
      showBar: showBar,
      dock: dock,
    );

    return Scaffold(
      backgroundColor: bgColor,
      body: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) => _handleRootKeyEvent(event),
        child: Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (_) =>
              unawaited(widget.workspace.audioController.notifyUserGesture()),
          child: Stack(
            fit: StackFit.expand,
            children: [
              ExcludeFocus(excluding: _hasActiveModal, child: workspaceLayout),
              if (widget.isDraggingOverFiles) _buildDragOverlay(theme),
              if (widget.workspace.showPerfHud)
                Positioned(
                  top: topInset,
                  right: 12,
                  child: FtermPerfHud(workspace: widget.workspace),
                ),
              ListenableBuilder(
                listenable: widget.workspace.chromeNotifier,
                builder: (_, _) => _CliShaderApprovalBannerHost(
                  workspace: widget.workspace,
                  theme: theme,
                  topOffset: topInset,
                ),
              ),
              if (widget.workspace.shadersEmergencyStopped)
                _ShaderEmergencyStopPill(workspace: widget.workspace),
              Positioned(
                bottom: 14,
                right: 14,
                child: ListenableBuilder(
                  listenable: widget.workspace.chromeNotifier,
                  builder: (_, _) => _FolderStatusToastHost(
                    workspace: widget.workspace,
                    theme: theme,
                  ),
                ),
              ),
              if (!showBar && widget.workspace.automationDriver.isRunning)
                _AutomationCornerPill(
                  driver: widget.workspace.automationDriver,
                  theme: theme,
                  topOffset: _automationPillTop(hasTopChrome),
                  onTap: () => widget.workspace.openSettingsOverlay(
                    initialSection: .automation,
                  ),
                ),
              ListenableBuilder(
                listenable: widget.workspace.chromeNotifier,
                builder: (_, _) => FtermOverlayHost(
                  workspace: widget.workspace,
                  onOpenUrl: widget.onOpenUrl,
                  onPickTlsCaFile: widget.onPickTlsCaFile,
                  isWeb: _isWeb,
                  platformOverride: widget.platformOverride,
                  onCaptureScreenshot: _captureFocusedPaneScreenshot,
                ),
              ),
              ..._buildWindowFrameDecorations(theme),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildActiveTabBody(tui.TerminalColorTheme theme, double fontSize) {
    final tab = widget.workspace.activeTab;
    if (tab == null) {
      return _buildEmptyWorkspaceState(theme);
    }
    final tree = tab.splitTree;
    if (tree.isZoomed) {
      final zoomedId = tree.zoomedPaneId;
      if (zoomedId != null &&
          (widget.workspace.shaderEditorPaneById(zoomedId) != null ||
              widget.workspace.paneById(zoomedId) != null)) {
        return _buildLeafWidget(
          paneId: zoomedId,
          tab: tab,
          showFocusBorder: false,
          theme: theme,
          fontSize: fontSize,
        );
      }
    }
    return _SplitTreeView(
      key: ValueKey('split-root-${tab.tabId}'),
      node: tree.root,
      tab: tab,
      workspace: widget.workspace,
      theme: theme,
      buildLeaf: (paneId) => _buildLeafWidget(
        paneId: paneId,
        tab: tab,
        showFocusBorder: tree.paneCount > 1,
        theme: theme,
        fontSize: fontSize,
      ),
    );
  }

  Widget _buildLeafWidget({
    required String paneId,
    required FtermTabState tab,
    required bool showFocusBorder,
    required tui.TerminalColorTheme theme,
    required double fontSize,
  }) {
    final editorPane = widget.workspace.shaderEditorPaneById(paneId);
    if (editorPane != null) {
      return _buildEditorPaneLeaf(
        editorPane: editorPane,
        tab: tab,
        showFocusBorder: showFocusBorder,
        theme: theme,
        fontSize: fontSize,
      );
    }
    final pane = widget.workspace.paneById(paneId);
    if (pane == null) {
      return ColoredBox(color: Color(theme.background.argb));
    }
    return _buildPaneLeaf(
      pane: pane,
      tab: tab,
      showFocusBorder: showFocusBorder,
      theme: theme,
      fontSize: fontSize,
    );
  }

  Widget _buildEditorPaneLeaf({
    required ShaderEditorPane editorPane,
    required FtermTabState tab,
    required bool showFocusBorder,
    required tui.TerminalColorTheme theme,
    required double fontSize,
  }) {
    final isFocused = editorPane.paneId == tab.splitTree.focusedPaneId;
    final defaultBg = Color(theme.background.argb);
    final fgColor = Color(theme.foreground.argb);
    final borderColor = isFocused
        ? Color(theme.cursorColor.argb)
        : fgColor.withValues(alpha: 0.16);
    final isZoomed = tab.splitTree.zoomedPaneId == editorPane.paneId;

    final surface = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => widget.workspace.focusPane(editorPane.paneId),
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            key: _boundaryKeyForPane(editorPane.paneId),
            child: ListenableBuilder(
              listenable: editorPane.previewConfigListenable,
              builder: (_, _) {
                final bgOverride = editorPane.previewBackgroundColorOverride;
                final surfaceBg = bgOverride != null
                    ? Color(bgOverride.argb)
                    : defaultBg;
                return TerminalSurface(
                  key: _surfaceKeyForPane(editorPane.paneId),
                  atlasController: _atlasController,
                  focusNode: _focusNodeForPane(editorPane.paneId),
                  autofocus:
                      isFocused &&
                      widget.workspace.activeOverlay == FtermOverlay.none,
                  bufferProvider: editorPane.readDisplayBuffer,
                  bufferListenable: editorPane.bufferListenable,
                  cursorPositionProvider: editorPane.readCursorPosition,
                  cursorVisibleProvider: editorPane.readCursorVisible,
                  mouseTracking: true,
                  macosOptionAsAlt:
                      widget.workspace.preferences.macosOptionAsAlt,
                  metaKeyPolicy: _shortcutDispatcher.resolveMetaKeyPolicy(),
                  fontSize: fontSize,
                  fontFamily: _resolvedTerminalFont.primaryFontFamily,
                  fontFamilyFallback: _fallbackChainFor(_resolvedTerminalFont),
                  fontFamilyByVariant:
                      _resolvedTerminalFont.fontFamilyByVariant,
                  backgroundColor: surfaceBg,
                  foregroundColor: fgColor,
                  backgroundOpacity: editorPane.previewBackgroundOpacity,
                  shaderController: widget.workspace.shaderController,
                  shaderConfig: editorPane.resolvePreviewShaderConfig(
                    widget.workspace.resolveTabBaseShaderConfig(
                      tab,
                      paneId: editorPane.paneId,
                    ),
                    draftFrameBudget: switch (editorPane.sourcePath) {
                      final path? => widget.workspace.shaderFrameBudgetFor(
                        path,
                      ),
                      null => null,
                    },
                  ),
                  maxAmbientFps: widget.workspace.maxShaderFps?.toDouble(),
                  gpuFrameWatchdog: editorPane.gpuFrameWatchdog,
                  faintOpacity: widget
                      .workspace
                      .workspaceSettings
                      .themeSettings
                      .faintOpacity,
                  palette: theme,
                  service: _terminalService,
                  enableHostShortcuts: true,
                  alignment: Alignment.topLeft,
                  onViewportSizeChanged: editorPane.updateViewportSize,
                  onInputEvent: editorPane.handleInputEvent,
                  onTextInput: editorPane.handleCommittedText,
                  onHostShortcut: _shortcutDispatcher.handleHostShortcut,
                  onFocusChanged: (hasFocus) {
                    editorPane.setFocused(hasFocus);
                    if (hasFocus) {
                      widget.workspace.focusPane(editorPane.paneId);
                    }
                  },
                );
              },
            ),
          ),
          ListenableBuilder(
            listenable: editorPane.controller,
            builder: (_, _) => _buildOpaqueFgPreviewPill(editorPane),
          ),
          if (isZoomed)
            Positioned(
              top: 6,
              right: 8,
              child: IgnorePointer(
                child: Container(
                  key: ValueKey('pane-pill-${editorPane.paneId}'),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: Color.lerp(
                      defaultBg,
                      fgColor,
                      0.14,
                    )!.withValues(alpha: 0.88),
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: fgColor.withValues(alpha: 0.2)),
                  ),
                  child: Text(
                    'ZOOM',
                    style: TextStyle(
                      color: fgColor,
                      fontSize: 10,
                      fontFamily: castPrimaryFontFamily,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    if (!showFocusBorder) {
      return SizedBox.expand(
        key: ValueKey('pane-leaf-${editorPane.paneId}'),
        child: surface,
      );
    }
    return Container(
      key: ValueKey('pane-leaf-${editorPane.paneId}'),
      decoration: BoxDecoration(
        border: Border.all(color: borderColor, width: 1.0),
      ),
      child: surface,
    );
  }

  Widget _buildOpaqueFgPreviewPill(ShaderEditorPane editorPane) {
    final ctrl = editorPane.controller;
    final samplesChannel0 =
        ctrl.lastAnalysis?.samplesChannel0 ??
        widget.workspace.shaderController
            .analysisForPass(editorPane.previewPassId)
            ?.samplesChannel0 ??
        true;
    final hidesEditor =
        !widget.workspace.shadersEmergencyStopped &&
        ctrl.previewMode == ShaderEditorPreviewMode.foreground &&
        !samplesChannel0;
    if (!hidesEditor) return const SizedBox.shrink();

    const pillBg = Color(0xE6261717);
    const pillBorder = Color(0xFFFF6B6B);
    const pillFg = Color(0xFFFFFFFF);
    const actionBg = Color(0xFF3A2323);

    return Positioned(
      top: 8,
      right: 12,
      child: Material(
        color: Colors.transparent,
        child: Container(
          key: ValueKey('editor-fg-opaque-pill-${editorPane.paneId}'),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: pillBg,
            borderRadius: BorderRadius.circular(6),
            border: Border.all(color: pillBorder, width: 1.25),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text(
                'FG hides editor (no iChannel0)',
                style: TextStyle(
                  color: pillFg,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  fontFamily: castPrimaryFontFamily,
                ),
              ),
              const SizedBox(width: 8),
              InkWell(
                key: ValueKey('editor-fg-switch-bg-${editorPane.paneId}'),
                onTap: () =>
                    ctrl.setPreviewMode(ShaderEditorPreviewMode.background),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: actionBg,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: pillBorder),
                  ),
                  child: const Text(
                    'Switch to BG',
                    style: TextStyle(
                      color: pillFg,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFamily: castPrimaryFontFamily,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                key: ValueKey('editor-fg-off-${editorPane.paneId}'),
                onTap: () => ctrl.setPreviewMode(ShaderEditorPreviewMode.off),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: actionBg,
                    borderRadius: BorderRadius.circular(4),
                    border: Border.all(color: pillBorder),
                  ),
                  child: const Text(
                    'Off',
                    style: TextStyle(
                      color: pillFg,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      fontFamily: castPrimaryFontFamily,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyWorkspaceState(tui.TerminalColorTheme theme) {
    final fg = Color(theme.foreground.argb);
    final palette = FtermOverlayPalette.fromTerminalTheme(theme);
    return Focus(
      focusNode: _emptyWorkspaceFocusNode,
      autofocus: widget.workspace.activeOverlay == FtermOverlay.none,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'fterm',
              style: TextStyle(
                color: fg.withValues(alpha: 0.75),
                fontSize: 18,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              children: [
                if (widget.workspace.isDesktopHost)
                  BlenderButton(
                    label: 'New Local Shell',
                    icon: Icons.terminal,
                    variant: .primary,
                    palette: palette,
                    onPressed: () =>
                        unawaited(widget.workspace.openLocalShellTab()),
                  ),
                BlenderButton(
                  label: 'Connect Relay',
                  icon: Icons.link,
                  palette: palette,
                  onPressed: () => widget.workspace.openSettingsOverlay(
                    initialSection: .connections,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  bool _readCopyOnSelect() => widget.workspace.copyOnSelect;

  Widget _buildPaneLeaf({
    required FtermPaneController pane,
    required FtermTabState tab,
    required bool showFocusBorder,
    required tui.TerminalColorTheme theme,
    required double fontSize,
  }) {
    final isFocused = pane.paneId == tab.splitTree.focusedPaneId;
    final bgColor = Color(theme.background.argb);
    final fgColor = Color(theme.foreground.argb);
    final searchColors = resolveShellSearchHighlightColors(theme);
    final borderColor = isFocused
        ? Color(theme.cursorColor.argb)
        : fgColor.withValues(alpha: 0.16);
    final userShaderConfig = widget.workspace.resolvePaneUserShaderConfig(
      tab,
      pane,
    );

    final surface = Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => widget.workspace.focusPane(pane.paneId),
      child: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            key: _boundaryKeyForPane(pane.paneId),
            child: TerminalSurface(
              key: _surfaceKeyForPane(pane.paneId),
              atlasController: _atlasController,
              focusNode: _focusNodeForPane(pane.paneId),
              autofocus:
                  isFocused &&
                  widget.workspace.activeOverlay == FtermOverlay.none,
              bufferProvider: pane.readDisplayBuffer,
              bufferListenable: pane.bufferListenable,
              activePtySizeProvider: pane.readActivePtySize,
              cursorPositionProvider: pane.readCursorPosition,
              cursorVisibleProvider: pane.readCursorVisible,
              kittyKeyboardFlagsProvider: pane.readKittyKeyboardFlags,
              reportKeyReleaseEventsProvider: pane.readReportKeyReleaseEvents,
              reportPixelMouseEventsProvider: pane.readReportPixelMouseEvents,
              mouseTrackingProvider: pane.readMouseTracking,
              mouseCursorNameProvider: pane.readMouseCursorShape,
              copyOnSelectProvider: _readCopyOnSelect,
              macosOptionAsAlt: widget.workspace.preferences.macosOptionAsAlt,
              metaKeyPolicy: _shortcutDispatcher.resolveMetaKeyPolicy(),
              fontSize: fontSize,
              fontFamily: _resolvedTerminalFont.primaryFontFamily,
              fontFamilyFallback: _fallbackChainFor(_resolvedTerminalFont),
              fontFamilyByVariant: _resolvedTerminalFont.fontFamilyByVariant,
              backgroundColor: bgColor,
              foregroundColor: fgColor,
              backgroundOpacity: userShaderConfig.backgroundOpacity,
              shaderController: widget.workspace.shaderController,
              shaderConfig: pane.resolveShaderConfig(userShaderConfig),
              maxAmbientFps: widget.workspace.maxShaderFps?.toDouble(),
              cliShaderRegistry: pane.cliShaderRegistry,
              gpuFrameWatchdog: pane.gpuFrameWatchdog,
              maxKittyGpuImages:
                  widget.workspace.preferences.effectiveKittyGpuCacheImages,
              maxKittyGpuBytes:
                  widget.workspace.preferences.effectiveKittyGpuCacheBytes,
              faintOpacity:
                  widget.workspace.workspaceSettings.themeSettings.faintOpacity,
              palette: theme,
              outOfBoundsDimColor: const Color(0x88000000),
              service: _terminalService,
              topVirtualRowProvider: pane.readTopVirtualRow,
              selectionEpochProvider: pane.readSelectionEpoch,
              virtualLineLookup: pane.lookupVirtualLine,
              onSelectionAutoScroll: pane.scrollLines,
              enableBuiltinSelection: true,
              enableBuiltinLinkOpen: true,
              linkLineLookup: pane.lookupLinkLine,
              hoveredLinkStyler: _styleHoveredRainbowLink,
              hoveredLinkAnimationInterval:
                  WorkspaceBufferCompositor.rainbowHoverTickInterval,
              searchHighlightsProvider: pane.readSearchHighlights,
              searchHighlightsListenable: pane.searchHighlightsListenable,
              searchMatchColor: searchColors.match,
              activeSearchMatchColor: searchColors.activeMatch,
              enableHostShortcuts: true,
              alignment: Alignment.topLeft,
              onViewportSizeChanged: pane.updateViewportSize,
              onInputEvent: (event) => _handlePaneInputEvent(pane, event),
              onTextInput: pane.sendCommittedText,
              onHostShortcut: _shortcutDispatcher.handleHostShortcut,
              onFocusChanged: (hasFocus) {
                if (hasFocus) widget.workspace.focusPane(pane.paneId);
              },
            ),
          ),
          _buildPaneCornerPill(pane, tab, theme),
        ],
      ),
    );

    if (!showFocusBorder) {
      return SizedBox.expand(
        key: ValueKey('pane-leaf-${pane.paneId}'),
        child: surface,
      );
    }
    return Container(
      key: ValueKey('pane-leaf-${pane.paneId}'),
      decoration: BoxDecoration(
        border: Border.all(color: borderColor, width: 1.0),
      ),
      child: surface,
    );
  }

  static void _styleHoveredRainbowLink(
    ResolvedTerminalLink _,
    int cellCount,
    DateTime timestamp,
    HoveredLinkCellStyles styles,
  ) {
    styles.fillBackground(WorkspaceBufferCompositor.rainbowLinkBackgroundArgb);
    styles.fillModifiers(WorkspaceBufferCompositor.rainbowLinkModifiers);
    styles.underlineMatchesForeground = true;
    final phaseHue = WorkspaceBufferCompositor.rainbowPhaseHueAt(
      timestamp.millisecondsSinceEpoch,
    );
    for (var i = 0; i < cellCount; i++) {
      styles.setForeground(
        i,
        WorkspaceBufferCompositor.rainbowLinkForegroundAtPhase(i, phaseHue),
      );
    }
  }

  Widget _buildPaneCornerPill(
    FtermPaneController pane,
    FtermTabState tab,
    tui.TerminalColorTheme theme,
  ) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.workspace.chromeNotifier,
      pane.pillNotifier,
    ]),
    builder: (_, _) {
      final labels = _collectPaneCornerLabels(pane, tab);
      if (labels.isEmpty) return const SizedBox.shrink();

      final fg = Color(theme.foreground.argb);
      final bg = Color(theme.background.argb);
      return Positioned(
        top: 6,
        right: 8,
        child: IgnorePointer(
          child: Container(
            key: ValueKey('pane-pill-${pane.paneId}'),
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Color.lerp(bg, fg, 0.14)!.withValues(alpha: 0.88),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(color: fg.withValues(alpha: 0.2)),
            ),
            child: Text(
              labels.join(' · '),
              style: TextStyle(
                color: fg,
                fontSize: 10,
                fontFamily: castPrimaryFontFamily,
              ),
            ),
          ),
        ),
      );
    },
  );

  List<String> _collectPaneCornerLabels(
    FtermPaneController pane,
    FtermTabState tab,
  ) {
    final shareLabel = _formatPaneShareLabel(pane);
    final showUpdatePill =
        !_isWeb &&
        !widget.workspace.shouldShowTabBar &&
        pane.paneId == tab.splitTree.focusedPaneId;
    final updateLabel = showUpdatePill
        ? widget.workspace.updateViewModel.cornerPillLabel
        : null;
    return [
      ?updateLabel,
      if (tab.splitTree.zoomedPaneId == pane.paneId) 'ZOOM',
      ?shareLabel,
      if (pane.scrollOffsetLines > 0) '+${pane.scrollOffsetLines}',
      if (pane.hasExited) '💀 ${pane.exitStatus ?? 0}',
    ];
  }

  String? _formatPaneShareLabel(FtermPaneController pane) {
    final share = pane.shareSnapshot;
    if (pane.isLocal && share.state != LocalShareState.unshared) {
      return switch (share.state) {
        LocalShareState.live => 'LIVE • ${share.subscriberCount}v',
        LocalShareState.connecting =>
          share.errorMessage != null ? 'SHARING (RETRY)' : 'SHARING...',
        LocalShareState.error => 'SHARE ERR',
        LocalShareState.unshared => null,
      };
    }
    final remoteRef = pane.remoteSessionRef;
    if (remoteRef != null) {
      final count = widget.workspace.subscriberCountFor(remoteRef);
      if (count > 1) return '${count}v';
    }
    return null;
  }

  Widget _buildMacOsSafeDragRow({Key? key}) => SizedBox(
    key: key,
    height: tabBarHeight,
    child: Row(
      children: [
        const SizedBox(width: macOsTrafficLightInset),
        Expanded(
          child: _WindowDragStrip(
            key: const ValueKey('fterm-window-drag-strip'),
            enableWindowDrag: true,
            windowChannel: _windowChannel,
          ),
        ),
      ],
    ),
  );

  Widget _buildLinuxWindowButtons(
    tui.TerminalColorTheme theme,
    List<LinuxWindowButton> buttons,
  ) => LinuxWindowControlButtons(
    buttons: buttons,
    maximized: _chrome.maximized,
    foreground: Color(theme.foreground.argb),
    closeHoverBackground: Color(theme.resolveAnsi256(1).argb),
    height: tabBarHeight,
    onMinimize: () => _invokeWindowMethod('minimizeWindow'),
    onMaximizeToggle: () => _invokeWindowMethod('zoomWindow'),
    onClose: () => _invokeWindowMethod('closeWindow'),
  );

  List<Widget> _buildLinuxTitlebarButtons(
    tui.TerminalColorTheme theme,
    List<LinuxWindowButton> buttons,
  ) => [if (buttons.isNotEmpty) _buildLinuxWindowButtons(theme, buttons)];

  Widget _buildLinuxChromeDivider(Color border) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: SizedBox(width: 1, height: 14, child: ColoredBox(color: border)),
  );

  Widget _buildWindowsAppIcon(tui.TerminalColorTheme theme) => WindowsAppIcon(
    key: const ValueKey('fterm-windows-app-icon'),
    foreground: Color(theme.foreground.argb),
    height: tabBarHeight,
    onOpenWindowMenu: (anchor) => _invokeWindowMethod(
      'showWindowMenu',
      <String, Object?>{'x': anchor.dx, 'y': anchor.dy},
    ),
  );

  Widget _buildWindowsCaptionButtons(tui.TerminalColorTheme theme) =>
      WindowsCaptionButtons(
        maximized: _chrome.maximized,
        focused: _chrome.focused,
        foreground: Color(theme.foreground.argb),
        height: tabBarHeight,
        onMinimize: () => _invokeWindowMethod('minimizeWindow'),
        onMaximizeToggle: () => _invokeWindowMethod('zoomWindow'),
        onClose: () => _invokeWindowMethod('closeWindow'),
      );

  Widget _buildPlatformTitlebarStrip(tui.TerminalColorTheme theme) =>
      switch (_captionStyle) {
        .windows => _buildIntegratedTitlebarStrip(
          theme,
          key: const ValueKey('fterm-windows-titlebar-strip'),
          leading: [_buildWindowsAppIcon(theme)],
          trailing: [_buildWindowsCaptionButtons(theme)],
          contextMenuOnTapUp: true,
        ),
        .gtk || .none => _buildIntegratedTitlebarStrip(
          theme,
          key: const ValueKey('fterm-linux-titlebar-strip'),
          leading: _buildLinuxTitlebarButtons(
            theme,
            _chrome.decorationLayout.leading,
          ),
          trailing: _buildLinuxTitlebarButtons(
            theme,
            _chrome.decorationLayout.trailing,
          ),
          contextMenuOnTapUp: false,
        ),
      };

  Widget _buildIntegratedTitlebarStrip(
    tui.TerminalColorTheme theme, {
    required Key key,
    required List<Widget> leading,
    required List<Widget> trailing,
    required bool contextMenuOnTapUp,
  }) {
    final bg = _chromeBackground(theme);
    final fg = Color(theme.foreground.argb);
    final border = fg.withValues(alpha: 0.14);
    return Container(
      key: key,
      height: tabBarHeight,
      decoration: BoxDecoration(
        color: bg,
        border: Border(bottom: BorderSide(color: border, width: 1)),
      ),
      child: Row(
        children: [
          ...leading,
          Expanded(
            child: _WindowDragStrip(
              key: const ValueKey('fterm-window-drag-strip'),
              enableWindowDrag: true,
              enableContextMenu: true,
              contextMenuOnTapUp: contextMenuOnTapUp,
              windowChannel: _windowChannel,
            ),
          ),
          ...trailing,
        ],
      ),
    );
  }

  List<Widget> _buildLeadingCaptionCluster(
    tui.TerminalColorTheme theme,
    Color border, {
    required bool isMacOsDesktop,
  }) => [
    if (isMacOsDesktop)
      const SizedBox(
        key: ValueKey('fterm-macos-inset'),
        width: macOsTrafficLightInset,
      ),
    if (_captionStyle == .windows) _buildWindowsAppIcon(theme),
    if (_captionStyle == .gtk &&
        _chrome.decorationLayout.leading.isNotEmpty) ...[
      _buildLinuxWindowButtons(theme, _chrome.decorationLayout.leading),
      _buildLinuxChromeDivider(border),
    ],
  ];

  List<Widget> _buildTrailingCaptionCluster(
    tui.TerminalColorTheme theme,
    Color border,
  ) => switch (_captionStyle) {
    .windows => [
      _buildLinuxChromeDivider(border),
      _buildWindowsCaptionButtons(theme),
    ],
    .gtk when _chrome.decorationLayout.trailing.isNotEmpty => [
      _buildLinuxChromeDivider(border),
      _buildLinuxWindowButtons(theme, _chrome.decorationLayout.trailing),
    ],
    _ => const [],
  };

  Widget _buildTabStripRegion(
    tui.TerminalColorTheme theme,
    Map<String, FtermPaneController> panes,
    Map<String, ShaderEditorPane> editorPanes, {
    required bool isMacOsDesktop,
  }) {
    final style = _captionStyle;
    return LayoutBuilder(
      builder: (_, constraints) {
        final maxTabsWidth = math.max(0.0, constraints.maxWidth - 48.0);
        return Row(
          children: [
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxTabsWidth),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < widget.workspace.tabs.length; i++)
                      _buildHorizontalTabChip(
                        index: i,
                        tab: widget.workspace.tabs[i],
                        panes: panes,
                        editorPanes: editorPanes,
                        theme: theme,
                      ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: _TrailingTabDropTarget(
                indicatorColor: Color(theme.cursorColor.argb),
                indexOfTab: _tabIndexById,
                tabCount: () => widget.workspace.tabs.length,
                onReorder: widget.workspace.reorderTabs,
                child: _WindowDragStrip(
                  key: const ValueKey('fterm-window-drag-strip'),
                  enableWindowDrag: isMacOsDesktop || style != .none,
                  enableContextMenu: style != .none,
                  contextMenuOnTapUp: style == .windows,
                  windowChannel: _windowChannel,
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildTopTabBar(tui.TerminalColorTheme theme) => ListenableBuilder(
    listenable: widget.workspace.chromeNotifier,
    builder: (_, _) {
      final bg = _chromeBackground(theme);
      final fg = Color(theme.foreground.argb);
      final border = fg.withValues(alpha: 0.14);
      final isMacOsDesktop = !_isWeb && _platform == TargetPlatform.macOS;
      final panes = widget.workspace.panes;
      final editorPanes = widget.workspace.editorPanes;

      return Container(
        key: const ValueKey('fterm-tab-bar-top'),
        height: tabBarHeight,
        decoration: BoxDecoration(
          color: bg,
          border: Border(bottom: BorderSide(color: border, width: 1)),
        ),
        child: LayoutBuilder(
          builder: (_, barConstraints) {
            final compactWhatsNew = barConstraints.maxWidth < 420.0;
            return Row(
              children: [
                ..._buildLeadingCaptionCluster(
                  theme,
                  border,
                  isMacOsDesktop: isMacOsDesktop,
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (_, contentConstraints) => Row(
                      children: [
                        Expanded(
                          child: _buildTabStripRegion(
                            theme,
                            panes,
                            editorPanes,
                            isMacOsDesktop: isMacOsDesktop,
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: math.max(
                              0.0,
                              contentConstraints.maxWidth - 48.0,
                            ),
                          ),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: _buildChromeActionControls(
                                theme,
                                compactWhatsNew: compactWhatsNew,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                ..._buildTrailingCaptionCluster(theme, border),
              ],
            );
          },
        ),
      );
    },
  );

  Widget _buildLeftTabRail(tui.TerminalColorTheme theme) => ListenableBuilder(
    listenable: widget.workspace.chromeNotifier,
    builder: (_, _) {
      final bg = _chromeBackground(theme);
      final fg = Color(theme.foreground.argb);
      final border = fg.withValues(alpha: 0.14);
      final isMacOsDesktop = !_isWeb && _platform == TargetPlatform.macOS;
      final panes = widget.workspace.panes;
      final editorPanes = widget.workspace.editorPanes;

      return Container(
        key: const ValueKey('fterm-tab-bar-left'),
        width: leftRailWidth,
        decoration: BoxDecoration(
          color: bg,
          border: Border(right: BorderSide(color: border, width: 1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (isMacOsDesktop)
              _buildMacOsSafeDragRow(
                key: const ValueKey('fterm-macos-inset-top'),
              ),
            Expanded(
              child: ListView.builder(
                itemCount: widget.workspace.tabs.length,
                itemBuilder: (_, i) => _buildVerticalTabTile(
                  index: i,
                  tab: widget.workspace.tabs[i],
                  panes: panes,
                  editorPanes: editorPanes,
                  theme: theme,
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
              child: Wrap(
                spacing: 2,
                children: _buildChromeActionControls(
                  theme,
                  compactWhatsNew: true,
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  List<Widget> _buildTabStatusBadges(
    tui.TerminalColorTheme theme, {
    required String tabId,
    required Color background,
    required LocalShareState? shareState,
    required RemoteTabBadge remoteBadge,
    required bool exited,
    required bool dirtyEditor,
  }) => [
    if (dirtyEditor)
      Padding(
        padding: const EdgeInsets.only(right: 5),
        child: Container(
          key: ValueKey('fterm-tab-dirty-dot-$tabId'),
          width: 6,
          height: 6,
          decoration: BoxDecoration(
            color: clampShellColorContrast(
              Color(theme.resolveAnsi256(3).argb),
              background,
              minRatio: 3.0,
            ),
            shape: BoxShape.circle,
          ),
        ),
      ),
    if (shareState != null)
      Padding(
        padding: const EdgeInsets.only(right: 4),
        child: Icon(
          Icons.cast_connected,
          key: ValueKey('fterm-tab-cast-$tabId'),
          size: 12,
          color: _shareBadgeColor(theme, shareState, background: background),
        ),
      ),
    if (remoteBadge.isRemote)
      Padding(
        padding: const EdgeInsets.only(right: 4),
        child: switch (remoteBadge.emoji) {
          final emoji? => Text(
            emoji,
            key: ValueKey('fterm-tab-remote-$tabId'),
            style: const TextStyle(fontSize: 11, height: 1.0),
          ),
          null => Icon(
            Icons.cloud_outlined,
            key: ValueKey('fterm-tab-remote-$tabId'),
            size: 12,
            color: clampShellColorContrast(
              Color(theme.resolveAnsi256(6).argb),
              background,
              minRatio: 3.0,
            ),
          ),
        },
      ),
    if (exited)
      const Padding(
        padding: EdgeInsets.only(right: 4),
        child: Text('💀', style: TextStyle(fontSize: 10)),
      ),
  ];

  Color _shareBadgeColor(
    tui.TerminalColorTheme theme,
    LocalShareState state, {
    required Color background,
  }) => clampShellColorContrast(
    Color(switch (state) {
      .live => theme.resolveAnsi256(2).argb,
      .connecting => theme.resolveAnsi256(3).argb,
      .error => theme.resolveAnsi256(1).argb,
      .unshared => theme.foreground.argb,
    }),
    background,
    minRatio: 3.0,
  );

  ({
    Color background,
    Color effectiveBackground,
    Color textColor,
    Color iconColor,
    Color? groupStripe,
    Color dragBackground,
    Color dragTextColor,
  })
  _resolveTabVisualColors(
    tui.TerminalColorTheme theme, {
    required bool selected,
    required bool dirtyEditor,
    required int? tabColorArgb,
  }) {
    final activeBg = Color(theme.background.argb);
    final chromeBg = _chromeBackground(theme);
    final warning = Color(theme.resolveAnsi256(3).argb);
    if (tabColorArgb == null) {
      return _resolveDefaultTabVisualColors(
        activeBg: activeBg,
        chromeBg: chromeBg,
        foreground: Color(theme.foreground.argb),
        warning: warning,
        selected: selected,
        dirtyEditor: dirtyEditor,
      );
    }
    return _resolveTintedTabVisualColors(
      activeBg: activeBg,
      chromeBg: chromeBg,
      warning: warning,
      selected: selected,
      dirtyEditor: dirtyEditor,
      tabColorArgb: tabColorArgb,
    );
  }

  ({
    Color background,
    Color effectiveBackground,
    Color textColor,
    Color iconColor,
    Color? groupStripe,
    Color dragBackground,
    Color dragTextColor,
  })
  _resolveDefaultTabVisualColors({
    required Color activeBg,
    required Color chromeBg,
    required Color foreground,
    required Color warning,
    required bool selected,
    required bool dirtyEditor,
  }) {
    final bg = switch ((dirtyEditor, selected)) {
      (true, true) => Color.lerp(activeBg, warning, 0.16)!,
      (true, false) => warning.withValues(alpha: 0.14),
      (false, true) => activeBg,
      (false, false) => Colors.transparent,
    };
    final effectiveBg = Color.alphaBlend(bg, chromeBg);
    final textColor = switch ((dirtyEditor, selected)) {
      (true, _) => clampShellColorContrast(warning, effectiveBg, minRatio: 4.5),
      (false, true) => foreground,
      (false, false) => foreground.withValues(alpha: 0.68),
    };
    return (
      background: bg,
      effectiveBackground: effectiveBg,
      textColor: textColor,
      iconColor: foreground.withValues(alpha: 0.55),
      groupStripe: null,
      dragBackground: activeBg,
      dragTextColor: dirtyEditor
          ? clampShellColorContrast(warning, activeBg, minRatio: 4.5)
          : foreground,
    );
  }

  ({
    Color background,
    Color effectiveBackground,
    Color textColor,
    Color iconColor,
    Color? groupStripe,
    Color dragBackground,
    Color dragTextColor,
  })
  _resolveTintedTabVisualColors({
    required Color activeBg,
    required Color chromeBg,
    required Color warning,
    required bool selected,
    required bool dirtyEditor,
    required int tabColorArgb,
  }) {
    final baseSurface = selected ? activeBg : chromeBg;
    final effectiveOverlay = selected
        ? Color(tabColorArgb)
        : Color(TabColorPalette.applyOpacity(tabColorArgb, 0.42));
    final composited = Color.alphaBlend(effectiveOverlay, baseSurface);
    final contrastFg = settingsContrastingOnColor(composited);
    final textColor = switch ((dirtyEditor, selected)) {
      (true, _) => clampShellColorContrast(warning, composited, minRatio: 4.5),
      (false, true) => contrastFg,
      (false, false) => contrastFg.withValues(alpha: 0.88),
    };
    final dragBackground = Color.alphaBlend(Color(tabColorArgb), activeBg);
    final dragTextColor = dirtyEditor
        ? clampShellColorContrast(warning, dragBackground, minRatio: 4.5)
        : settingsContrastingOnColor(dragBackground);
    return (
      background: composited,
      effectiveBackground: composited,
      textColor: textColor,
      iconColor: contrastFg.withValues(alpha: 0.72),
      groupStripe: Color(0xFF000000 | (tabColorArgb & 0x00FFFFFF)),
      dragBackground: dragBackground,
      dragTextColor: dragTextColor,
    );
  }

  Widget _buildTabBellBadge(
    FtermTabState tab, {
    required tui.TerminalColorTheme theme,
    required Color warning,
    required Color background,
    required EdgeInsets margin,
  }) {
    final bellColors = resolveShellSolidBadgeColors(
      rawFill: warning,
      preferredText: Color(theme.background.argb),
      surfaceBackground: background,
    );
    return Container(
      key: ValueKey('fterm-tab-bell-${tab.tabId}'),
      margin: margin,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: bellColors.fill,
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '${tab.unreadBellCount}',
        style: TextStyle(
          color: bellColors.text,
          fontSize: 9,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  int _tabIndexById(String tabId) =>
      widget.workspace.tabs.indexWhere((t) => t.tabId == tabId);

  Widget _buildHorizontalTabChip({
    required int index,
    required FtermTabState tab,
    required Map<String, FtermPaneController> panes,
    required Map<String, ShaderEditorPane> editorPanes,
    required tui.TerminalColorTheme theme,
  }) {
    final selected = index == widget.workspace.activeTabIndex;
    final fg = Color(theme.foreground.argb);
    final warning = Color(theme.resolveAnsi256(3).argb);
    final accent = Color(theme.cursorColor.argb);
    final title = tab.resolveTitle(panes, editorPanes: editorPanes);
    final exited = tab.isExited(panes, editorPanes: editorPanes);
    final shareState = tab.shareState(panes);
    final remoteBadge = resolveRemoteTabBadge(
      tab,
      panes,
      widget.workspace.relayManager,
    );
    final remoteTooltip = formatRemoteTabTooltip(
      tab,
      panes,
      widget.workspace.relayManager,
      widget.workspace.workspaceClock.now(),
    );
    final dirtyEditor = widget.workspace.tabHasDirtyShaderEditor(tab);
    final tabColorArgb = widget.workspace.resolveTabColor(tab);
    final colors = _resolveTabVisualColors(
      theme,
      selected: selected,
      dirtyEditor: dirtyEditor,
      tabColorArgb: tabColorArgb,
    );

    final rawChip = GestureDetector(
      key: ValueKey('fterm-tab-${tab.tabId}'),
      behavior: HitTestBehavior.opaque,
      onTap: () => _handleTabTap(index, tab.tabId),
      onSecondaryTapDown: (details) =>
          unawaited(_showTabContextMenu(details.globalPosition, index, tab)),
      child: Container(
        height: tabBarHeight,
        constraints: const BoxConstraints(minWidth: 72, maxWidth: 180),
        padding: const EdgeInsets.symmetric(horizontal: 8),
        decoration: BoxDecoration(
          color: colors.background,
          border: Border(
            top: colors.groupStripe != null
                ? BorderSide(color: colors.groupStripe!, width: 2)
                : BorderSide.none,
            right: BorderSide(color: fg.withValues(alpha: 0.12), width: 1),
            bottom: dirtyEditor
                ? BorderSide(
                    color: clampShellColorContrast(
                      warning,
                      colors.effectiveBackground,
                      minRatio: 3.0,
                    ),
                    width: 2,
                  )
                : BorderSide.none,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ..._buildTabStatusBadges(
              theme,
              tabId: tab.tabId,
              background: colors.effectiveBackground,
              shareState: shareState,
              remoteBadge: remoteBadge,
              exited: exited,
              dirtyEditor: dirtyEditor,
            ),
            Flexible(
              child: Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.textColor,
                  fontSize: 11,
                  fontWeight: (selected || dirtyEditor)
                      ? FontWeight.w600
                      : FontWeight.normal,
                  fontFamily: castPrimaryFontFamily,
                ),
              ),
            ),
            if (tab.unreadBellCount > 0)
              _buildTabBellBadge(
                tab,
                theme: theme,
                warning: warning,
                background: colors.effectiveBackground,
                margin: const EdgeInsets.only(left: 5),
              ),
            const SizedBox(width: 4),
            InkWell(
              key: ValueKey('fterm-tab-close-${tab.tabId}'),
              onTap: () => unawaited(widget.workspace.closeTab(index)),
              child: Icon(Icons.close, size: 12, color: colors.iconColor),
            ),
          ],
        ),
      ),
    );
    final chip = remoteTooltip == null
        ? rawChip
        : Tooltip(message: remoteTooltip, child: rawChip);

    return _DraggableTabSlot(
      key: ValueKey('fterm-tab-slot-${tab.tabId}'),
      tabId: tab.tabId,
      index: index,
      axis: .horizontal,
      canDrag: widget.workspace.tabs.length > 1,
      indicatorColor: accent,
      indexOfTab: _tabIndexById,
      onReorder: widget.workspace.reorderTabs,
      feedback: _TabDragFeedback(
        title: title,
        backgroundColor: colors.dragBackground,
        foregroundColor: colors.dragTextColor,
        accentColor: colors.groupStripe ?? accent,
        height: tabBarHeight,
      ),
      child: chip,
    );
  }

  Widget _buildVerticalTabTile({
    required int index,
    required FtermTabState tab,
    required Map<String, FtermPaneController> panes,
    required Map<String, ShaderEditorPane> editorPanes,
    required tui.TerminalColorTheme theme,
  }) {
    final selected = index == widget.workspace.activeTabIndex;
    final warning = Color(theme.resolveAnsi256(3).argb);
    final accent = Color(theme.cursorColor.argb);
    final title = tab.resolveTitle(panes, editorPanes: editorPanes);
    final exited = tab.isExited(panes, editorPanes: editorPanes);
    final shareState = tab.shareState(panes);
    final remoteBadge = resolveRemoteTabBadge(
      tab,
      panes,
      widget.workspace.relayManager,
    );
    final remoteTooltip = formatRemoteTabTooltip(
      tab,
      panes,
      widget.workspace.relayManager,
      widget.workspace.workspaceClock.now(),
    );
    final dirtyEditor = widget.workspace.tabHasDirtyShaderEditor(tab);
    final tabColorArgb = widget.workspace.resolveTabColor(tab);
    final colors = _resolveTabVisualColors(
      theme,
      selected: selected,
      dirtyEditor: dirtyEditor,
      tabColorArgb: tabColorArgb,
    );
    final leftBorderColor = dirtyEditor
        ? clampShellColorContrast(
            warning,
            colors.effectiveBackground,
            minRatio: 3.0,
          )
        : colors.groupStripe;
    final rawTile = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onSecondaryTapDown: (details) =>
          unawaited(_showTabContextMenu(details.globalPosition, index, tab)),
      child: InkWell(
        key: ValueKey('fterm-tab-${tab.tabId}'),
        onTap: () => _handleTabTap(index, tab.tabId),
        child: Container(
          height: tabBarHeight,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          decoration: BoxDecoration(
            color: colors.background,
            border: leftBorderColor != null
                ? Border(left: BorderSide(color: leftBorderColor, width: 3.0))
                : null,
          ),
          child: Row(
            children: [
              ..._buildTabStatusBadges(
                theme,
                tabId: tab.tabId,
                background: colors.effectiveBackground,
                shareState: shareState,
                remoteBadge: remoteBadge,
                exited: exited,
                dirtyEditor: dirtyEditor,
              ),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: colors.textColor,
                    fontSize: 11,
                    fontWeight: (selected || dirtyEditor)
                        ? FontWeight.w600
                        : FontWeight.normal,
                    fontFamily: castPrimaryFontFamily,
                  ),
                ),
              ),
              if (tab.unreadBellCount > 0)
                _buildTabBellBadge(
                  tab,
                  theme: theme,
                  warning: warning,
                  background: colors.effectiveBackground,
                  margin: const EdgeInsets.only(right: 4),
                ),
              InkWell(
                key: ValueKey('fterm-tab-close-${tab.tabId}'),
                onTap: () => unawaited(widget.workspace.closeTab(index)),
                child: Icon(Icons.close, size: 12, color: colors.iconColor),
              ),
            ],
          ),
        ),
      ),
    );
    final tile = remoteTooltip == null
        ? rawTile
        : Tooltip(message: remoteTooltip, child: rawTile);

    return _DraggableTabSlot(
      key: ValueKey('fterm-tab-slot-${tab.tabId}'),
      tabId: tab.tabId,
      index: index,
      axis: .vertical,
      canDrag: widget.workspace.tabs.length > 1,
      indicatorColor: accent,
      indexOfTab: _tabIndexById,
      onReorder: widget.workspace.reorderTabs,
      feedback: _TabDragFeedback(
        title: title,
        backgroundColor: colors.dragBackground,
        foregroundColor: colors.dragTextColor,
        accentColor: colors.groupStripe ?? accent,
        height: tabBarHeight,
        width: leftRailWidth,
      ),
      child: tile,
    );
  }

  ShaderEditorPane? _findTabEditorPane(FtermTabState tab) {
    final focusedEditor = widget.workspace.shaderEditorPaneById(
      tab.splitTree.focusedPaneId,
    );
    if (focusedEditor != null) return focusedEditor;
    for (final paneId in tab.splitTree.paneIds) {
      final editor = widget.workspace.shaderEditorPaneById(paneId);
      if (editor != null) return editor;
    }
    return null;
  }

  Future<void> _showTabContextMenu(
    Offset globalPosition,
    int index,
    FtermTabState tab,
  ) async {
    final overlayObj = Overlay.maybeOf(context)?.context.findRenderObject();
    if (overlayObj is! RenderBox) return;
    final tabId = tab.tabId;
    final editorPane = _findTabEditorPane(tab);
    final editorPaneId = editorPane?.paneId;
    final menuPalette = FtermOverlayPalette.fromTerminalTheme(
      widget.workspace.activeTerminalTheme,
    );
    final action = await showMenu<_TabContextAction>(
      context: context,
      color: menuPalette.surfaceAlt,
      elevation: 8,
      popUpAnimationStyle: ftermPopupMenuAnimationStyle,
      constraints: const BoxConstraints(minWidth: 210),
      menuPadding: const .symmetric(vertical: 4),
      shape: RoundedRectangleBorder(
        borderRadius: .circular(6),
        side: BorderSide(color: menuPalette.border),
      ),
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlayObj.size,
      ),
      items: _buildTabContextMenuItems(tab, editorPane, menuPalette),
    );
    if (!mounted || action == null) return;
    final liveIndex = widget.workspace.tabs.indexWhere((t) => t.tabId == tabId);
    if (liveIndex < 0) return;
    final liveEditor = editorPaneId == null
        ? null
        : widget.workspace.shaderEditorPaneById(editorPaneId);
    _applyTabContextAction(action, index: liveIndex, editorPane: liveEditor);
  }

  PopupMenuItem<_TabContextAction> _tabMenuRow({
    required Key key,
    required _TabContextAction value,
    required IconData icon,
    required String label,
    required FtermOverlayPalette palette,
    Color? color,
  }) {
    final effectiveColor = color ?? palette.foreground;
    return PopupMenuItem<_TabContextAction>(
      key: key,
      value: value,
      height: 34,
      padding: const .symmetric(horizontal: 12),
      child: Row(
        children: [
          Icon(icon, size: 15, color: effectiveColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              label,
              overflow: .ellipsis,
              style: TextStyle(color: effectiveColor, fontSize: 12),
            ),
          ),
        ],
      ),
    );
  }

  TabShaderMenuSnapshot _resolveTabShaderMenuState(FtermTabState tab) {
    final ws = widget.workspace;
    final label = ws.resolveTabShaderLabel(tab);
    final hasMatchingAuto = ws.hasMatchingAutoShaderRule(tab);
    if (tab.pinnedShader case final pinned?) {
      return TabShaderMenuSnapshot(
        source: pinned.isNone ? .pinnedNone : .pinned,
        activeShaderLabel: label,
        activeSpec: pinned.isNone ? null : pinned,
        clearResetsToAuto: hasMatchingAuto,
        hasMatchingAutoRule: hasMatchingAuto,
      );
    }
    if (tab.shaderExplicitlyCleared) {
      return TabShaderMenuSnapshot(
        source: .autoSuppressed,
        hasMatchingAutoRule: hasMatchingAuto,
      );
    }
    if (!ws.isTabAutoShaded(tab)) {
      return TabShaderMenuSnapshot(hasMatchingAutoRule: hasMatchingAuto);
    }
    final isMixedAuto = label == 'Mixed (Auto)';
    return TabShaderMenuSnapshot(
      source: .autoRule,
      activeShaderLabel: label,
      isMixedAuto: isMixedAuto,
      activeSpec: isMixedAuto ? null : _resolveUnifiedAutoShaderSpec(tab),
      hasMatchingAutoRule: hasMatchingAuto,
    );
  }

  TabShaderSpec? _resolveUnifiedAutoShaderSpec(FtermTabState tab) {
    final ws = widget.workspace;
    for (final paneId in tab.splitTree.paneIds) {
      if (ws.resolveTabAutoShaderSpec(tab, paneId: paneId) case final spec?) {
        return spec;
      }
    }
    return null;
  }

  void _applyLiveTabShaderSpec(String tabId, TabShaderSpec spec) {
    final liveIndex = widget.workspace.tabs.indexWhere((t) => t.tabId == tabId);
    if (liveIndex < 0) return;
    widget.workspace.setTabShader(tabIndex: liveIndex, spec: spec);
  }

  void _clearLiveTabShader(String tabId) {
    final liveIndex = widget.workspace.tabs.indexWhere((t) => t.tabId == tabId);
    if (liveIndex < 0) return;
    widget.workspace.clearTabShader(tabIndex: liveIndex);
  }

  TabShaderMenuSnapshot? _readLiveTabShaderMenuState(String tabId) {
    final ws = widget.workspace;
    final liveIndex = ws.tabs.indexWhere((t) => t.tabId == tabId);
    if (liveIndex < 0) return null;
    return _resolveTabShaderMenuState(ws.tabs[liveIndex]);
  }

  TabShaderSpec? _resolveInitialPinShaderSpec(FtermTabState tab) {
    if (tab.pinnedShader case final pinned?) return pinned;
    final ws = widget.workspace;
    if (ws.resolveTabAutoShaderSpec(tab) case final autoSpec?) {
      return autoSpec;
    }
    for (final paneId in tab.splitTree.paneIds) {
      if (ws.resolveTabAutoShaderSpec(tab, paneId: paneId) case final spec?) {
        return spec;
      }
    }
    return null;
  }

  Future<void> _openPinTabShaderDialog(int index) async {
    final ws = widget.workspace;
    if (index < 0 || index >= ws.tabs.length) return;
    final tab = ws.tabs[index];
    final tabId = tab.tabId;
    final title = tab.resolveTitle(ws.panes, editorPanes: ws.editorPanes);
    final palette = FtermOverlayPalette.fromTerminalTheme(
      ws.activeTerminalTheme,
    );
    final picked = await showPinTabShaderDialog(
      context: context,
      palette: palette,
      availableCustomShaders: ws.availableCustomShaders,
      stageHintFor: ws.shaderStageHint,
      initialSpec: _resolveInitialPinShaderSpec(tab),
      tabTitle: title,
    );
    if (!mounted || picked == null) return;
    final liveIndex = ws.tabs.indexWhere((t) => t.tabId == tabId);
    if (liveIndex < 0) return;
    ws.setTabShader(tabIndex: liveIndex, spec: picked);
  }

  void _openCustomizeTabShaders(int index) {
    final ws = widget.workspace;
    if (index < 0 || index >= ws.tabs.length) return;
    final liveTab = ws.tabs[index];
    final title = liveTab.resolveTitle(ws.panes, editorPanes: ws.editorPanes);
    ws.openSettingsOverlay(
      initialSection: .shaders,
      initialPanelId: 'shaders-tab-rules',
      initialAutoShaderTitle: title,
      initialAutoShaderTabId: liveTab.tabId,
    );
  }

  List<PopupMenuEntry<_TabContextAction>> _buildTabContextMenuItems(
    FtermTabState tab,
    ShaderEditorPane? editorPane,
    FtermOverlayPalette menuPalette,
  ) {
    final ws = widget.workspace;
    final hasAnyColoredTab = ws.tabs.any((t) => ws.resolveTabColor(t) != null);
    final shaderMenu = _resolveTabShaderMenuState(tab);
    final items = <PopupMenuEntry<_TabContextAction>>[];
    if (editorPane != null) {
      items.addAll(_buildShaderEditorTabMenuItems(editorPane, menuPalette));
    }
    items.addAll(<PopupMenuEntry<_TabContextAction>>[
      TabColorSwatchMenuEntry<_TabContextAction>(
        entries: ws.tabColorPalette.entries,
        palette: menuPalette,
        activeColorName: ws.resolveTabColorName(tab),
        activeColorArgb: ws.resolveBaseTabColor(tab),
        isAutoColored: ws.isTabAutoColored(tab),
        clearResetsToAuto:
            ws.hasActiveManualTabColor(tab) && ws.hasMatchingAutoColorRule(tab),
        onSelectEntry: (entry) => _SetTabColorAction(entry.name, entry.argb),
        clearValue: const _ClearTabColorAction(),
      ),
      if (ws.tabs.length > 1 && hasAnyColoredTab)
        _tabMenuRow(
          key: const ValueKey('tab-menu-group-by-color'),
          value: const _GroupTabsByColorAction(),
          icon: Icons.workspaces_outlined,
          label: 'Group Tabs by Color',
          palette: menuPalette,
        ),
      _tabMenuRow(
        key: const ValueKey('tab-menu-customize-colors'),
        value: const _CustomizeTabColorsAction(),
        icon: Icons.palette_outlined,
        label: 'Customize Tab Colors…',
        palette: menuPalette,
      ),
      const PopupMenuDivider(height: 9),
      TabShaderMenuEntry<_TabContextAction>(
        palette: menuPalette,
        initialState: shaderMenu,
        customShaders: ws.availableCustomShaders,
        stageHintFor: ws.shaderStageHint,
        onSpecChanged: (spec) => _applyLiveTabShaderSpec(tab.tabId, spec),
        onClearSpec: () => _clearLiveTabShader(tab.tabId),
        readLiveState: () => _readLiveTabShaderMenuState(tab.tabId),
        clearValue: const _ClearTabShaderAction(),
        noneValue: const _DisableTabShaderAction(),
      ),
      _tabMenuRow(
        key: const ValueKey('tab-menu-pin-custom-shader'),
        value: const _PinCustomTabShaderAction(),
        icon: Icons.auto_awesome_outlined,
        label: 'Pin Custom Shader…',
        palette: menuPalette,
      ),
      _tabMenuRow(
        key: const ValueKey('tab-menu-customize-shaders'),
        value: const _CustomizeTabShadersAction(),
        icon: Icons.tune,
        label: 'Customize Tab Shaders…',
        palette: menuPalette,
      ),
      const PopupMenuDivider(height: 9),
      _tabMenuRow(
        key: const ValueKey('tab-menu-rename'),
        value: const _RenameTabAction(),
        icon: Icons.edit_outlined,
        label: 'Rename Tab',
        palette: menuPalette,
      ),
      _tabMenuRow(
        key: const ValueKey('tab-menu-close'),
        value: const _CloseTabAction(),
        icon: Icons.close,
        label: 'Close Tab',
        palette: menuPalette,
      ),
    ]);
    return items;
  }

  List<PopupMenuEntry<_TabContextAction>> _buildShaderEditorTabMenuItems(
    ShaderEditorPane editorPane,
    FtermOverlayPalette menuPalette,
  ) {
    final isMacOs =
        (widget.platformOverride ?? defaultTargetPlatform) ==
        TargetPlatform.macOS;
    final saveShortcut = isMacOs ? 'Cmd+S' : 'Alt+S';
    final saveAsShortcut = isMacOs ? 'Cmd+Shift+S' : 'Alt+Shift+S';
    final ctrl = editorPane.controller;
    final previewActive = ctrl.previewMode != ShaderEditorPreviewMode.off;
    final isSolo =
        previewActive &&
        ctrl.chainComposition == ShaderEditorChainComposition.solo;
    final isBlend =
        previewActive &&
        ctrl.chainComposition ==
            ShaderEditorChainComposition.blendWithWorkspace;
    final itemStyle = TextStyle(color: menuPalette.foreground, fontSize: 12);
    return <PopupMenuEntry<_TabContextAction>>[
      _tabMenuRow(
        key: const ValueKey('tab-menu-save-shader'),
        value: const _SaveShaderTabAction(),
        icon: Icons.save_outlined,
        label: 'Save Shader ($saveShortcut)',
        palette: menuPalette,
      ),
      _tabMenuRow(
        key: const ValueKey('tab-menu-save-shader-as'),
        value: const _SaveShaderAsTabAction(),
        icon: Icons.save_as_outlined,
        label: 'Save Shader As… ($saveAsShortcut)',
        palette: menuPalette,
      ),
      _tabMenuRow(
        key: const ValueKey('tab-menu-copy-shader'),
        value: const _CopyShaderSourceTabAction(),
        icon: Icons.copy_outlined,
        label: 'Copy Shader Source',
        palette: menuPalette,
      ),
      const PopupMenuDivider(height: 9),
      CheckedPopupMenuItem<_TabContextAction>(
        key: const ValueKey('tab-menu-preview-solo'),
        value: const _PreviewSoloTabAction(),
        checked: isSolo,
        height: 34,
        padding: const .symmetric(horizontal: 12),
        child: Text('Preview: Solo', style: itemStyle),
      ),
      CheckedPopupMenuItem<_TabContextAction>(
        key: const ValueKey('tab-menu-preview-blend'),
        value: const _PreviewBlendTabAction(),
        checked: isBlend,
        height: 34,
        padding: const .symmetric(horizontal: 12),
        child: Text('Preview: Blend with Workspace', style: itemStyle),
      ),
      CheckedPopupMenuItem<_TabContextAction>(
        key: const ValueKey('tab-menu-preview-off'),
        value: const _PreviewOffTabAction(),
        checked: !previewActive,
        height: 34,
        padding: const .symmetric(horizontal: 12),
        child: Text('Preview: Off', style: itemStyle),
      ),
      const PopupMenuDivider(height: 9),
    ];
  }

  void _applyTabContextAction(
    _TabContextAction action, {
    required int index,
    required ShaderEditorPane? editorPane,
  }) {
    switch (action) {
      case _SaveShaderTabAction():
        if (editorPane != null) {
          unawaited(widget.workspace.saveShaderEditorPane(editorPane.paneId));
        }
      case _SaveShaderAsTabAction():
        if (editorPane != null) {
          widget.workspace.selectTab(index);
          widget.workspace.focusPane(editorPane.paneId);
          editorPane.controller.beginSaveAs();
        }
      case _CopyShaderSourceTabAction():
        if (editorPane != null) {
          unawaited(widget.workspace.copyShaderEditorSource(editorPane.paneId));
        }
      case _PreviewSoloTabAction():
        if (editorPane != null) {
          _activateEditorPreviewComposition(
            editorPane,
            ShaderEditorChainComposition.solo,
          );
        }
      case _PreviewBlendTabAction():
        if (editorPane != null) {
          _activateEditorPreviewComposition(
            editorPane,
            ShaderEditorChainComposition.blendWithWorkspace,
          );
        }
      case _PreviewOffTabAction():
        editorPane?.controller.setPreviewMode(ShaderEditorPreviewMode.off);
      case _SetTabColorAction(:final name, :final argb):
        widget.workspace.setTabColor(
          tabIndex: index,
          colorName: name,
          customColorArgb: argb,
        );
      case _ClearTabColorAction():
        widget.workspace.clearTabColor(tabIndex: index);
      case _GroupTabsByColorAction():
        widget.workspace.groupTabsByColor();
      case _CustomizeTabColorsAction():
        final liveTab = widget.workspace.tabs[index];
        final title = liveTab.resolveTitle(
          widget.workspace.panes,
          editorPanes: widget.workspace.editorPanes,
        );
        widget.workspace.openSettingsOverlay(
          initialSection: .interface,
          initialPanelId: 'interface-tab-colors',
          initialAutoColorTitle: title,
          initialAutoColorTabId: liveTab.tabId,
        );
      case _DisableTabShaderAction():
        widget.workspace.disableTabShader(tabIndex: index);
      case _ClearTabShaderAction():
        widget.workspace.clearTabShader(tabIndex: index);
      case _PinCustomTabShaderAction():
        unawaited(_openPinTabShaderDialog(index));
      case _CustomizeTabShadersAction():
        _openCustomizeTabShaders(index);
      case _RenameTabAction():
        widget.workspace.selectTab(index);
        widget.workspace.setOverlay(FtermOverlay.rename);
      case _CloseTabAction():
        unawaited(widget.workspace.closeTab(index));
    }
  }

  void _activateEditorPreviewComposition(
    ShaderEditorPane editorPane,
    ShaderEditorChainComposition composition,
  ) {
    final ctrl = editorPane.controller;
    ctrl.setChainComposition(composition);
    if (ctrl.previewMode == ShaderEditorPreviewMode.off) {
      final targetMode = ctrl.detectedStageHint == ShaderStageHint.foreground
          ? ShaderEditorPreviewMode.foreground
          : ShaderEditorPreviewMode.background;
      ctrl.setPreviewMode(targetMode);
    }
  }

  void _handleTabTap(int index, String tabId) {
    final now = widget.workspace.workspaceClock.now();
    final isDoubleTap =
        _lastTabTapId == tabId &&
        _lastTabTapAt != null &&
        now.difference(_lastTabTapAt!) <= const Duration(milliseconds: 300);
    _lastTabTapId = tabId;
    _lastTabTapAt = now;
    widget.workspace.selectTab(index);
    if (isDoubleTap) {
      _lastTabTapAt = null;
      widget.workspace.setOverlay(FtermOverlay.rename);
    }
  }

  List<Widget> _buildChromeActionControls(
    tui.TerminalColorTheme theme, {
    bool compactWhatsNew = false,
  }) {
    final fg = Color(theme.foreground.argb);
    final focused = widget.workspace.focusedPane;
    final muted = widget.workspace.audioController.muted;

    return [
      if (widget.workspace.isLeaderArmed) _buildLeaderBadge(theme),
      if (widget.workspace.automationDriver.isRunning)
        _buildAutomationActiveIndicator(theme),
      if (widget.workspace.shouldShowWhatsNewPill)
        _buildWhatsNewPill(theme, compact: compactWhatsNew),
      _buildConnectActionButton(theme),
      _buildSessionsActionButton(theme),
      if (focused != null && focused.isLocal)
        _buildShareActionButton(focused, theme),
      _chromeIconButton(
        key: const ValueKey('fterm-new-tab-button'),
        tooltip: _newTabButtonTooltip(),
        icon: Icons.add,
        color: fg.withValues(alpha: 0.75),
        onTap: _onNewTabActionPressed,
        onSecondaryTapDown: (details) =>
            unawaited(_showNewTabContextMenu(details.globalPosition)),
      ),
      _chromeIconButton(
        key: const ValueKey('fterm-mute-toggle'),
        tooltip: muted ? 'Unmute audio' : 'Mute audio',
        icon: muted ? Icons.volume_off : Icons.volume_up,
        color: fg.withValues(alpha: 0.72),
        onTap: () => widget.workspace.updatePreferences(
          widget.workspace.preferences.copyWith(audioMuted: !muted),
        ),
      ),
      _chromeIconButton(
        key: const ValueKey('fterm-command-palette-button'),
        tooltip: _isWeb
            ? r'Command Palette (Ctrl+\ Shift+P)'
            : (_platform == TargetPlatform.macOS
                  ? 'Command Palette (Cmd+Shift+P)'
                  : 'Command Palette (Ctrl+Shift+P)'),
        icon: Icons.manage_search,
        color: fg.withValues(alpha: 0.72),
        onTap: () => widget.workspace.openCommandPalette(initialInput: '>'),
      ),
      _buildSettingsActionButton(theme),
      _chromeIconButton(
        key: const ValueKey('fterm-help-button'),
        tooltip: 'Shortcuts (Ctrl+\\ ?)',
        icon: Icons.help_outline,
        color: fg.withValues(alpha: 0.72),
        onTap: () => widget.workspace.setOverlay(FtermOverlay.help),
      ),
      _chromeIconButton(
        key: const ValueKey('fterm-feedback-button'),
        tooltip: 'Send feedback / Report issue',
        icon: Icons.feedback_outlined,
        color: fg.withValues(alpha: 0.72),
        onTap: () => widget.workspace.setOverlay(FtermOverlay.feedback),
      ),
      _chromeIconButton(
        key: const ValueKey('fterm-about-button'),
        tooltip: 'About fterm (Ctrl+\\ a)',
        icon: Icons.info_outline,
        color: fg.withValues(alpha: 0.72),
        onTap: () => widget.workspace.setOverlay(FtermOverlay.about),
      ),
    ];
  }

  Widget _buildAutomationActiveIndicator(tui.TerminalColorTheme theme) =>
      _AutomationActiveIndicator(
        driver: widget.workspace.automationDriver,
        theme: theme,
        height: tabBarHeight,
        onTap: () =>
            widget.workspace.openSettingsOverlay(initialSection: .automation),
      );

  Widget _buildWhatsNewPill(
    tui.TerminalColorTheme theme, {
    required bool compact,
  }) {
    final pill = resolveWhatsNewPillColors(theme);
    final tooltip = "What's New in v${widget.workspace.currentWhatsNewVersion}";
    if (compact) {
      return Tooltip(
        message: tooltip,
        child: InkWell(
          key: const ValueKey('fterm-whats-new-pill'),
          borderRadius: BorderRadius.circular(10),
          onTap: widget.workspace.openWhatsNew,
          child: SizedBox(
            width: 24,
            height: tabBarHeight,
            child: Center(
              child: Container(
                width: 20,
                height: 18,
                decoration: BoxDecoration(
                  color: pill.fill,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: pill.foreground.withValues(alpha: 0.55),
                  ),
                ),
                child: Icon(
                  Icons.auto_awesome,
                  size: 11,
                  color: pill.foreground,
                ),
              ),
            ),
          ),
        ),
      );
    }
    return Tooltip(
      message: tooltip,
      child: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 3),
          child: InkWell(
            key: const ValueKey('fterm-whats-new-pill'),
            borderRadius: BorderRadius.circular(10),
            onTap: widget.workspace.openWhatsNew,
            child: Container(
              height: 19,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              decoration: BoxDecoration(
                color: pill.fill,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: pill.foreground.withValues(alpha: 0.55),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.auto_awesome, size: 11, color: pill.foreground),
                  const SizedBox(width: 3),
                  Text(
                    'NEW',
                    style: TextStyle(
                      color: pill.foreground,
                      fontSize: 9.5,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.4,
                      fontFamily: castPrimaryFontFamily,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSettingsActionButton(tui.TerminalColorTheme theme) {
    final fg = Color(theme.foreground.argb);
    final showBadge =
        !_isWeb && widget.workspace.updateViewModel.hasActionableUpdate;
    return Tooltip(
      message: showBadge
          ? 'Settings — update available (Ctrl+\\ ,)'
          : 'Settings (Ctrl+\\ ,)',
      child: InkWell(
        key: const ValueKey('fterm-settings-button'),
        onTap: () => widget.workspace.setOverlay(FtermOverlay.settings),
        child: SizedBox(
          width: 24,
          height: tabBarHeight,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.tune, size: 14, color: fg.withValues(alpha: 0.72)),
              if (showBadge)
                Positioned(
                  right: 3,
                  top: 5,
                  child: Container(
                    key: const ValueKey('fterm-settings-update-dot'),
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: clampShellColorContrast(
                        Color(theme.resolveAnsi256(4).argb),
                        _chromeBackground(theme),
                        minRatio: 3.0,
                      ),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildLeaderBadge(tui.TerminalColorTheme theme) {
    final badge = resolveShellSolidBadgeColors(
      rawFill: Color(theme.resolveAnsi256(4).argb),
      preferredText: Color(theme.background.argb),
      surfaceBackground: _chromeBackground(theme),
    );
    return Container(
      key: const ValueKey('fterm-leader-badge'),
      margin: const EdgeInsets.symmetric(horizontal: 4),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
      decoration: BoxDecoration(
        color: badge.fill,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        r'^\',
        style: TextStyle(
          color: badge.text,
          fontSize: 10,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
  }

  Widget _buildConnectActionButton(tui.TerminalColorTheme theme) {
    final chromeBg = _chromeBackground(theme);
    final chrome = resolveAggregateCloudChrome(
      widget.workspace.relayManager,
      theme,
      chromeBg,
      nowUtc: widget.workspace.workspaceClock.now(),
      fallbackErrorSummary: widget.workspace.lastConnectErrorSummary,
    );
    return _chromeIconButton(
      key: const ValueKey('fterm-connect-button'),
      tooltip: chrome.tooltip,
      icon: chrome.icon,
      color: chrome.color,
      onTap: () =>
          widget.workspace.openSettingsOverlay(initialSection: .connections),
    );
  }

  Widget _buildSessionsActionButton(tui.TerminalColorTheme theme) {
    final fg = Color(theme.foreground.argb);
    final count = widget.workspace.availableRemoteSessions.length;
    final hasSessions = count > 0;
    final badge = hasSessions
        ? resolveShellSolidBadgeColors(
            rawFill: Color(theme.resolveAnsi256(2).argb),
            preferredText: Color(theme.background.argb),
            surfaceBackground: _chromeBackground(theme),
          )
        : null;
    final color = badge?.fill ?? fg.withValues(alpha: 0.72);
    final tooltip = hasSessions
        ? 'Remote sessions ($count) (Ctrl+\\ c)'
        : 'Sessions & shells (Ctrl+\\ c)';

    return Tooltip(
      message: tooltip,
      child: InkWell(
        key: const ValueKey('fterm-sessions-button'),
        onTap: () => widget.workspace.setOverlay(FtermOverlay.sessionPicker),
        child: SizedBox(
          width: hasSessions ? 30 : 24,
          height: tabBarHeight,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.dns_outlined, size: 14, color: color),
              if (badge != null)
                Positioned(
                  right: 1,
                  top: 3,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    decoration: BoxDecoration(
                      color: badge.fill,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      count > 9 ? '9+' : '$count',
                      style: TextStyle(
                        color: badge.text,
                        fontSize: 8,
                        fontWeight: FontWeight.bold,
                        height: 1.1,
                      ),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildShareActionButton(
    FtermPaneController focused,
    tui.TerminalColorTheme theme,
  ) {
    final fg = Color(theme.foreground.argb);
    final chromeBg = _chromeBackground(theme);
    final share = focused.shareSnapshot;
    final (icon, color, tooltip) = switch (share.state) {
      LocalShareState.unshared => (
        Icons.cast,
        fg.withValues(alpha: 0.72),
        'Share local pane (Ctrl+\\ b)',
      ),
      LocalShareState.connecting => (
        Icons.cast_connected,
        clampShellColorContrast(
          Color(theme.resolveAnsi256(3).argb),
          chromeBg,
          minRatio: 3.0,
        ),
        share.errorMessage != null
            ? 'Share retrying (${share.errorMessage}) — click to stop'
            : 'Connecting share... — click to stop',
      ),
      LocalShareState.live => (
        Icons.cast_connected,
        clampShellColorContrast(
          Color(theme.resolveAnsi256(2).argb),
          chromeBg,
          minRatio: 3.0,
        ),
        'Stop sharing local pane (${share.subscriberCount} viewers) (Ctrl+\\ b)',
      ),
      LocalShareState.error => (
        Icons.cast_connected,
        clampShellColorContrast(
          Color(theme.resolveAnsi256(1).argb),
          chromeBg,
          minRatio: 3.0,
        ),
        share.errorMessage != null
            ? 'Share error (${share.errorMessage}) — click to retry'
            : 'Share failed — click to retry',
      ),
    };
    return _chromeIconButton(
      key: const ValueKey('fterm-share-toggle'),
      tooltip: tooltip,
      icon: icon,
      color: color,
      onTap: () => unawaited(widget.workspace.togglePaneShare()),
    );
  }

  String _newTabButtonTooltip() {
    if (!widget.workspace.isDesktopHost) {
      return 'Sessions & relay';
    }
    if (widget.workspace.spawnableRemoteSessions.isNotEmpty) {
      return 'New local shell (right-click for remote)';
    }
    return 'New local shell';
  }

  void _onNewTabActionPressed() {
    if (widget.workspace.isDesktopHost) {
      unawaited(widget.workspace.openLocalShellTab());
      return;
    }
    widget.workspace.setOverlay(FtermOverlay.sessionPicker);
  }

  Future<void> _showNewTabContextMenu(Offset globalPosition) async {
    final overlayObj = Overlay.maybeOf(context)?.context.findRenderObject();
    if (overlayObj is! RenderBox) return;
    final action = await showMenu<_NewTabMenuAction>(
      context: context,
      popUpAnimationStyle: ftermPopupMenuAnimationStyle,
      position: RelativeRect.fromRect(
        Rect.fromLTWH(globalPosition.dx, globalPosition.dy, 0, 0),
        Offset.zero & overlayObj.size,
      ),
      items: _buildNewTabContextMenuItems(),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case _NewLocalShellMenuAction():
        unawaited(widget.workspace.openLocalShellTab());
      case _SpawnRemoteShellMenuAction(:final sessionRef):
        widget.workspace.requestRemoteShellSpawn(sessionRef);
      case _OpenSessionsPickerMenuAction():
        widget.workspace.setOverlay(FtermOverlay.sessionPicker);
    }
  }

  List<PopupMenuEntry<_NewTabMenuAction>> _buildNewTabContextMenuItems() {
    final ws = widget.workspace;
    final remoteItems = _buildNewTabRemoteMenuItems(
      ws.activeTabSpawnableRemoteSession,
      ws.spawnableRemoteSessions,
    );
    return <PopupMenuEntry<_NewTabMenuAction>>[
      if (ws.isDesktopHost)
        const PopupMenuItem<_NewTabMenuAction>(
          key: ValueKey('new-tab-menu-local'),
          value: _NewLocalShellMenuAction(),
          child: Text('New Local Shell'),
        ),
      if (ws.isDesktopHost && remoteItems.isNotEmpty) const PopupMenuDivider(),
      ...remoteItems,
      if (ws.isDesktopHost || remoteItems.isNotEmpty) const PopupMenuDivider(),
      const PopupMenuItem<_NewTabMenuAction>(
        key: ValueKey('new-tab-menu-sessions'),
        value: _OpenSessionsPickerMenuAction(),
        child: Text('Sessions & Shells...'),
      ),
    ];
  }

  List<PopupMenuEntry<_NewTabMenuAction>> _buildNewTabRemoteMenuItems(
    RemoteSessionEntry? activeRemote,
    List<RemoteSessionEntry> spawnable,
  ) {
    if (activeRemote != null) {
      final session = activeRemote.session;
      final ref = (
        connectionId: activeRemote.connectionId,
        sessionId: session.id,
      );
      final label = _remoteSessionLabel(session);
      return <PopupMenuEntry<_NewTabMenuAction>>[
        PopupMenuItem<_NewTabMenuAction>(
          key: ValueKey(buildQualifiedSessionKey('new-tab-menu-remote', ref)),
          value: _SpawnRemoteShellMenuAction(ref),
          child: Text('New Remote Shell ($label)'),
        ),
      ];
    }
    final distinctConnections = <RelayConnectionId>{
      for (final entry in spawnable) entry.connectionId,
    };
    final qualifyConnection = distinctConnections.length > 1;
    final labelCounts = <String, int>{};
    for (final entry in spawnable) {
      final label = _remoteSessionLabel(entry.session);
      labelCounts[label] = (labelCounts[label] ?? 0) + 1;
    }
    return <PopupMenuEntry<_NewTabMenuAction>>[
      for (final entry in spawnable)
        PopupMenuItem<_NewTabMenuAction>(
          key: ValueKey(
            buildQualifiedSessionKey('new-tab-menu-remote', (
              connectionId: entry.connectionId,
              sessionId: entry.session.id,
            )),
          ),
          value: _SpawnRemoteShellMenuAction((
            connectionId: entry.connectionId,
            sessionId: entry.session.id,
          )),
          child: Text(
            'New Remote Shell: '
            '${_disambiguatedRemoteLabel(entry, labelCounts, qualifyConnection: qualifyConnection)}',
          ),
        ),
    ];
  }

  String _disambiguatedRemoteLabel(
    RemoteSessionEntry entry,
    Map<String, int> labelCounts, {
    required bool qualifyConnection,
  }) {
    final session = entry.session;
    final baseLabel = _remoteSessionLabel(session);
    final disambiguated =
        (labelCounts[baseLabel] ?? 0) > 1 && baseLabel != session.id.value
        ? '$baseLabel (${session.id.value})'
        : baseLabel;
    if (!qualifyConnection) return disambiguated;
    final connName = widget.workspace.relayManager
        .connectionById(entry.connectionId)
        ?.profile
        .name;
    return connName != null && connName.isNotEmpty
        ? '$connName · $disambiguated'
        : disambiguated;
  }

  String _remoteSessionLabel(SessionSummary session) {
    final trimmed = session.title.trim();
    return trimmed.isNotEmpty ? trimmed : session.id.value;
  }

  Widget _chromeIconButton({
    required Key key,
    required String tooltip,
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    GestureTapDownCallback? onSecondaryTapDown,
  }) {
    final button = InkWell(
      key: key,
      onTap: onTap,
      child: SizedBox(
        width: 24,
        height: tabBarHeight,
        child: Icon(icon, size: 14, color: color),
      ),
    );
    return Tooltip(
      message: tooltip,
      child: onSecondaryTapDown == null
          ? button
          : GestureDetector(
              behavior: HitTestBehavior.opaque,
              onSecondaryTapDown: onSecondaryTapDown,
              child: button,
            ),
    );
  }

  Color _chromeBackground(tui.TerminalColorTheme theme) =>
      resolveShellChromeBackground(theme);

  Widget _buildDragOverlay(tui.TerminalColorTheme theme) {
    const scrim = Color(0xAA0D131F);
    final effectiveBg = Color.alphaBlend(scrim, Color(theme.background.argb));
    final borderColor = clampShellColorContrast(
      Color(theme.resolveAnsi256(2).argb),
      effectiveBg,
      minRatio: 3.0,
    );
    return IgnorePointer(
      child: Container(
        decoration: BoxDecoration(
          color: scrim,
          border: Border.all(color: borderColor, width: 2.0),
        ),
        padding: const EdgeInsets.all(24),
        child: const Center(
          child: Text(
            'Drop files to upload to remote host',
            style: TextStyle(
              color: Color(0xFFEAF2FF),
              fontSize: 16,
              fontWeight: FontWeight.bold,
              fontFamily: castPrimaryFontFamily,
            ),
          ),
        ),
      ),
    );
  }
}

final class _DraggableTabSlot extends StatelessWidget {
  static const double _indicatorWidth = 2.0;

  final String tabId;
  final int index;
  final Axis axis;
  final bool canDrag;
  final Color indicatorColor;
  final int Function(String draggedTabId) indexOfTab;
  final void Function(int oldIndex, int newIndex) onReorder;
  final Widget feedback;
  final Widget child;

  const _DraggableTabSlot({
    super.key,
    required this.tabId,
    required this.index,
    required this.axis,
    required this.canDrag,
    required this.indicatorColor,
    required this.indexOfTab,
    required this.onReorder,
    required this.feedback,
    required this.child,
  });

  static Size? _readSlotSize(BuildContext context) {
    if (!context.mounted) return null;
    final renderObj = context.findRenderObject();
    return renderObj is RenderBox && renderObj.hasSize ? renderObj.size : null;
  }

  Border? _buildDropIndicatorBorder(int draggedIndex) {
    if (draggedIndex < 0 || draggedIndex == index) return null;
    final side = BorderSide(color: indicatorColor, width: _indicatorWidth);
    final leading = draggedIndex > index;
    return switch (axis) {
      .horizontal => leading ? Border(left: side) : Border(right: side),
      .vertical => leading ? Border(top: side) : Border(bottom: side),
    };
  }

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) => details.data != tabId,
    onAcceptWithDetails: (details) {
      final oldIndex = indexOfTab(details.data);
      if (oldIndex < 0 || oldIndex == index) return;
      final newIndex = index > oldIndex ? index + 1 : index;
      onReorder(oldIndex, newIndex);
    },
    builder: (_, candidateData, _) {
      final draggedId = candidateData.isNotEmpty ? candidateData.first : null;
      final draggedIndex = draggedId == null ? -1 : indexOfTab(draggedId);
      return DecoratedBox(
        position: .foreground,
        decoration: BoxDecoration(
          border: _buildDropIndicatorBorder(draggedIndex),
        ),
        child: Draggable<String>(
          data: tabId,
          axis: axis,
          affinity: axis,
          maxSimultaneousDrags: canDrag ? 1 : 0,
          feedback: Builder(
            builder: (_) {
              final size = _readSlotSize(context);
              return Material(
                color: Colors.transparent,
                child: SizedBox(
                  key: const ValueKey('fterm-tab-drag-feedback'),
                  width: size?.width,
                  height: size?.height,
                  child: feedback,
                ),
              );
            },
          ),
          childWhenDragging: Opacity(opacity: 0.35, child: child),
          child: child,
        ),
      );
    },
  );
}

final class _TrailingTabDropTarget extends StatelessWidget {
  final Color indicatorColor;
  final int Function(String draggedTabId) indexOfTab;
  final int Function() tabCount;
  final void Function(int oldIndex, int newIndex) onReorder;
  final Widget child;

  const _TrailingTabDropTarget({
    required this.indicatorColor,
    required this.indexOfTab,
    required this.tabCount,
    required this.onReorder,
    required this.child,
  });

  @override
  Widget build(BuildContext context) => DragTarget<String>(
    onWillAcceptWithDetails: (details) {
      final oldIndex = indexOfTab(details.data);
      return oldIndex >= 0 && oldIndex < tabCount() - 1;
    },
    onAcceptWithDetails: (details) {
      final oldIndex = indexOfTab(details.data);
      final count = tabCount();
      if (oldIndex >= 0 && oldIndex < count - 1) {
        onReorder(oldIndex, count);
      }
    },
    builder: (_, candidateData, _) => DecoratedBox(
      position: .foreground,
      decoration: BoxDecoration(
        border: candidateData.isNotEmpty
            ? Border(left: BorderSide(color: indicatorColor, width: 2.0))
            : null,
      ),
      child: child,
    ),
  );
}

final class _TabDragFeedback extends StatelessWidget {
  final String title;
  final Color backgroundColor;
  final Color foregroundColor;
  final Color accentColor;
  final double height;
  final double? width;

  const _TabDragFeedback({
    required this.title,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.accentColor,
    required this.height,
    this.width,
  });

  @override
  Widget build(BuildContext context) => Container(
    width: width,
    height: height,
    constraints: width == null
        ? const BoxConstraints(minWidth: 72, maxWidth: 180)
        : null,
    padding: const EdgeInsets.symmetric(horizontal: 8),
    decoration: BoxDecoration(
      color: backgroundColor.withValues(alpha: 0.92),
      border: Border.all(color: accentColor.withValues(alpha: 0.8), width: 1),
      boxShadow: const [
        BoxShadow(
          color: Color(0x55000000),
          blurRadius: 8,
          offset: Offset(0, 2),
        ),
      ],
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: foregroundColor,
              fontSize: 11,
              fontWeight: FontWeight.w600,
              fontFamily: castPrimaryFontFamily,
            ),
          ),
        ),
      ],
    ),
  );
}

final class _WindowDragStrip extends StatelessWidget {
  final bool enableWindowDrag;
  final bool enableContextMenu;
  final bool contextMenuOnTapUp;
  final MethodChannel windowChannel;

  const _WindowDragStrip({
    super.key,
    required this.enableWindowDrag,
    this.enableContextMenu = false,
    this.contextMenuOnTapUp = false,
    required this.windowChannel,
  });

  @override
  Widget build(BuildContext context) {
    if (!enableWindowDrag) {
      return const SizedBox(height: _FtermShellScaffoldState.tabBarHeight);
    }
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => unawaited(
        windowChannel.invokeMethod<void>('startDrag').catchError((_) {}),
      ),
      onDoubleTap: () => unawaited(
        windowChannel.invokeMethod<void>('zoomWindow').catchError((_) {}),
      ),
      onSecondaryTapDown: enableContextMenu && !contextMenuOnTapUp
          ? (_) => unawaited(
              windowChannel
                  .invokeMethod<void>('showWindowMenu')
                  .catchError((_) {}),
            )
          : null,
      onSecondaryTapUp: enableContextMenu && contextMenuOnTapUp
          ? (details) => unawaited(
              windowChannel
                  .invokeMethod<void>('showWindowMenu', <String, Object?>{
                    'x': details.globalPosition.dx,
                    'y': details.globalPosition.dy,
                  })
                  .catchError((_) {}),
            )
          : null,
      child: const SizedBox(height: _FtermShellScaffoldState.tabBarHeight),
    );
  }
}

final class _SplitTreeView extends StatelessWidget {
  static const double dividerThickness = 1.0;
  static const double dividerHitThickness = 6.0;

  final SplitTreeNode node;
  final FtermTabState tab;
  final FtermWorkspaceController workspace;
  final tui.TerminalColorTheme theme;
  final Widget Function(String paneId) buildLeaf;

  const _SplitTreeView({
    super.key,
    required this.node,
    required this.tab,
    required this.workspace,
    required this.theme,
    required this.buildLeaf,
  });

  @override
  Widget build(BuildContext context) {
    switch (node) {
      case PaneLeaf(:final paneId):
        return buildLeaf(paneId);
      case final SplitNode split:
        return LayoutBuilder(
          builder: (layoutContext, constraints) =>
              _buildSplitLayout(layoutContext, split, constraints),
        );
    }
  }

  Widget _buildSplitLayout(
    BuildContext context,
    SplitNode split,
    BoxConstraints constraints,
  ) {
    final isHoriz = split.axis == SplitAxis.horizontal;
    final totalSpan = isHoriz ? constraints.maxWidth : constraints.maxHeight;
    final usableSpan = math.max(0.0, totalSpan - dividerThickness);
    final rawDpr =
        MediaQuery.maybeDevicePixelRatioOf(context) ??
        View.maybeOf(context)?.devicePixelRatio ??
        1.0;
    final dpr = rawDpr.isFinite && rawDpr > 0 ? rawDpr : 1.0;
    final rawFirstSpan = (usableSpan * split.ratio).clamp(0.0, usableSpan);
    final firstSpan = ((rawFirstSpan * dpr).roundToDouble() / dpr).clamp(
      0.0,
      usableSpan,
    );
    final dividerColor = Color(theme.foreground.argb).withValues(alpha: 0.22);

    final firstChild = _SplitTreeView(
      node: split.first,
      tab: tab,
      workspace: workspace,
      theme: theme,
      buildLeaf: buildLeaf,
    );
    final secondChild = _SplitTreeView(
      node: split.second,
      tab: tab,
      workspace: workspace,
      theme: theme,
      buildLeaf: buildLeaf,
    );
    final visualSpacer = SizedBox(
      width: isHoriz ? dividerThickness : null,
      height: isHoriz ? null : dividerThickness,
    );
    final layout = isHoriz
        ? Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: firstSpan, child: firstChild),
              visualSpacer,
              Expanded(child: secondChild),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(height: firstSpan, child: firstChild),
              visualSpacer,
              Expanded(child: secondChild),
            ],
          );

    final hitOffset =
        firstSpan - (dividerHitThickness - dividerThickness) * 0.5;
    final handle = _SplitDragHandle(
      key: ValueKey('splitter-hit-${split.splitId}'),
      splitId: split.splitId,
      axis: split.axis,
      color: dividerColor,
      ratio: split.ratio,
      usableSpan: usableSpan,
      onRatioChanged: (ratio) => workspace.setSplitRatio(split.splitId, ratio),
    );
    return Stack(
      fit: StackFit.expand,
      children: [
        layout,
        if (isHoriz)
          Positioned(
            left: hitOffset,
            top: 0,
            bottom: 0,
            width: dividerHitThickness,
            child: handle,
          )
        else
          Positioned(
            top: hitOffset,
            left: 0,
            right: 0,
            height: dividerHitThickness,
            child: handle,
          ),
      ],
    );
  }
}

final class _SplitDragHandle extends StatefulWidget {
  final String splitId;
  final SplitAxis axis;
  final Color color;
  final double ratio;
  final double usableSpan;
  final void Function(double nextRatio) onRatioChanged;

  const _SplitDragHandle({
    super.key,
    required this.splitId,
    required this.axis,
    required this.color,
    required this.ratio,
    required this.usableSpan,
    required this.onRatioChanged,
  });

  @override
  State<_SplitDragHandle> createState() => _SplitDragHandleState();
}

final class _SplitDragHandleState extends State<_SplitDragHandle> {
  double? _dragStartRatio;
  double _dragDeltaPx = 0.0;

  void _startDrag(DragStartDetails _) {
    _dragStartRatio = widget.ratio;
    _dragDeltaPx = 0.0;
  }

  void _updateDrag(double deltaPx) {
    if (widget.usableSpan <= 0) return;
    final startRatio = _dragStartRatio ?? widget.ratio;
    _dragDeltaPx += deltaPx;
    final nextRatio =
        ((widget.usableSpan * startRatio) + _dragDeltaPx) / widget.usableSpan;
    widget.onRatioChanged(nextRatio);
  }

  void _endDrag([Object? _]) {
    _dragStartRatio = null;
    _dragDeltaPx = 0.0;
  }

  @override
  Widget build(BuildContext context) {
    final isHoriz = widget.axis == SplitAxis.horizontal;
    return MouseRegion(
      cursor: isHoriz
          ? SystemMouseCursors.resizeLeftRight
          : SystemMouseCursors.resizeUpDown,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onHorizontalDragStart: isHoriz ? _startDrag : null,
        onHorizontalDragUpdate: isHoriz ? (d) => _updateDrag(d.delta.dx) : null,
        onHorizontalDragEnd: isHoriz ? _endDrag : null,
        onHorizontalDragCancel: isHoriz ? _endDrag : null,
        onVerticalDragStart: !isHoriz ? _startDrag : null,
        onVerticalDragUpdate: !isHoriz ? (d) => _updateDrag(d.delta.dy) : null,
        onVerticalDragEnd: !isHoriz ? _endDrag : null,
        onVerticalDragCancel: !isHoriz ? _endDrag : null,
        child: Center(
          child: SizedBox(
            key: ValueKey('splitter-${widget.splitId}'),
            width: isHoriz ? _SplitTreeView.dividerThickness : double.infinity,
            height: isHoriz ? double.infinity : _SplitTreeView.dividerThickness,
            child: ColoredBox(color: widget.color),
          ),
        ),
      ),
    );
  }
}

final class _FtermTerminalService implements TerminalService {
  final UrlOpener onOpenUrl;

  const _FtermTerminalService({required this.onOpenUrl});

  @override
  Future<String?> saveScreenshot(String basename, Uint8List bytes) =>
      const DefaultTerminalService().saveScreenshot(basename, bytes);

  @override
  Future<void> setClipboard(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  @override
  Future<String?> getClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return data?.text;
  }

  @override
  Future<bool> openUrl(String url) async {
    final parsed = Uri.tryParse(url);
    if (parsed == null) return false;
    onOpenUrl(parsed);
    return true;
  }
}

final class _CliShaderApprovalBannerHost extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final tui.TerminalColorTheme theme;
  final double topOffset;

  const _CliShaderApprovalBannerHost({
    required this.workspace,
    required this.theme,
    required this.topOffset,
  });

  @override
  Widget build(BuildContext context) {
    final approvals = workspace.pendingCliShaderApprovals;
    final conflict = workspace.activeCliFullPaneConflict;
    final blockedRemote = workspace.activeBlockedRemoteShadersNotice;
    if (approvals.isEmpty && conflict == null && blockedRemote == null) {
      return const SizedBox.shrink();
    }
    final palette = FtermOverlayPalette.fromTerminalTheme(theme);
    final Widget banner;
    if (approvals.isNotEmpty) {
      banner = _CliShaderTrustBanner(
        workspace: workspace,
        approval: approvals.first,
        queueLength: approvals.length,
        theme: theme,
        palette: palette,
      );
    } else if (conflict != null) {
      banner = _CliFullPaneConflictBanner(
        workspace: workspace,
        conflict: conflict,
        theme: theme,
        palette: palette,
      );
    } else {
      banner = _BlockedRemoteCliShadersBanner(
        workspace: workspace,
        notice: blockedRemote!,
        theme: theme,
        palette: palette,
      );
    }
    return Positioned(
      top: topOffset,
      left: 16,
      right: 16,
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 740),
          child: banner,
        ),
      ),
    );
  }
}

final class _BlockedRemoteCliShadersBanner extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final PendingBlockedRemoteShadersNotice notice;
  final tui.TerminalColorTheme theme;
  final FtermOverlayPalette palette;

  const _BlockedRemoteCliShadersBanner({
    required this.workspace,
    required this.notice,
    required this.theme,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Color(theme.foreground.argb);
    final bg = Color(theme.background.argb);
    final accent = Color(theme.cursorColor.argb);
    final surfaceBg = Color.lerp(bg, fg, 0.14)!.withValues(alpha: 0.97);

    return Material(
      color: Colors.transparent,
      child: Container(
        key: const ValueKey('cli-remote-shaders-blocked-banner'),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: surfaceBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.75), width: 1.5),
          boxShadow: const [
            BoxShadow(
              color: Color(0x88000000),
              blurRadius: 16,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, size: 16, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Remote session "${notice.paneLabel}" sent CLI shader effects',
                    style: TextStyle(
                      color: fg,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Remote CLI shaders are disabled by default. Enable built-in '
              'presets & cell transforms, or prompt before compiling custom GLSL.',
              style: TextStyle(color: fg.withValues(alpha: 0.82), fontSize: 12),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                BlenderButton(
                  buttonKey: const ValueKey('cli-remote-blocked-dismiss'),
                  label: 'Dismiss',
                  variant: .ghost,
                  palette: palette,
                  onPressed: () => workspace.dismissBlockedRemoteShadersNotice(
                    notice.paneId,
                  ),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-remote-enable-presets'),
                  label: 'Enable Presets & Transforms',
                  palette: palette,
                  onPressed: () => workspace.setRemoteCliShaderPolicy(
                    CliShaderPolicy.presetsAndTransforms,
                  ),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-remote-enable-prompt-glsl'),
                  label: 'Allow & Prompt Custom GLSL',
                  variant: .primary,
                  palette: palette,
                  onPressed: () => workspace.setRemoteCliShaderPolicy(
                    CliShaderPolicy.promptCustomGlsl,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _CliShaderTrustBanner extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final PendingCliShaderApproval approval;
  final int queueLength;
  final tui.TerminalColorTheme theme;
  final FtermOverlayPalette palette;

  const _CliShaderTrustBanner({
    required this.workspace,
    required this.approval,
    required this.queueLength,
    required this.theme,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Color(theme.foreground.argb);
    final bg = Color(theme.background.argb);
    final accent = Color(theme.cursorColor.argb);
    final shortHash = approval.sha256.length >= 16
        ? approval.sha256.substring(0, 16)
        : approval.sha256;
    final pinnedHash = approval.sha256;

    final surfaceBg = Color.lerp(bg, fg, 0.14)!.withValues(alpha: 0.97);
    final codeBg = bg.withValues(alpha: 0.92);

    return Material(
      color: Colors.transparent,
      child: Container(
        key: const ValueKey('cli-shader-approval-banner'),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: surfaceBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: accent.withValues(alpha: 0.85), width: 1.5),
          boxShadow: const [
            BoxShadow(
              color: Color(0x88000000),
              blurRadius: 18,
              offset: Offset(0, 6),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.auto_awesome, size: 18, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Approve Custom CLI GPU Shader "${approval.shaderId}"?',
                    style: TextStyle(
                      color: fg,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (queueLength > 1)
                  Text(
                    '1 of $queueLength pending',
                    key: const ValueKey('cli-shader-approval-queue-count'),
                    style: TextStyle(
                      color: fg.withValues(alpha: 0.78),
                      fontSize: 12,
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              'Pane "${approval.paneLabel}" requested compiling a custom GLSL '
              'fragment shader (SHA-256: $shortHash…).',
              style: TextStyle(color: fg.withValues(alpha: 0.82), fontSize: 12),
            ),
            const SizedBox(height: 10),
            Container(
              constraints: const BoxConstraints(maxHeight: 160),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: codeBg,
                borderRadius: BorderRadius.circular(6),
                border: Border.all(color: fg.withValues(alpha: 0.22)),
              ),
              child: SingleChildScrollView(
                child: Text(
                  approval.sourcePreview,
                  key: const ValueKey('cli-shader-approval-preview'),
                  style: TextStyle(
                    color: fg.withValues(alpha: 0.92),
                    fontFamily: castPrimaryFontFamily,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.end,
              children: [
                BlenderButton(
                  buttonKey: const ValueKey('cli-shader-deny-all'),
                  label: 'Deny All',
                  variant: .ghost,
                  palette: palette,
                  onPressed: () =>
                      workspace.denyAllPendingCliShaders(approval.paneId),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-shader-deny'),
                  label: 'Deny',
                  palette: palette,
                  onPressed: () => workspace.denyCliShaderHash(pinnedHash),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-shader-allow-once'),
                  label: 'Allow Once',
                  palette: palette,
                  onPressed: () => workspace.approveCliShaderHash(
                    pinnedHash,
                    remember: false,
                  ),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-shader-trust-hash'),
                  label: 'Always Trust Hash',
                  variant: .primary,
                  palette: palette,
                  onPressed: () => workspace.approveCliShaderHash(
                    pinnedHash,
                    remember: true,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _CliFullPaneConflictBanner extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final PendingCliFullPaneConflict conflict;
  final tui.TerminalColorTheme theme;
  final FtermOverlayPalette palette;

  const _CliFullPaneConflictBanner({
    required this.workspace,
    required this.conflict,
    required this.theme,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Color(theme.foreground.argb);
    final bg = Color(theme.background.argb);
    final accent = Color(theme.cursorColor.argb);
    return Material(
      color: Colors.transparent,
      child: Container(
        key: const ValueKey('cli-full-pane-conflict-banner'),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Color.lerp(bg, fg, 0.08),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: accent.withValues(alpha: 0.7)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Pane "${conflict.paneLabel}" requested full-pane shader '
              '"${conflict.shaderLabel}" while user shaders are active.',
              style: TextStyle(
                color: fg,
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              alignment: WrapAlignment.end,
              children: [
                BlenderButton(
                  buttonKey: const ValueKey('cli-conflict-keep-user'),
                  label: 'Keep User Only',
                  variant: .ghost,
                  palette: palette,
                  onPressed: () => workspace.resolveCliFullPaneConflict(
                    conflict.paneId,
                    CliFullPaneConflictChoice.keepUserOnly,
                  ),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-conflict-cli-replaces'),
                  label: 'CLI Replaces User',
                  palette: palette,
                  onPressed: () => workspace.resolveCliFullPaneConflict(
                    conflict.paneId,
                    CliFullPaneConflictChoice.cliReplacesUser,
                  ),
                ),
                BlenderButton(
                  buttonKey: const ValueKey('cli-conflict-cli-before'),
                  label: 'CLI Before User',
                  variant: .primary,
                  palette: palette,
                  onPressed: () => workspace.resolveCliFullPaneConflict(
                    conflict.paneId,
                    CliFullPaneConflictChoice.cliBeforeUser,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

final class _FolderStatusToastHost extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final tui.TerminalColorTheme theme;

  const _FolderStatusToastHost({required this.workspace, required this.theme});

  @override
  Widget build(BuildContext context) {
    final notice = workspace.folderStatusNotice;
    if (notice == null || workspace.activeOverlay != FtermOverlay.none) {
      return const SizedBox.shrink();
    }
    final palette = FtermOverlayPalette.fromTerminalTheme(theme);
    final isError = workspace.folderStatusNoticeIsError;
    final accent = isError ? palette.danger : palette.accent;
    return Padding(
      padding: .only(bottom: workspace.shadersEmergencyStopped ? 42 : 0),
      child: Material(
        color: Colors.transparent,
        elevation: 8,
        borderRadius: .circular(8),
        child: Container(
          key: const ValueKey('shell-folder-status-toast'),
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const .symmetric(horizontal: 10, vertical: 7),
          decoration: BoxDecoration(
            color: palette.surface,
            borderRadius: .circular(8),
            border: Border.all(color: accent),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Row(
            mainAxisSize: .min,
            children: [
              Icon(
                isError ? Icons.error_outline : Icons.folder_open,
                size: 14,
                color: accent,
              ),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  notice,
                  key: const ValueKey('shell-folder-status-notice'),
                  maxLines: 2,
                  overflow: .ellipsis,
                  style: TextStyle(color: palette.foreground, fontSize: 11.5),
                ),
              ),
              const SizedBox(width: 6),
              InkWell(
                key: const ValueKey('shell-folder-status-dismiss'),
                borderRadius: .circular(4),
                onTap: workspace.dismissFolderStatusNotice,
                child: Padding(
                  padding: const .all(2),
                  child: Icon(Icons.close, size: 13, color: palette.muted),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _ShaderEmergencyStopPill extends StatelessWidget {
  final FtermWorkspaceController workspace;

  const _ShaderEmergencyStopPill({required this.workspace});

  @override
  Widget build(BuildContext context) {
    final reason = workspace.shaderEmergencyStopReason;
    final tooltip = reason == null
        ? 'All GPU shaders bypassed via Emergency Stop.'
        : 'Emergency Stop: $reason';
    return Positioned(
      bottom: 14,
      right: 14,
      child: Material(
        color: Colors.transparent,
        elevation: 12,
        borderRadius: BorderRadius.circular(20),
        child: Tooltip(
          message: tooltip,
          child: Container(
            key: const ValueKey('fterm-shader-estop-pill'),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFFB42318),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFFFE4E6), width: 1.5),
              boxShadow: const [
                BoxShadow(
                  color: Color(0xAA000000),
                  blurRadius: 14,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.warning_amber_rounded,
                  size: 16,
                  color: Color(0xFFFFFFFF),
                ),
                const SizedBox(width: 6),
                const Text(
                  'Shaders Stopped (Ctrl+Shift+F6)',
                  style: TextStyle(
                    color: Color(0xFFFFFFFF),
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    fontFamily: castPrimaryFontFamily,
                  ),
                ),
                const SizedBox(width: 8),
                InkWell(
                  key: const ValueKey('fterm-shader-estop-resume'),
                  borderRadius: BorderRadius.circular(12),
                  onTap: () =>
                      unawaited(workspace.resumeShadersFromEmergencyStop()),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFFFFFFF),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Text(
                      'Resume',
                      style: TextStyle(
                        color: Color(0xFF912018),
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        fontFamily: castPrimaryFontFamily,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _ScaffoldAutomationPointerDispatcher
    implements AutomationPointerDispatcher {
  final Map<String, GlobalKey<State<TerminalSurface>>> _surfaceKeys;
  final bool Function() _isMounted;

  const _ScaffoldAutomationPointerDispatcher({
    required this._surfaceKeys,
    required this._isMounted,
  });

  TerminalSurfaceState? _resolveSurface(String paneId) {
    if (!_isMounted()) return null;
    final state = _surfaceKeys[paneId]?.currentState;
    return state is TerminalSurfaceState ? state : null;
  }

  @override
  bool injectPointer({
    required String paneId,
    required double x,
    required double y,
    bool pressed = false,
  }) {
    final surface = _resolveSurface(paneId);
    if (surface == null) return false;
    surface.injectShaderPointerNormalized(x: x, y: y, pressed: pressed);
    return true;
  }

  @override
  bool clearPointer({required String paneId}) {
    final surface = _resolveSurface(paneId);
    if (surface == null) return false;
    surface.clearInjectedShaderPointer();
    return true;
  }
}

String _formatAutomationIndicatorTooltip(AutomationDriverViewModel driver) {
  final scope = driver.allowPty ? 'Base + PTY' : 'Base only';
  return 'Automation driver listening on 127.0.0.1:${driver.port} ($scope) '
      '— Open Automation settings';
}

/// Returns the opaque tab bar and chrome background derived from [theme].
Color resolveShellChromeBackground(tui.TerminalColorTheme theme) {
  final bg = Color(theme.background.argb);
  final isDark = theme.brightness == .dark;
  return isDark
      ? Color.lerp(bg, const Color(0xFFFFFFFF), 0.05)!
      : Color.lerp(bg, const Color(0xFF000000), 0.05)!;
}

/// Clamps [foreground] lightness in OKLab until WCAG 2.1 contrast against
/// [background] is at least [minRatio].
Color clampShellColorContrast(
  Color foreground,
  Color background, {
  required double minRatio,
}) {
  final adjusted = tui.TerminalContrast.enforceMinimumContrast(
    tui.Color.argb(foreground.toARGB32()),
    tui.Color.argb(background.toARGB32()),
    minRatio: minRatio,
  );
  return Color(adjusted.argb);
}

/// Resolves WCAG 1.4.11 (`>= 3.0:1`) search highlight fills over
/// `theme.background`.
({Color match, Color activeMatch}) resolveShellSearchHighlightColors(
  tui.TerminalColorTheme theme,
) {
  final bg = Color(theme.background.argb);
  return (
    match: clampShellColorContrast(
      Color(theme.resolveAnsi256(4).argb),
      bg,
      minRatio: 3.0,
    ),
    activeMatch: clampShellColorContrast(
      Color(theme.resolveAnsi256(3).argb),
      bg,
      minRatio: 3.0,
    ),
  );
}

/// Resolves a solid badge's `fill` (`>= 3.0:1` against [surfaceBackground]) and
/// `text` (`>= 4.5:1` against `fill`) for shell chrome and tab counters.
({Color fill, Color text}) resolveShellSolidBadgeColors({
  required Color rawFill,
  required Color preferredText,
  required Color surfaceBackground,
}) {
  final fill = clampShellColorContrast(
    rawFill,
    surfaceBackground,
    minRatio: 3.0,
  );
  final text = clampShellColorContrast(preferredText, fill, minRatio: 4.5);
  return (fill: fill, text: text);
}

/// Resolves the `NEW` What's New pill fill and WCAG AA (`>= 4.5:1`) accent
/// foreground over the shell chrome bar.
({Color fill, Color foreground}) resolveWhatsNewPillColors(
  tui.TerminalColorTheme theme,
) {
  final chromeBg = resolveShellChromeBackground(theme);
  final rawAccent = Color(theme.resolveAnsi256(4).argb);
  final fill = rawAccent.withValues(alpha: 0.18);
  final effectiveBackground = Color.alphaBlend(fill, chromeBg);
  final foreground = clampShellColorContrast(
    rawAccent,
    effectiveBackground,
    minRatio: 4.5,
  );
  return (fill: fill, foreground: foreground);
}

Color _automationIndicatorDotColor(
  tui.TerminalColorTheme theme, {
  required bool allowPty,
  Color? background,
}) => clampShellColorContrast(
  allowPty
      ? Color(theme.resolveAnsi256(3).argb)
      : Color(theme.resolveAnsi256(4).argb),
  background ?? resolveShellChromeBackground(theme),
  minRatio: 3.0,
);

final class _AutomationActiveIndicator extends StatelessWidget {
  final AutomationDriverViewModel driver;
  final tui.TerminalColorTheme theme;
  final double height;
  final VoidCallback onTap;

  const _AutomationActiveIndicator({
    required this.driver,
    required this.theme,
    required this.height,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Color(theme.foreground.argb);
    final dotColor = _automationIndicatorDotColor(
      theme,
      allowPty: driver.allowPty,
    );
    return Tooltip(
      message: _formatAutomationIndicatorTooltip(driver),
      child: InkWell(
        key: const ValueKey('fterm-automation-indicator'),
        onTap: onTap,
        child: SizedBox(
          width: 24,
          height: height,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(
                Icons.api_outlined,
                size: 14,
                color: fg.withValues(alpha: 0.72),
              ),
              Positioned(
                right: 3,
                top: 5,
                child: Container(
                  key: const ValueKey('fterm-automation-indicator-dot'),
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: dotColor,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

final class _AutomationCornerPill extends StatelessWidget {
  final AutomationDriverViewModel driver;
  final tui.TerminalColorTheme theme;
  final double topOffset;
  final VoidCallback onTap;

  const _AutomationCornerPill({
    required this.driver,
    required this.theme,
    required this.topOffset,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = Color(theme.foreground.argb);
    final bg = Color(theme.background.argb);
    final pillFill = Color.lerp(bg, fg, 0.14)!.withValues(alpha: 0.88);
    final pillBg = Color.alphaBlend(pillFill, bg);
    final dotColor = _automationIndicatorDotColor(
      theme,
      allowPty: driver.allowPty,
      background: pillBg,
    );
    return Positioned(
      top: topOffset,
      right: 8,
      child: Material(
        color: Colors.transparent,
        child: Tooltip(
          message: _formatAutomationIndicatorTooltip(driver),
          child: InkWell(
            key: const ValueKey('fterm-automation-corner-pill'),
            borderRadius: BorderRadius.circular(4),
            onTap: onTap,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: pillFill,
                borderRadius: BorderRadius.circular(4),
                border: Border.all(color: fg.withValues(alpha: 0.2)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.api_outlined,
                    size: 12,
                    color: fg.withValues(alpha: 0.78),
                  ),
                  const SizedBox(width: 4),
                  Container(
                    key: const ValueKey('fterm-automation-corner-pill-dot'),
                    width: 6,
                    height: 6,
                    decoration: BoxDecoration(
                      color: dotColor,
                      shape: BoxShape.circle,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
