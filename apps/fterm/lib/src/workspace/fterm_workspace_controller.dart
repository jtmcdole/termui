import 'dart:async';
import 'dart:collection' show UnmodifiableMapView;
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui show AppExitResponse, AppExitType;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart'
    show ChangeNotifier, VoidCallback, listEquals;
import 'package:flutter/services.dart'
    show Clipboard, ClipboardData, PlatformException, ServicesBinding;
import 'package:flutter/widgets.dart' show StringCharacters;
import 'package:path/path.dart' as p;
import 'package:termui/termui.dart' as tui;
import 'package:termui_audio_flutter/termui_audio_flutter.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_flutter/termui_flutter.dart'
    show
        BuiltinShaders,
        DiagnosableShaderBackend,
        GpuFrameWatchdog,
        ShaderAnimationMode,
        ShaderBackendDiagnostics,
        ShaderBackendKind,
        ShaderCompileException,
        ShaderDiagnostic,
        ShaderFrameBudget,
        ShaderPassSpec,
        ShaderStageHint,
        ShadertoyGlslAnalysis,
        ShadertoyGlslShim,
        TerminalSearchHighlight,
        TerminalShaderConfig,
        TerminalShaderController,
        TerminalShaderPreset,
        TerminalShaderStage;
import 'package:termui_pty/termui_pty.dart';

import '../about/about_repository.dart';
import '../about/about_service.dart';
import '../about/about_view_model.dart';
import '../audio/fterm_audio_controller.dart';
import '../automation/automation_driver_controller.dart';
import '../automation/automation_models.dart';
import '../automation/automation_router.dart';
import '../desktop_launch_env.dart';
import '../feedback/diagnostic_log.dart';
import '../feedback/feedback_models.dart';
import '../font_loader.dart';
import '../fonts/font_catalog_controller.dart';
import '../fonts/google_font_service.dart';
import '../fonts/system_font_models.dart';
import '../fonts/system_font_service.dart';
import '../launch_config.dart';
import '../perf/fterm_trace_recorder.dart';
import '../perf/trace_exporter.dart';
import '../settings_storage.dart';
import '../shader_editor/shader_editor_controller.dart';
import '../shader_editor/shader_editor_pane.dart';
import '../shader_profile_store.dart';
import '../themes/theme_catalog_controller.dart';
import '../themes/theme_catalog_models.dart';
import '../themes/theme_user_store.dart';
import '../update/update_service.dart';
import '../update/update_view_model.dart';
import 'cli_shader_state.dart';
import 'fterm_pane_controller.dart';
import 'local_host_driver.dart';
import 'relay_connection_manager.dart';
import 'relay_connection_models.dart';
import 'shader_guard_machine.dart';
import 'split_tree_model.dart';
import 'tab_color_palette.dart';
import 'tab_shader_rules.dart';
import 'workspace_lifecycle_machine.dart';
import 'workspace_overlay_machine.dart';
import 'workspace_overlay_types.dart';

export 'relay_connection_models.dart';
export 'workspace_overlay_types.dart';

typedef _WhatsNewPreviewSnapshot = ({
  List<String> backgroundChain,
  List<String> foregroundChain,
  double backgroundOpacity,
  bool showPerfHud,
});

typedef _CommandPalettePreviewSnapshot = ({
  String? paneId,
  int? scrollOffsetLines,
  String? editorPaneId,
  ({tui.TextSelection selection, int scrollOffset})? editorNavigation,
});

final class _PendingRemoteSpawn {
  final RelayConnectionId connectionId;
  final Set<SessionId> baselineSessionIds;
  final SplitAxis? splitAxis;
  final String? targetPaneId;
  final Timer timeoutTimer;

  const _PendingRemoteSpawn({
    required this.connectionId,
    required this.baselineSessionIds,
    required this.timeoutTimer,
    this.splitAxis,
    this.targetPaneId,
  });
}

final class _ChromeChangeNotifier extends ChangeNotifier {
  void emitChange() => notifyListeners();
}

/// Mutable state for a single workspace tab and its binary split tree.
final class FtermTabState {
  /// Stable unique tab identifier.
  final String tabId;

  /// Binary split layout and focused/zoomed pane state for this tab.
  SplitTreeModel splitTree;

  /// Optional user-pinned custom tab title (`Ctrl+\ r`).
  String? pinnedTitle;

  /// Optional assigned palette color / group name (e.g. `Charple`, `Prod`).
  String? colorName;

  /// Optional direct or fallback packed ARGB color (`0xAARRGGBB`).
  int? customColorArgb;

  /// Whether the user explicitly cleared this tab's color (suppresses
  /// auto-color rules on this tab until a color is assigned again).
  bool colorExplicitlyCleared;

  /// Auto-color palette group name latched under [TabAutoColorMode.onOpen].
  String? latchedAutoColorName;

  /// Auto-color ARGB latched under [TabAutoColorMode.onOpen].
  int? latchedAutoColorArgb;

  /// Optional manually pinned shader specification for this tab (including
  /// [TabShaderSpec.none] to disable both auto-rules and workspace globals).
  TabShaderSpec? pinnedShader;

  /// Whether the user explicitly cleared an auto-matched shader on this tab
  /// (suppresses auto-shader rules until pinned, renamed, or matched by a
  /// newly saved rule).
  bool shaderExplicitlyCleared;

  /// Unread `BEL` badge counter accumulated while this tab is backgrounded.
  int unreadBellCount = 0;

  /// Creates a tab wrapping [splitTree].
  FtermTabState({
    required this.tabId,
    required this.splitTree,
    this.pinnedTitle,
    this.colorName,
    this.customColorArgb,
    this.colorExplicitlyCleared = false,
    this.latchedAutoColorName,
    this.latchedAutoColorArgb,
    this.pinnedShader,
    this.shaderExplicitlyCleared = false,
  });

  /// Whether a user-pinned title currently overrides live shell titles.
  bool get isUserPinned => pinnedTitle != null && pinnedTitle!.isNotEmpty;

  /// Resolves a single terminal [pane]'s own live title (`remote.displayTitle`
  /// > `shellTitle` > `basename(cwd)` > `'shell'`).
  static String resolvePaneTitle(FtermPaneController pane) {
    final remote = pane.remotePort;
    if (remote != null) {
      final title = remote.displayTitle.trim();
      return title.isNotEmpty ? title : remote.sessionId.value;
    }
    if (pane.shellTitle.isNotEmpty) return pane.shellTitle;
    final cwd = pane.localHost?.port.workingDirectory;
    if (cwd != null && cwd.trim().isNotEmpty) {
      final base = p.basename(cwd.trim());
      return base.isNotEmpty ? base : cwd.trim();
    }
    return 'shell';
  }

  /// Resolves display title (`pinnedTitle` > editor/live shell title > fallback).
  String resolveTitle(
    Map<String, FtermPaneController> panes, {
    Map<String, ShaderEditorPane>? editorPanes,
  }) {
    final pinned = pinnedTitle;
    if (pinned != null && pinned.isNotEmpty) return pinned;
    final editor = editorPanes?[splitTree.focusedPaneId];
    if (editor != null) {
      return editor.isDirty ? '${editor.shaderName}*' : editor.shaderName;
    }
    final focused = panes[splitTree.focusedPaneId];
    if (focused == null) return 'fterm';
    return resolvePaneTitle(focused);
  }

  /// Whether all panes in this tab have exited.
  bool isExited(
    Map<String, FtermPaneController> panes, {
    Map<String, ShaderEditorPane>? editorPanes,
  }) {
    final ids = splitTree.paneIds;
    if (ids.isEmpty) return false;
    for (final id in ids) {
      if (editorPanes?.containsKey(id) ?? false) return false;
      final pane = panes[id];
      if (pane != null && !pane.hasExited) return false;
    }
    return true;
  }

  /// Highest relay subscriber count across panes in this tab.
  int viewerCount(
    Map<String, FtermPaneController> panes, {
    int Function(RemoteSessionRef ref)? remoteSubscriberCount,
  }) {
    var count = 0;
    for (final id in splitTree.paneIds) {
      final pane = panes[id];
      if (pane == null) continue;
      if (pane.isLocal) {
        count = math.max(count, pane.shareSnapshot.subscriberCount);
      } else if (pane.remoteSessionRef case final ref?) {
        count = math.max(count, remoteSubscriberCount?.call(ref) ?? 0);
      }
    }
    return count;
  }

  /// Highest-priority active relay share state across local panes in this tab
  /// (`live` > `connecting` > `error`), or `null` when no local pane is shared.
  LocalShareState? shareState(Map<String, FtermPaneController> panes) {
    LocalShareState? best;
    for (final id in splitTree.paneIds) {
      final pane = panes[id];
      if (pane == null || !pane.isLocal) continue;
      switch (pane.shareSnapshot.state) {
        case .live:
          return .live;
        case .connecting:
          best = .connecting;
        case .error:
          best ??= .error;
        case .unshared:
          break;
      }
    }
    return best;
  }

  /// Whether any local pane in this tab is currently sharing to a relay.
  bool isShared(Map<String, FtermPaneController> panes) =>
      shareState(panes) != null;

  /// Whether any pane in this tab is connected to a remote relay session.
  bool isRemote(Map<String, FtermPaneController> panes) {
    for (final id in splitTree.paneIds) {
      final pane = panes[id];
      if (pane != null && !pane.isLocal) return true;
    }
    return false;
  }
}

/// Lifecycle state of the legacy single-relay compatibility bridge.
///
/// Temporary bridge kept for PR 4A while `FtermOverlay.connect` still exists;
/// removed in PR 4C once `Settings > Connections` replaces the Connect modal.
enum FtermRelayState {
  /// No relay profile or launch target is configured.
  unconfigured,

  /// A relay connection is active or configured to connect.
  active,

  /// A configured relay was explicitly disabled by the user.
  disabled,
}

/// Top-level workspace coordinator unifying local desktop shells, remote relay
/// sessions, binary split trees, audio chimes, settings, and modal overlays.
final class FtermWorkspaceController extends ChangeNotifier {
  static int _idCounter = 0;

  /// Launch configuration resolved from CLI, env, and URL fragments.
  final CastLaunchConfig launchConfig;

  /// Pure-Dart multi-relay connection manager owning transports, credentials,
  /// per-connection upload coordinators, and IAP token caches.
  late final RelayConnectionManager relayManager;

  /// Native desktop shell host driver (or Web stub where unsupported).
  final LocalHostDriver localHostDriver;

  /// Audio synthesis and clip engine controller.
  final FtermAudioController audioController;

  final SettingsStorage _storage;
  final ThrottledSettingsSaver _settingsSaver;
  final Duration _resizeDebounce;
  final Duration _remoteSpawnTimeout;
  final Clock _clock;
  final void Function(tui.Buffer buffer)? _onFrameRedrawn;
  final DesktopIapProviderBuilder _iapProviderBuilder;
  final String? Function() _gcloudPathProber;
  final Future<String?> Function() _clipboardReader;
  final Future<void> Function(String text) _clipboardWriter;
  final CastClientRepository? _injectedRepository;
  bool _consumedInjectedRepository = false;

  /// Fallback terminal font size (in logical pixels) when preferences omit it.
  final double defaultFontSize;

  /// Unmodifiable set of runtime feature flag identifiers shared across
  /// Settings UI, Settings search, Command Palette, and Shortcut Dispatch.
  final Set<String> enabledFeatures;

  final List<FtermTabState> _tabs = [];
  final Map<String, FtermPaneController> _panes = {};
  late final Map<String, FtermPaneController> _panesView =
      UnmodifiableMapView<String, FtermPaneController>(_panes);
  final Map<String, ShaderEditorPane> _editorPanes = {};
  late final Map<String, ShaderEditorPane> _editorPanesView =
      UnmodifiableMapView<String, ShaderEditorPane>(_editorPanes);
  final Map<String, VoidCallback> _editorListeners = <String, VoidCallback>{};
  final Set<String> _pendingEditorShaderNames = <String>{};
  int _untitledShaderCounter = 0;
  final Set<RemoteSessionRef> _dismissedRemoteSessions = <RemoteSessionRef>{};
  final Set<String> _togglingSharePaneIds = {};
  final Set<String> _quitOnExitPaneIds = {};
  int _updateSwapGeneration = 0;
  bool _quitOnExitPending = false;
  Future<void>? _activeQuitOnExit;
  final List<_PendingRemoteSpawn> _pendingRemoteSpawns = [];
  WebWorkspaceResumeSnapshot _pendingWebResumeSnapshot;
  bool _webResumeReconciled;
  List<RelayConnectionId>? _pendingShareTargetCandidates;
  String? _pendingShareTargetPaneId;
  final _ChromeChangeNotifier _chromeNotifier = _ChromeChangeNotifier();

  late final WorkspaceLifecycleMachine _lifecycle;
  late final WorkspaceOverlayMachine _overlayMachine;
  late final ShaderGuardMachine _shaderGuard;

  /// Desktop auto-update ViewModel (fine-grained progress + coarse chrome cues).
  late final UpdateViewModel updateViewModel;

  /// About & open-source licenses ViewModel shared by modal overlays.
  late final AboutViewModel aboutViewModel;

  /// Loopback HTTP automation driver lifecycle and configuration controller.
  late final AutomationDriverController _automationDriver;
  late final AutomationRouter _automationRouter;

  /// Catalog controller managing bundled, system, and Google Fonts.
  late final FontCatalogController fontCatalog;

  /// Catalog controller managing built-in, curated, and user color themes.
  final ThemeCatalogController themeCatalog;
  bool _hasThemePreview = false;
  tui.TerminalBrightness? _previewBaseBrightness;
  int _fontSelectionSeq = 0;
  final AutomationWindowBridge _windowBridge;
  WindowGeometry? _lastRestoredWindowGeometry;
  AutomationPointerDispatcher? _automationPointerDispatcher;
  _CommandPalettePreviewSnapshot? _commandPalettePreviewSnapshot;

  /// Cross-platform performance trace recorder bound to this workspace.
  late final FtermTraceRecorder traceRecorder;
  final bool _ownsTraceRecorder;
  final Future<void> Function() _onRequestExit;
  final Future<bool> Function(List<String> args) _onRelaunchApp;
  final GpuDriverPreference _initialGpuDriverPreference;
  LinuxWindowDecorationMode _initialLinuxWindowDecorationMode;
  WindowsWindowDecorationMode _activeWindowsWindowDecorationMode;
  String? _activeGpuAdapterName;
  int? _activeGpuVramMb;

  /// Bounded in-memory sanitized diagnostic log for opt-in issue reports.
  final FtermDiagnosticLog diagnosticLog;
  final bool _ownsDiagnosticLog;
  final TerminalShaderController _shaderController;
  final bool _ownsShaderController;
  final ShaderProfileStore _shaderProfileStore;
  final bool _ownsShaderProfileStore;
  final Future<void> Function(String directoryPath)? _openDirectoryHandler;
  StreamSubscription<ShaderDirectoryChange>? _shaderWatchSubscription;

  /// Maximum number of automatic shader Emergency Stop recoveries permitted
  /// within [shaderAutoRecoveryWindow] before latching a permanent stop.
  static const int maxShaderAutoRecoveries =
      ShaderGuardMachine.defaultMaxAutoRecoveries;

  /// Sliding time window applied to [maxShaderAutoRecoveries].
  static const Duration shaderAutoRecoveryWindow =
      ShaderGuardMachine.defaultAutoRecoveryWindow;

  TerminalShaderConfig _activeShaderConfig = TerminalShaderConfig.empty;
  TerminalShaderConfig _lastSyncedShaderConfig = TerminalShaderConfig.empty;
  Future<void>? _activeShaderSync;
  bool _shaderSyncPending = false;
  final Map<String, TabShaderSpec> _latchedPaneAutoShaders =
      <String, TabShaderSpec>{};
  final Map<String, String> _latchedPaneAutoShaderPatterns = <String, String>{};
  bool _suppressCliPolicyShaderSync = false;
  Map<String, List<double>> _shaderParamsByPass = <String, List<double>>{};
  List<String> _availableCustomShaders = const <String>[];
  final Map<String, ShadertoyGlslAnalysis> _customShaderAnalyses =
      <String, ShadertoyGlslAnalysis>{};
  String? _lastShaderAssetError;
  String? _lastWallpaperError;
  String? _lastLoggedShareError;
  bool _lastUpdateWasError = false;

  CastWorkspaceSettings _workspaceSettings;
  FtermPreferences _preferences;
  int? _sessionScrollbackOverride;
  tui.TerminalBrightness _platformBrightness;
  TerminalColorResolver _colorResolver;

  int _activeTabIndex = 0;
  _WhatsNewPreviewSnapshot? _whatsNewPreviewSnapshot;
  bool _leaderArmed = false;
  bool _workspaceVisible = true;
  bool _windowSizeMoveActive = false;
  bool _windowFocused = true;
  int _bellEventsCount = 0;
  int _audioEventsCount = 0;
  int _titleEventsCount = 0;
  static const String _visibilityWatchdogSource = 'visibility';
  static const String _sizeMoveWatchdogSource = 'size_move';
  static const Duration _folderNoticeDuration = Duration(seconds: 4);

  String? _statusBanner;
  int _globalDisconnectEpoch = 0;
  String? _folderStatusNotice;
  bool _folderStatusNoticeIsError = false;
  Timer? _folderNoticeTimer;
  final Set<String> _inFlightFolderOpens = <String>{};
  String? _lastConnectError;

  /// Creates the workspace coordinator for `fterm`.
  factory FtermWorkspaceController({
    required CastLaunchConfig launchConfig,
    CastClientRepository? repository,
    RelayRepositoryFactory? relayRepositoryFactory,
    required LocalHostDriver localHostDriver,
    required FtermAudioController audioController,
    required SettingsStorage storage,
    DockPosition defaultDockPosition = DockPosition.top,
    double defaultFontSize = FtermPreferences.defaultFontSize,
    tui.TerminalBrightness initialBrightness = tui.TerminalBrightness.dark,
    Duration resizeDebounce = const Duration(milliseconds: 32),
    Duration remoteSpawnTimeout = const Duration(seconds: 10),
    Clock? clock,
    UpdateService? updateService,
    UpdateTimerFactory? updateTimerFactory,
    AboutService? aboutService,
    FtermDiagnosticLog? diagnosticLog,
    TerminalShaderController? shaderController,
    ShaderProfileStore? shaderProfileStore,
    FtermTraceRecorder? traceRecorder,
    Future<void> Function()? onRequestExit,
    Future<bool> Function(List<String> args)? onRelaunchApp,
    Future<void> Function(String directoryPath)? openDirectoryHandler,
    DesktopIapProviderBuilder? iapProviderBuilder,
    String? Function()? gcloudPathProber,
    void Function(tui.Buffer buffer)? onFrameRedrawn,
    AutomationWindowBridge? automationWindowBridge,
    AutomationHttpServerBackend? automationServerBackend,
    AutomationPointerDispatcher? automationPointerDispatcher,
    Future<void> Function()? automationFrameSettle,
    Future<String?> Function()? clipboardReader,
    Future<void> Function(String text)? clipboardWriter,
    SystemFontService? systemFontService,
    GoogleFontService? googleFontService,
    ThemeUserStore? themeUserStore,
    ThemeCatalogBundleLoader? themeCatalogLoader,
    Set<String> enabledFeatures = const <String>{},
  }) => FtermWorkspaceController._(
    launchConfig: launchConfig,
    injectedRepository: repository,
    relayRepositoryFactory: relayRepositoryFactory,
    localHostDriver: localHostDriver,
    audioController: audioController,
    storage: storage,
    defaultFontSize: defaultFontSize,
    enabledFeatures: enabledFeatures,
    initialSettings: loadStoredSettings(
      storage,
      defaultDockPosition: defaultDockPosition,
    ),
    initialPreferences: loadStoredPreferences(storage),
    initialWebResumeSnapshot: localHostDriver.isSupported
        ? WebWorkspaceResumeSnapshot.empty
        : loadWebWorkspaceResumeSnapshot(storage),
    initialBrightness: initialBrightness,
    resizeDebounce: resizeDebounce,
    remoteSpawnTimeout: remoteSpawnTimeout,
    clock: clock,
    updateService: updateService,
    updateTimerFactory: updateTimerFactory,
    aboutService: aboutService,
    diagnosticLog: diagnosticLog,
    shaderController: shaderController,
    shaderProfileStore: shaderProfileStore,
    traceRecorder: traceRecorder,
    onRequestExit: onRequestExit,
    onRelaunchApp: onRelaunchApp,
    openDirectoryHandler: openDirectoryHandler,
    iapProviderBuilder: iapProviderBuilder,
    gcloudPathProber: gcloudPathProber,
    onFrameRedrawn: onFrameRedrawn,
    automationWindowBridge: automationWindowBridge,
    automationServerBackend: automationServerBackend,
    automationPointerDispatcher: automationPointerDispatcher,
    automationFrameSettle: automationFrameSettle,
    clipboardReader: clipboardReader,
    clipboardWriter: clipboardWriter,
    systemFontService: systemFontService,
    googleFontService: googleFontService,
    themeCatalog: ThemeCatalogController(
      userStore: themeUserStore,
      bundleAssetLoader: themeCatalogLoader,
    ),
  );

  FtermWorkspaceController._({
    required this.launchConfig,
    required CastClientRepository? injectedRepository,
    required RelayRepositoryFactory? relayRepositoryFactory,
    required this.localHostDriver,
    required this.audioController,
    required SettingsStorage storage,
    required this.defaultFontSize,
    required Set<String> enabledFeatures,
    required CastWorkspaceSettings initialSettings,
    required FtermPreferences initialPreferences,
    required WebWorkspaceResumeSnapshot initialWebResumeSnapshot,
    required tui.TerminalBrightness initialBrightness,
    required this._resizeDebounce,
    required this._remoteSpawnTimeout,
    required Clock? clock,
    required UpdateService? updateService,
    required UpdateTimerFactory? updateTimerFactory,
    required AboutService? aboutService,
    required FtermDiagnosticLog? diagnosticLog,
    required TerminalShaderController? shaderController,
    required ShaderProfileStore? shaderProfileStore,
    required FtermTraceRecorder? traceRecorder,
    required Future<void> Function()? onRequestExit,
    required Future<bool> Function(List<String> args)? onRelaunchApp,
    required this._openDirectoryHandler,
    required DesktopIapProviderBuilder? iapProviderBuilder,
    required String? Function()? gcloudPathProber,
    required this._onFrameRedrawn,
    required AutomationWindowBridge? automationWindowBridge,
    required AutomationHttpServerBackend? automationServerBackend,
    required AutomationPointerDispatcher? automationPointerDispatcher,
    required Future<void> Function()? automationFrameSettle,
    required Future<String?> Function()? clipboardReader,
    required Future<void> Function(String text)? clipboardWriter,
    required SystemFontService? systemFontService,
    required GoogleFontService? googleFontService,
    required this.themeCatalog,
  }) : enabledFeatures = enabledFeatures.isEmpty
           ? const <String>{}
           : Set<String>.unmodifiable(enabledFeatures),
       _storage = storage,
       _settingsSaver = ThrottledSettingsSaver(storage),
       _clock = clock ?? const Clock(),
       _pendingWebResumeSnapshot = initialWebResumeSnapshot,
       _webResumeReconciled =
           localHostDriver.isSupported || initialWebResumeSnapshot.isEmpty,
       _iapProviderBuilder = iapProviderBuilder ?? buildDesktopIapTokenProvider,
       _gcloudPathProber = gcloudPathProber ?? probeDesktopGcloudExecutable,
       _clipboardReader = clipboardReader ?? _defaultReadHostClipboard,
       _clipboardWriter = clipboardWriter ?? _defaultWriteHostClipboard,
       _injectedRepository = injectedRepository,
       _ownsTraceRecorder = traceRecorder == null,
       _onRequestExit = onRequestExit ?? _defaultRequestExit,
       _onRelaunchApp = onRelaunchApp ?? _defaultRelaunchApp,
       _initialGpuDriverPreference = initialPreferences.gpuDriverPreference,
       _initialLinuxWindowDecorationMode =
           initialPreferences.linuxWindowDecorationMode,
       _activeWindowsWindowDecorationMode =
           initialPreferences.windowsWindowDecorationMode,
       _ownsDiagnosticLog = diagnosticLog == null,
       diagnosticLog =
           diagnosticLog ?? FtermDiagnosticLog(clock: clock ?? const Clock()),
       _ownsShaderController = shaderController == null,
       _shaderController =
           shaderController ??
           TerminalShaderController(
             initialBackendOverride: initialPreferences.shaderBackendOverride,
           ),
       _ownsShaderProfileStore = shaderProfileStore == null,
       _shaderProfileStore =
           shaderProfileStore ?? createPlatformShaderProfileStore(),
       _platformBrightness = initialBrightness,
       _workspaceSettings = initialSettings,
       _preferences = initialPreferences,
       _sessionScrollbackOverride = launchConfig.scrollbackLines?.clamp(
         FtermPreferences.minScrollbackLines,
         FtermPreferences.maxScrollbackLines,
       ),
       _windowBridge =
           automationWindowBridge ?? const UnsupportedAutomationWindowBridge(),
       _lastRestoredWindowGeometry = initialPreferences.lastWindowGeometry
           ?.copyWith(maximized: false),
       _colorResolver = _buildColorResolver(
         initialSettings.themeSettings,
         initialBrightness,
         preferences: initialPreferences,
         catalog: themeCatalog,
       ) {
    _lifecycle = WorkspaceLifecycleMachine(onDispose: _disposeStateMachines);
    _overlayMachine = WorkspaceOverlayMachine(
      onDisarmLeader: () => _leaderArmed = false,
      onEnsureAboutInitialized: () =>
          unawaited(aboutViewModel.ensureInitialized()),
      onEnsureLicensesLoaded: () =>
          unawaited(aboutViewModel.ensureLicensesLoaded()),
      onCaptureWhatsNewSnapshot: _ensureWhatsNewPreviewSnapshot,
      onClearWhatsNewSnapshot: _clearWhatsNewPreviewSnapshot,
      onCaptureCommandPaletteSnapshot: captureCommandPalettePreviewSnapshot,
      onCommitCommandPalettePreview: _onCommitCommandPalettePreview,
      onRollbackCommandPalettePreview: _rollbackCommandPalettePreview,
      onCancelUploadCoordinator: (connectionId) {
        if (connectionId != null) {
          relayManager.cancelUpload(connectionId);
        } else {
          relayManager.cancelAllUploads();
        }
      },
    );
    _shaderGuard = ShaderGuardMachine(
      clock: _clock,
      maxAutoRecoveries: maxShaderAutoRecoveries,
      autoRecoveryWindow: shaderAutoRecoveryWindow,
      onEmergencyStopped: _onShadersEmergencyStopped,
      onResumed: _onShadersResumed,
      onAutoRecoveryExhausted: _notifyChromeChanged,
    );
    relayManager = RelayConnectionManager(
      persistence: SettingsStorageRelayPersistence(_storage),
      repositoryFactory: _buildRepositoryFactory(
        customFactory: relayRepositoryFactory,
        injectedRepository: injectedRepository,
        onConsumeInjected: () => _consumedInjectedRepository = true,
      ),
      isDesktopHost: localHostDriver.isSupported,
      iapProviderBuilder: _iapProviderBuilder,
      clock: _clock,
      initialLaunchConfig: launchConfig,
      maxScrollbackCachedRows: effectiveScrollbackLines,
      onChanged: _onRelayManagerChanged,
      onAuthFailed: _onRelayAuthFailed,
      onDirectoryUpdated: _onRelayDirectoryUpdated,
      onUploadProgressChanged: (_, _) => _notifyChromeChanged(),
      onUploadError: _onRelayUploadError,
      onError: _onRelayManagerError,
      onProtocolError: _onRelayProtocolError,
      onDisconnected: _onRelayDisconnected,
      onConnectError: (id, error) => recordRelayConnectError(error),
    );
    _seedLegacyRelayCompatibilityState();
    _syncKittyGpuCacheLimits();
    _syncScrollbackLimits();
    this.traceRecorder =
        traceRecorder ??
        FtermTraceRecorder(
          readDiagnostics: readShaderBackendDiagnostics,
          readMetadata: _buildTraceSessionMetadata,
        );
    _initShaderSubsystem();
    audioController
      ..setMuted(_preferences.audioMuted)
      ..setVolume(_preferences.audioVolume);
    updateViewModel = UpdateViewModel(
      service: updateService ?? createPlatformUpdateService(),
      readPreferences: () => _preferences,
      writePreferences: updatePreferences,
      beforeExitTeardown: prepareForUpdateSwap,
      relaunchArgs: launchConfig.relaunchArgs,
      onCoarseStateChanged: _onUpdateCoarseStateChanged,
      clock: _clock,
      timerFactory: updateTimerFactory,
    );
    aboutViewModel = AboutViewModel(
      repository: AboutRepository(
        service: aboutService ?? createDefaultAboutService(),
      ),
    );
    fontCatalog = FontCatalogController(
      systemFontService: systemFontService ?? createDefaultSystemFontService(),
      googleFontService: googleFontService ?? createDefaultGoogleFontService(),
    )..syncFromPreferences(_preferences);
    themeCatalog.addListener(_onThemeCatalogChanged);
    _syncCachedThemeSnapshots(persist: false);
    _scheduleThemeCatalogLoadIfNeeded();
    _automationPointerDispatcher = automationPointerDispatcher;
    _automationRouter = AutomationRouter(
      workspace: this,
      windowBridge: _windowBridge,
      readPointerDispatcher: () => _automationPointerDispatcher,
      awaitFrameSettle: automationFrameSettle,
      resizeSettleDelay: _resizeDebounce == Duration.zero
          ? Duration.zero
          : _resizeDebounce + const Duration(milliseconds: 16),
    );
    _automationDriver = AutomationDriverController(
      onRequest: _automationRouter.handleRequest,
      storage: _storage,
      backend: automationServerBackend,
    )..addListener(_onAutomationDriverChanged);
  }

  static RelayRepositoryFactory _buildRepositoryFactory({
    required RelayRepositoryFactory? customFactory,
    required CastClientRepository? injectedRepository,
    required VoidCallback onConsumeInjected,
  }) {
    if (customFactory != null) return customFactory;
    var consumedInjected = false;
    return ({
      required CastEndpoint endpoint,
      required IapTokenProvider? iapTokenProvider,
      required String? tlsCaPath,
      required void Function(Object error) onConnectError,
    }) {
      if (injectedRepository != null && !consumedInjected) {
        consumedInjected = true;
        onConsumeInjected();
        return injectedRepository;
      }
      return CastClientRepository(
        transport: WsClientTransport(
          serverUri: endpoint.serverUri,
          token: endpoint.token,
          iapTokenProvider: iapTokenProvider,
          tlsCaPath: tlsCaPath,
        ),
        onConnectError: onConnectError,
      );
    };
  }

  void _seedLegacyRelayCompatibilityState() {
    final legacyV1 = loadStoredRelayCredentials(_storage);
    if (localHostDriver.isSupported) {
      final hasLaunchRelayOverride =
          !launchConfig.promptForConnection ||
          launchConfig.hasExplicitServerUrl ||
          launchConfig.serverUri != CastLaunchConfig.defaultServerUri ||
          launchConfig.token.isNotEmpty ||
          launchConfig.casterToken.isNotEmpty ||
          launchConfig.iapServiceAccount.trim().isNotEmpty ||
          launchConfig.iapKeyFilePath.trim().isNotEmpty ||
          launchConfig.tlsCaPath.trim().isNotEmpty ||
          launchConfig.iapTokenProvider != null ||
          launchConfig.iapTokenProviderFactory != null;
      if (_injectedRepository != null &&
          relayManager.connections.isEmpty &&
          hasLaunchRelayOverride) {
        final fallbackGcloud = launchConfig.gcloudPath.trim().isNotEmpty
            ? launchConfig.gcloudPath.trim()
            : legacyV1.gcloudPath.trim();
        final fallbackProfile = RelayConnectionProfile(
          id: const RelayConnectionId('default'),
          name: '',
          serverUrl: '${launchConfig.serverUri}',
          clientToken: launchConfig.token,
          casterToken: launchConfig.casterToken,
          iap: RelayIapConfig(
            serviceAccount: launchConfig.iapServiceAccount.trim(),
            keyFilePath: launchConfig.iapKeyFilePath.trim(),
            gcloudPath: fallbackGcloud,
            gcloudEnvironment: legacyV1.gcloudEnvironment,
          ),
          tlsCaPath: launchConfig.tlsCaPath.trim(),
          autoConnect: !launchConfig.promptForConnection,
        ).normalized();
        relayManager.registerRuntimeConnection(
          fallbackProfile,
          source: .cliEphemeral,
        );
      }
      return;
    }

    // Web single-origin hydration: URL-matched token from v2 (or migrated v1).
    final targetUrl = '${launchConfig.serverUri}';
    final storedWeb = loadStoredRelayConnections(_storage);
    final storedMatch =
        storedWeb.connections.isNotEmpty &&
            storedWeb.connections.first.serverUrl == targetUrl
        ? storedWeb.connections.first
        : null;
    final hydratedToken = launchConfig.token.isNotEmpty
        ? launchConfig.token
        : (storedMatch?.clientToken ?? '');
    if (_injectedRepository != null || hydratedToken.isNotEmpty) {
      final webProfile = RelayConnectionProfile(
        id: RelayConnectionManager.webPrimaryConnectionId,
        name: '',
        serverUrl: targetUrl,
        clientToken: hydratedToken,
        autoConnect: !launchConfig.promptForConnection,
      ).normalized();
      final id = relayManager.registerRuntimeConnection(
        webProfile,
        source: .cliEphemeral,
      );
      if (hydratedToken.isNotEmpty) {
        relayManager.setWebPersistOnAuth(id, persist: true);
      }
    }
  }

  bool get _disposed => _lifecycle.isDisposed;

  /// Whether this workspace controller has been disposed.
  bool get isDisposed => _disposed;

  static TerminalColorResolver _buildColorResolver(
    TerminalThemeSettings settings,
    tui.TerminalBrightness brightness, {
    required FtermPreferences preferences,
    required ThemeCatalogController catalog,
  }) => TerminalColorResolver(
    theme: settings.resolveActiveTheme(
      brightness,
      themeLookup: (id) =>
          _resolveThemeById(id, preferences: preferences, catalog: catalog),
    ),
    settings: settings,
  );

  static tui.TerminalColorTheme? _resolveThemeById(
    String rawId, {
    required FtermPreferences preferences,
    required ThemeCatalogController catalog,
  }) {
    final canonicalId = canonicalizeThemeId(rawId);
    if (catalog.byId(canonicalId) case final entry?) {
      return entry.theme;
    }
    if (catalog.isSourceLoadedFor(canonicalId)) return null;
    if (preferences.cachedDarkTheme case final cached?
        when cached.id == canonicalId) {
      return cached;
    }
    if (preferences.cachedLightTheme case final cached?
        when cached.id == canonicalId) {
      return cached;
    }
    if (!legacyThemeIdAliases.containsKey(rawId)) return null;
    final legacy = tui.TerminalColorTheme.byId(rawId);
    if (legacy == null) return null;
    return legacy.copyWith(id: canonicalId);
  }

  /// Primary relay client repository (legacy compatibility getter delegating to
  /// [relayManager] or the test-injected repository).
  CastClientRepository get repository {
    final primaryId = relayManager.primaryConnectionId;
    if (primaryId != null) {
      final repo = relayManager.repositoryFor(primaryId);
      if (repo != null) return repo;
    }
    if (_injectedRepository case final injected?) return injected;
    throw StateError('No relay connection repository is initialized.');
  }

  RelayConnectionSnapshot? get _primaryConnectionSnapshot {
    final id = relayManager.primaryConnectionId;
    return id == null ? null : relayManager.connectionById(id);
  }

  /// Active file upload progress for the staged upload connection (or any
  /// active upload across connections), or `null` when idle.
  FileUploadProgress? get activeUploadProgress {
    final stagedId = _overlayMachine.stagedUploadSessionRef?.connectionId;
    if (stagedId != null) {
      final progress = relayManager.uploadProgressFor(stagedId);
      if (progress != null) return progress;
    }
    for (final conn in relayManager.connections) {
      if (conn.uploadProgress case final progress?) return progress;
    }
    return null;
  }

  /// Pending candidate relays awaiting user selection after `togglePaneShare`
  /// resolved [ShareTargetAmbiguous], or `null` when no picker is active.
  List<RelayConnectionId>? get pendingShareTargetCandidates =>
      _pendingShareTargetCandidates;

  /// Confirms sharing the pending local pane to [connectionId].
  Future<bool> confirmShareTarget(RelayConnectionId connectionId) async {
    final paneId = _pendingShareTargetPaneId;
    _pendingShareTargetCandidates = null;
    _pendingShareTargetPaneId = null;
    _notifyChromeChanged();
    return togglePaneShare(paneId: paneId, connectionId: connectionId);
  }

  /// Dismisses any pending ambiguous share-target prompt.
  void cancelShareTargetPicker() {
    if (_pendingShareTargetCandidates == null) return;
    _pendingShareTargetCandidates = null;
    _pendingShareTargetPaneId = null;
    _notifyChromeChanged();
  }

  /// Adds a new saved connection [profile] and optionally connects immediately.
  Future<RelayConnectionId> addConnectionProfile(
    RelayConnectionProfile profile, {
    bool setDefaultShare = false,
    bool connectNow = true,
  }) async {
    if (_disposed) {
      throw StateError('FtermWorkspaceController has been disposed.');
    }
    _statusBanner = null;
    _lastConnectError = null;
    return relayManager.addProfile(
      profile,
      setDefaultShare: setDefaultShare,
      connectNow: connectNow,
    );
  }

  /// Saves edits to an existing connection [profile], closing stale remote
  /// panes and stopping matching local shares before reconnecting if
  /// `serverUrl` changed.
  Future<ProfileUpdateEffect> saveConnectionProfile(
    RelayConnectionProfile profile, {
    bool? setDefaultShare,
    bool reconnect = true,
  }) async {
    if (_disposed) {
      throw StateError('FtermWorkspaceController has been disposed.');
    }
    _statusBanner = null;
    _lastConnectError = null;
    final effect = await relayManager.saveProfile(
      profile,
      setDefaultShare: setDefaultShare,
    );
    if (_disposed) return effect;
    if (effect == .serverUrlChanged) {
      if (!localHostDriver.isSupported) {
        _pendingWebResumeSnapshot = WebWorkspaceResumeSnapshot.empty;
        _webResumeReconciled = true;
      }
      _cancelPendingSpawnsForConnection(profile.id);
      await _closeOpenRemotePanes(connectionId: profile.id);
      await _stopLocalPaneSharesForConnection(profile.id, <Object>[]);
      if (!_disposed && reconnect) {
        await relayManager.connect(profile.id);
      }
    } else if ((effect == .requiresReconnect ||
            profile.iap.keyFilePath.trim().isNotEmpty) &&
        reconnect) {
      await relayManager.connect(profile.id);
    }
    return effect;
  }

  /// Disconnects, stops matching local shares, closes open remote panes, and
  /// deletes saved (or runtime) connection [id].
  Future<void> deleteConnectionProfile(RelayConnectionId id) async {
    if (_disposed) return;
    _cancelPendingSpawnsForConnection(id);
    await relayManager.disconnect(id);
    if (_disposed) return;
    await _stopLocalPaneSharesForConnection(id, <Object>[]);
    await _closeOpenRemotePanes(connectionId: id);
    if (_disposed) return;
    await relayManager.removeProfile(id);
    _notifyChromeChanged();
  }

  /// Connects or reconnects managed connection [id].
  Future<void> connectConnection(RelayConnectionId id) async {
    if (_disposed) return;
    _statusBanner = null;
    _lastConnectError = null;
    await relayManager.connect(id);
  }

  /// Disconnects managed connection [id] and stops outbound local shares
  /// targeting it while keeping open remote panes visible.
  Future<void> disconnectConnection(RelayConnectionId id) async {
    if (_disposed) return;
    _cancelPendingSpawnsForConnection(id);
    final errors = <Object>[];
    await [
      _runTeardownStep(() => relayManager.disconnect(id), errors),
      _stopLocalPaneSharesForConnection(id, errors),
    ].wait;
    if (!_disposed && errors.isNotEmpty) {
      _setStatusBanner('Failed to disconnect relay: ${errors.first}');
    }
    _notifyChromeChanged();
  }

  int _activeDisconnectAllCalls = 0;
  ClientConnectionState _lastAggregateRelayState = .unconnected;

  /// True while [disconnectAllRelays] is stopping active relays or shares.
  bool get isDisconnectingRelays => _activeDisconnectAllCalls > 0;

  /// Disconnects every relay connection and stops all active local pane shares.
  Future<void> disconnectAllRelays() async {
    if (_disposed) return;
    _activeDisconnectAllCalls += 1;
    _notifyChromeChanged();
    try {
      _globalDisconnectEpoch += 1;
      _overlayMachine.cancelFileUpload();
      _cancelAllPendingRemoteSpawns();
      final errors = <Object>[];
      final [disconnectErrors, _] = await [
        relayManager.disconnectAll(),
        _stopAllLocalPaneShares(errors),
      ].wait;
      errors.addAll(disconnectErrors as List<Object>);
      if (!_disposed) {
        if (errors.isNotEmpty) {
          _setStatusBanner('Failed to disconnect all relays: ${errors.first}');
        } else {
          _lastConnectError = null;
          _statusBanner = null;
        }
      }
    } finally {
      _activeDisconnectAllCalls -= 1;
      if (!_disposed) _notifyChromeChanged();
    }
  }

  /// Promotes a `cliEphemeral` or `managedLocal` connection into a saved
  /// profile without dropping its transport.
  Future<RelayConnectionId> promoteRuntimeConnectionToSaved(
    RelayConnectionId id,
  ) => relayManager.promoteRuntimeConnectionToSaved(id);

  /// Sub-listenable notified on tab/focus/overlay/theme/settings changes.
  ChangeNotifier get chromeNotifier => _chromeNotifier;

  /// Loopback HTTP automation driver lifecycle and configuration controller.
  AutomationDriverController get automationDriver => _automationDriver;

  /// Attaches or detaches the [AutomationPointerDispatcher] backed by mounted
  /// `TerminalSurfaceState` instances in `FtermShellScaffold`.
  void attachAutomationPointerDispatcher(
    AutomationPointerDispatcher? dispatcher,
  ) {
    _automationPointerDispatcher = dispatcher;
  }

  void _onAutomationDriverChanged() => _notifyChromeChanged();

  /// Writes raw [bytes] directly to the backing PTY of [paneId] in 4096-byte
  /// chunks, jumping back to the live bottom row when scrolled up.
  AutomationPtyWriteResult sendRawPtyBytes(String paneId, Uint8List bytes) {
    if (_disposed) return AutomationPtyWriteResult.notFound;
    if (_editorPanes.containsKey(paneId)) {
      return AutomationPtyWriteResult.editorPane;
    }
    final pane = _panes[paneId];
    if (pane == null) return AutomationPtyWriteResult.notFound;
    if (pane.hasExited) return AutomationPtyWriteResult.exited;
    if (pane.scrollOffsetLines > 0) {
      pane.jumpToBottom();
    }
    const maxChunkBytes = 4096;
    if (bytes.isEmpty) return AutomationPtyWriteResult.ok;
    if (bytes.length <= maxChunkBytes) {
      pane.port.sendInput(bytes);
      return AutomationPtyWriteResult.ok;
    }
    for (var offset = 0; offset < bytes.length; offset += maxChunkBytes) {
      final end = math.min(bytes.length, offset + maxChunkBytes);
      pane.port.sendInput(Uint8List.sublistView(bytes, offset, end));
    }
    return AutomationPtyWriteResult.ok;
  }

  /// Ordered workspace tabs.
  List<FtermTabState> get tabs => List<FtermTabState>.unmodifiable(_tabs);

  /// Active tab index (`0` when empty).
  int get activeTabIndex =>
      _tabs.isEmpty ? 0 : _activeTabIndex.clamp(0, _tabs.length - 1);

  /// Active workspace tab, or `null` when no tabs are open.
  FtermTabState? get activeTab => _tabs.isEmpty ? null : _tabs[activeTabIndex];

  /// Active split tree in [activeTab], or `null` when empty.
  SplitTreeModel? get activeSplitTree => activeTab?.splitTree;

  /// Focused pane identifier in [activeTab], whether terminal or shader editor.
  String? get focusedPaneId => activeTab?.splitTree.focusedPaneId;

  /// Focused pane controller in [activeTab], or `null` when empty or focused on
  /// a non-PTY pane such as a shader editor.
  FtermPaneController? get focusedPane {
    final id = focusedPaneId;
    if (id == null) return null;
    return _panes[id];
  }

  /// Focused shader editor pane in [activeTab], or `null` when not focused on
  /// a shader editor.
  ShaderEditorPane? get focusedEditorPane {
    final id = focusedPaneId;
    if (id == null) return null;
    return _editorPanes[id];
  }

  /// Looks up a mounted pane controller by [paneId].
  FtermPaneController? paneById(String paneId) => _panes[paneId];

  /// Looks up an open shader editor pane by [paneId].
  ShaderEditorPane? shaderEditorPaneById(String paneId) => _editorPanes[paneId];

  /// Read-only view of all mounted pane controllers keyed by pane ID.
  Map<String, FtermPaneController> get panes => _panesView;

  /// Read-only view of all open shader editor panes keyed by pane ID.
  Map<String, ShaderEditorPane> get editorPanes => _editorPanesView;

  /// Whether any shader editor pane inside [tab] holds unsaved changes.
  bool tabHasDirtyShaderEditor(FtermTabState tab) {
    for (final paneId in tab.splitTree.paneIds) {
      final editor = _editorPanes[paneId];
      if (editor != null && editor.isDirty) return true;
    }
    return false;
  }

  /// Whether this host supports local interactive desktop shells.
  bool get isDesktopHost => localHostDriver.isSupported;

  /// Whether a `Ctrl+\` modal chord is currently armed.
  bool get isLeaderArmed => _leaderArmed;

  /// Active modal overlay (`FtermOverlay.none` when workspace is clear).
  FtermOverlay get activeOverlay => _overlayMachine.activeOverlay;

  /// Running semantic version used for the What's New pill and modal header.
  String get currentWhatsNewVersion =>
      updateViewModel.currentVersion.toString();

  /// Whether the non-blocking tab-bar `NEW` pill should appear for the current
  /// application version.
  bool get shouldShowWhatsNewPill =>
      _preferences.lastSeenWhatsNewVersion != currentWhatsNewVersion;

  /// Whether live shader chains, background opacity, or Perf HUD visibility
  /// differ from the snapshot captured when opening the What's New modal.
  bool get hasWhatsNewPreviewChanges {
    final snapshot = _whatsNewPreviewSnapshot;
    if (snapshot == null) return false;
    return !listEquals(backgroundShaderChain, snapshot.backgroundChain) ||
        !listEquals(foregroundShaderChain, snapshot.foregroundChain) ||
        (backgroundOpacity - snapshot.backgroundOpacity).abs() > 1e-6 ||
        showPerfHud != snapshot.showPerfHud;
  }

  _WhatsNewPreviewSnapshot _captureWhatsNewPreviewSnapshot() => (
    backgroundChain: List<String>.unmodifiable(backgroundShaderChain),
    foregroundChain: List<String>.unmodifiable(foregroundShaderChain),
    backgroundOpacity: backgroundOpacity,
    showPerfHud: showPerfHud,
  );

  void _ensureWhatsNewPreviewSnapshot() {
    _whatsNewPreviewSnapshot ??= _captureWhatsNewPreviewSnapshot();
  }

  void _clearWhatsNewPreviewSnapshot() {
    _whatsNewPreviewSnapshot = null;
  }

  /// Opens [FtermOverlay.whatsNew], capturing a pre-preview snapshot for
  /// one-click revert and persisting [currentWhatsNewVersion] so the tab-bar
  /// `NEW` pill clears once viewed.
  void openWhatsNew() {
    if (_disposed) return;
    final version = currentWhatsNewVersion;
    if (_preferences.lastSeenWhatsNewVersion != version) {
      updatePreferences(
        _preferences.copyWith(lastSeenWhatsNewVersion: version),
      );
    }
    _setOverlay(FtermOverlay.whatsNew);
  }

  /// Applies a live shader chain preview from the What's New modal, capturing
  /// the pre-preview state if needed and auto-revealing background opacity when
  /// [backgroundChain] is non-empty.
  Future<void> applyWhatsNewShaderPreview({
    required List<String> backgroundChain,
    required List<String> foregroundChain,
  }) async {
    if (_disposed) return;
    _whatsNewPreviewSnapshot ??= _captureWhatsNewPreviewSnapshot();
    final nextBg = _normalizeShaderEntries(backgroundChain);
    final nextFg = _normalizeShaderEntries(foregroundChain);
    _preferences = _preferences.copyWith(
      backgroundShaderPaths: nextBg,
      foregroundShaderPaths: nextFg,
    );
    _workspaceSettings = _workspaceSettings.copyWith(
      themeSettings: _workspaceSettings.themeSettings.copyWith(
        backgroundShaderChain: nextBg,
        foregroundShaderChain: nextFg,
      ),
    );
    if (nextBg.isNotEmpty) {
      _maybeAutoLowerBackgroundOpacity();
    }
    _rebuildActiveShaderConfig();
    _syncAllCliShaderPolicies(syncShaders: false);
    _settingsSaver.save(_workspaceSettings);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
    await _syncActiveShaders();
  }

  /// Restores the shader chains, background opacity, and Perf HUD visibility
  /// captured before the What's New preview session began.
  Future<void> revertWhatsNewPreview() async {
    final snapshot = _whatsNewPreviewSnapshot;
    if (_disposed || snapshot == null) return;
    final nextBg = _normalizeShaderEntries(snapshot.backgroundChain);
    final nextFg = _normalizeShaderEntries(snapshot.foregroundChain);
    final safeOpacity = snapshot.backgroundOpacity.isFinite
        ? snapshot.backgroundOpacity.clamp(0.0, 1.0)
        : 1.0;
    _preferences = _preferences.copyWith(
      backgroundShaderPaths: nextBg,
      foregroundShaderPaths: nextFg,
      showPerfHud: snapshot.showPerfHud,
    );
    _workspaceSettings = _workspaceSettings.copyWith(
      themeSettings: _workspaceSettings.themeSettings.copyWith(
        backgroundShaderChain: nextBg,
        foregroundShaderChain: nextFg,
        backgroundOpacity: safeOpacity,
      ),
    );
    _rebuildActiveShaderConfig();
    _syncAllCliShaderPolicies(syncShaders: false);
    _settingsSaver.save(_workspaceSettings);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
    await _syncActiveShaders();
  }

  /// Optional transient status message shown in corner pill / modal header.
  String? get statusBanner => _statusBanner;

  /// Optional transient feedback from user-folder open actions (clipboard
  /// fallback or failure), surfaced in Settings, What's New, and the shell
  /// toast without leaking unrelated relay status banners.
  String? get folderStatusNotice => _folderStatusNotice;

  /// Whether [folderStatusNotice] represents an error condition.
  bool get folderStatusNoticeIsError => _folderStatusNoticeIsError;

  /// Clears any active [folderStatusNotice].
  void dismissFolderStatusNotice() {
    _folderNoticeTimer?.cancel();
    _folderNoticeTimer = null;
    final previous = _folderStatusNotice;
    if (previous == null && !_folderStatusNoticeIsError) return;
    _folderStatusNotice = null;
    _folderStatusNoticeIsError = false;
    if (_statusBanner == previous) {
      _statusBanner = null;
    }
    _notifyChromeChanged();
  }

  /// Latest local-only transport or IAP dial failure message, cleared on
  /// authentication, fatal auth error, or explicit reconnect (never written to
  /// diagnostic logs).
  String? get lastConnectError => _lastConnectError;

  /// First non-empty line of [lastConnectError] for compact status tooltips.
  String? get lastConnectErrorSummary {
    final error = _lastConnectError;
    if (error == null) return null;
    for (final line in error.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return error;
  }

  /// Records a transport or IAP connect [error] into the zero-PII diagnostic
  /// log and exposes a concise local error message for the Connect UI.
  ///
  /// Repeated calls with an identical formatted message are idempotent so
  /// reconnect backoff loops do not flood [diagnosticLog].
  void recordRelayConnectError(Object error) {
    if (_disposed) return;
    final formatted = _formatConnectError(error);
    if (_lastConnectError == formatted) return;
    diagnosticLog.record(DiagnosticEventKind.relayConnectFailed);
    _lastConnectError = formatted;
    _notifyChromeChanged();
  }

  static String _formatConnectError(Object error) {
    final raw = '$error'.trim();
    if (raw.isEmpty) return 'Relay connection failed.';
    const maxLength = 400;
    final graphemes = raw.characters;
    if (graphemes.length <= maxLength) return raw;
    return '${graphemes.take(maxLength)}...';
  }

  /// Queued files staged for the [FtermOverlay.fileUpload] dialog.
  List<DroppedFileSource> get pendingUploadFiles =>
      _overlayMachine.pendingUploadFiles;

  /// Current workspace visual and interaction settings.
  CastWorkspaceSettings get workspaceSettings => _workspaceSettings;

  /// Current `fterm` audio & chrome preferences.
  FtermPreferences get preferences => _preferences;

  /// Effective base terminal font size resolved from [preferences] and
  /// [defaultFontSize] (before display `TextScaler` scaling).
  double get effectiveFontSize =>
      _preferences.effectiveFontSize(defaultFontSize);

  /// Effective terminal font family resolved from [preferences] (defaults to
  /// [castPrimaryFontFamily]).
  String get effectiveFontFamily => _preferences.effectiveFontFamily;

  /// Active terminal font origin (`bundled`, `system`, or `google`).
  FtermFontSource get activeFontSource => _preferences.fontSource;

  /// Active resolved terminal font including any per-variant Google Font map.
  ResolvedTerminalFont get resolvedTerminalFont =>
      fontCatalog.resolvedTerminalFont;

  bool _legacyRelayDisabled = false;
  String? _legacyAmbientTlsCaPath;

  RelayConnectionProfile? get _primaryLegacyProfile =>
      _primaryConnectionSnapshot?.profile;

  /// Persisted or active relay credentials projected from the primary profile.
  RelayCredentials get relayCredentials {
    final profile = _primaryLegacyProfile;
    if (profile == null) return RelayCredentials.empty;
    return RelayCredentials(
      serverUrl: profile.serverUrl,
      clientToken: profile.clientToken,
      casterToken: profile.casterToken,
      iapServiceAccount: profile.iap.serviceAccount,
      iapKeyFilePath: profile.iap.keyFilePath,
      gcloudPath: profile.iap.gcloudPath,
      gcloudEnvironment: profile.iap.gcloudEnvironment,
      tlsCaPath: profile.tlsCaPath,
      disabled: isRelayDisabled,
    );
  }

  /// Active relay `/v1/client` URI.
  Uri get activeRelayUri =>
      _primaryConnectionSnapshot?.profile.parsedServerUri ??
      launchConfig.serverUri;

  /// Active viewer token for the legacy Connect modal.
  String get activeClientToken =>
      _primaryLegacyProfile?.clientToken ?? launchConfig.token;

  /// Active caster token for the legacy Connect modal.
  String get activeCasterToken =>
      _primaryLegacyProfile?.casterToken ?? launchConfig.casterToken;

  /// Active custom TLS CA path for the legacy Connect modal.
  String get activeTlsCaPath =>
      _legacyAmbientTlsCaPath ??
      _primaryLegacyProfile?.tlsCaPath ??
      launchConfig.tlsCaPath.trim();

  /// Active Cloud Run IAP service account for the legacy Connect modal.
  String get activeIapServiceAccount =>
      _primaryLegacyProfile?.iap.serviceAccount ??
      launchConfig.iapServiceAccount.trim();

  /// Active Cloud Run IAP key file path for the legacy Connect modal.
  String get activeIapKeyFilePath =>
      _primaryLegacyProfile?.iap.keyFilePath ??
      launchConfig.iapKeyFilePath.trim();

  /// Active custom `gcloud` path override for the legacy Connect modal.
  String get activeGcloudPath =>
      _primaryLegacyProfile?.iap.gcloudPath ?? launchConfig.gcloudPath.trim();

  /// Active extra `gcloud` environment map for the legacy Connect modal.
  Map<String, String> get activeGcloudEnvironment =>
      _primaryLegacyProfile?.iap.gcloudEnvironment ?? const <String, String>{};

  /// Whether any relay configuration is currently present.
  bool get hasSavedRelayConfiguration =>
      relayManager.hasSavedProfiles || relayManager.connections.isNotEmpty;

  /// Saved server URL for the legacy Connect modal.
  String get savedRelayServerUrl => _primaryLegacyProfile?.serverUrl ?? '';

  /// Whether any local desktop shell pane currently has a live, connecting, or
  /// errored outbound relay share.
  bool get hasActiveLocalShares {
    for (final pane in _panes.values) {
      final host = pane.localHost;
      if (host != null && host.shareSnapshot.state != .unshared) {
        return true;
      }
    }
    return false;
  }

  /// Legacy single-relay enabled/disabled/unconfigured state.
  FtermRelayState get relayState {
    if (relayManager.hasActiveConnections || hasActiveLocalShares) {
      return .active;
    }
    final profile = _primaryLegacyProfile;
    if (_legacyRelayDisabled ||
        (profile != null &&
            !profile.autoConnect &&
            (relayManager.hasSavedProfiles || !localHostDriver.isSupported))) {
      return .disabled;
    }
    return relayManager.hasSavedProfiles ? .active : .unconfigured;
  }

  /// Whether the primary relay is currently disabled.
  bool get isRelayDisabled => relayState == .disabled;

  /// Whether [disableRelay] is currently stopping relays or shares.
  bool get isDisablingRelay => _activeDisconnectAllCalls > 0;

  /// Whether the legacy Disable Relay button is actionable.
  bool get canDisableRelay =>
      !isDisablingRelay &&
      (relayManager.hasActiveConnections || hasActiveLocalShares);

  /// Whether the legacy Enable Relay button is actionable.
  bool get canEnableRelay =>
      !isDisablingRelay &&
      isRelayDisabled &&
      relayManager.primaryConnectionId != null;

  /// Primary spawnable remote session ID for legacy callers.
  SessionId? get primarySpawnableRemoteSessionId =>
      primarySpawnableRemoteSessionRef?.sessionId;

  /// Probes `PATH` and standard SDK locations for an installed `gcloud`
  /// executable on desktop, returning `null` when unavailable or on Web.
  String? probeGcloudExecutable() =>
      localHostDriver.isSupported ? _gcloudPathProber() : null;

  /// Resolved color theme matching current appearance & system polarity.
  tui.TerminalColorTheme get activeTerminalTheme => _colorResolver.theme;

  /// Canonicalized theme ID configured for the currently active brightness slot
  /// (unaffected by transient live previews).
  String get persistedActiveThemeId {
    final settings = _workspaceSettings.themeSettings;
    final rawId = switch (settings.appearanceMode) {
      .dark => settings.darkThemeId,
      .light => settings.lightThemeId,
      .system =>
        _platformBrightness == .dark
            ? settings.darkThemeId
            : settings.lightThemeId,
    };
    return canonicalizeThemeId(rawId);
  }

  /// Current operating system / host brightness polarity (`dark` or `light`).
  tui.TerminalBrightness get platformBrightness => _platformBrightness;

  /// Whether persisted theme [id] cannot be resolved once its backing source
  /// in [themeCatalog] has loaded cleanly.
  ///
  /// Returns `false` while that source is unloaded or degraded so valid themes
  /// are never flagged as missing prematurely.
  bool isPersistedThemeMissing(String id) {
    final canonicalId = canonicalizeThemeId(id);
    if (!themeCatalog.isSourceLoadedFor(canonicalId)) return false;
    return themeCatalog.byId(canonicalId) == null;
  }

  /// Resolves the effective [tui.TerminalColorTheme] (with custom overrides
  /// applied) for brightness [slot], consulting [themeCatalog], unloaded
  /// startup snapshots, legacy aliases, and the slot polarity fallback.
  tui.TerminalColorTheme resolveThemeForSlot(tui.TerminalBrightness slot) {
    final settings = _workspaceSettings.themeSettings;
    final isDark = slot == .dark;
    final rawId = isDark ? settings.darkThemeId : settings.lightThemeId;
    final fallback = isDark
        ? tui.TerminalColorTheme.termuiDark
        : tui.TerminalColorTheme.termuiLight;
    final base =
        _resolveThemeById(
          rawId,
          preferences: _preferences,
          catalog: themeCatalog,
        ) ??
        fallback;
    final overrides = settings.customOverrides;
    return base.withOverrides(overrides);
  }

  /// Active `copyOnSelect` preference.
  bool get copyOnSelect => _workspaceSettings.copyOnSelect;

  /// Active F12 shortcut gate (`false` = passthrough to terminal).
  bool get f12ShortcutsEnabled => _workspaceSettings.f12ShortcutsEnabled;

  /// Active dock position (`top`, `left`, or `hidden`).
  DockPosition get dockPosition => _workspaceSettings.dockPosition;

  /// Shared GPU/WebGL2 shader controller powering all panes in this workspace.
  TerminalShaderController get shaderController => _shaderController;

  /// Backing platform store for user `.glsl` files and wallpaper images.
  ShaderProfileStore get shaderProfileStore => _shaderProfileStore;

  /// Active compiled shader pass chains, animation mode, opacity, and
  /// wallpaper configuration forwarded to every pane's `TerminalSurface`.
  TerminalShaderConfig get activeShaderConfig => _activeShaderConfig;

  /// Whether GPU shaders are currently bypassed by an active Emergency Stop.
  bool get shadersEmergencyStopped => _shaderGuard.isEmergencyStopped;

  /// Whether the active shader Emergency Stop was triggered automatically by a
  /// GPU frame watchdog and remains eligible for automatic recovery on
  /// visibility or focus resume.
  ///
  /// Always `false` for manual Emergency Stops and once the sliding-window
  /// auto-recovery budget ([maxShaderAutoRecoveries] within
  /// [shaderAutoRecoveryWindow]) is exhausted.
  bool get isShaderEmergencyStopAutoRecoverable =>
      _shaderGuard.isAutoRecoverable;

  /// Optional human-readable reason for the active shader Emergency Stop
  /// (for example when triggered automatically by a GPU frame watchdog).
  String? get shaderEmergencyStopReason => _shaderGuard.reason;

  /// Immediately bypasses all GPU shaders without mutating saved shader chains
  /// or background opacity preferences.
  ///
  /// Pass [autoRecoverable] as `true` only for automatic GPU watchdog trips so
  /// returning from backgrounding or screen lock can recover shaders cleanly.
  /// Manual stops (`autoRecoverable: false`) are never auto-resumed and cannot
  /// be upgraded to auto-recoverable by a later watchdog callback.
  void triggerShaderEmergencyStop({
    String? reason,
    bool autoRecoverable = false,
  }) {
    _shaderGuard.trigger(reason: reason, autoRecoverable: autoRecoverable);
  }

  /// Exits shader Emergency Stop, clears per-pane GPU watchdog quarantines,
  /// resets auto-recovery retry history, and resynchronizes compiled shader
  /// passes with [shaderController].
  Future<void> resumeShadersFromEmergencyStop() async {
    if (!_shaderGuard.resume()) return;
    await _syncActiveShaders();
  }

  /// Attempts to automatically recover from a watchdog-triggered shader
  /// Emergency Stop when returning to visibility or window focus.
  ///
  /// Manual stops are never auto-resumed. Automatic recoveries are bounded to
  /// [maxShaderAutoRecoveries] within [shaderAutoRecoveryWindow]; exhausting
  /// the budget latches a permanent Emergency Stop until the user manually
  /// resumes.
  bool tryAutoResumeShaders() {
    if (!_shaderGuard.tryAutoResume(workspaceVisible: _workspaceVisible)) {
      return false;
    }
    unawaited(_syncActiveShaders());
    return true;
  }

  void _onShadersEmergencyStopped(String bannerMessage) {
    _statusBanner = bannerMessage;
    _rebuildActiveShaderConfig();
    _notifyChromeChanged();
  }

  void _onShadersResumed() {
    if (_statusBanner?.startsWith('Shaders stopped') ?? false) {
      _statusBanner = null;
    }
    for (final pane in _panes.values) {
      pane.gpuFrameWatchdog.clearQuarantine();
    }
    for (final editor in _editorPanes.values) {
      editor.gpuFrameWatchdog.clearQuarantine();
    }
    _rebuildActiveShaderConfig();
    _notifyChromeChanged();
  }

  /// Toggles shader Emergency Stop (`Ctrl+Shift+F6` or `Ctrl+\ 0`).
  void toggleShaderEmergencyStop() {
    if (_shaderGuard.toggle() && !_shaderGuard.isEmergencyStopped) {
      unawaited(_syncActiveShaders());
    }
  }

  /// Default opacity applied automatically when enabling a wallpaper or
  /// background shader while [backgroundOpacity] is still `1.0` (`100%`), so
  /// the background layer is immediately visible.
  static const double autoRevealBackgroundOpacity = 0.5;

  /// Active default-background cell opacity (`0.0..1.0`, persisted in
  /// [TerminalThemeSettings]).
  double get backgroundOpacity =>
      _workspaceSettings.themeSettings.backgroundOpacity;

  /// Whether the in-app FPS and frame-timing performance HUD is visible.
  bool get showPerfHud => _preferences.showPerfHud;

  /// Persisted Windows GPU adapter preference read by the native launcher.
  GpuDriverPreference get gpuDriverPreference =>
      _preferences.gpuDriverPreference;

  /// GPU adapter preference active when this process launched.
  GpuDriverPreference get initialGpuDriverPreference =>
      _initialGpuDriverPreference;

  /// Whether changing [gpuDriverPreference] requires restarting `fterm`.
  bool get gpuDriverRestartRequired =>
      _preferences.gpuDriverPreference != _initialGpuDriverPreference;

  /// Persisted Linux window decoration style read by the GTK runner at launch.
  LinuxWindowDecorationMode get linuxWindowDecorationMode =>
      _preferences.linuxWindowDecorationMode;

  /// Linux window decoration style active when this process launched.
  LinuxWindowDecorationMode get initialLinuxWindowDecorationMode =>
      _initialLinuxWindowDecorationMode;

  /// Syncs the active startup decoration mode reported by the native runner.
  void setInitialLinuxWindowDecorationMode(LinuxWindowDecorationMode mode) {
    if (_disposed || _initialLinuxWindowDecorationMode == mode) return;
    _initialLinuxWindowDecorationMode = mode;
    _notifyChromeChanged();
  }

  /// Whether changing [linuxWindowDecorationMode] requires restarting `fterm`.
  bool get linuxWindowDecorationRestartRequired =>
      _preferences.linuxWindowDecorationMode !=
      _initialLinuxWindowDecorationMode;

  /// Persisted Windows window decoration style stored in `settings.json`.
  WindowsWindowDecorationMode get windowsWindowDecorationMode =>
      _preferences.windowsWindowDecorationMode;

  /// Active Windows window decoration style (may differ from persisted
  /// [windowsWindowDecorationMode] when launched with
  /// `FTERM_WINDOWS_DECORATIONS`).
  WindowsWindowDecorationMode get activeWindowsWindowDecorationMode =>
      _activeWindowsWindowDecorationMode;

  /// Syncs the active startup decoration mode reported by the Windows runner
  /// without mutating persisted preferences on disk.
  void syncNativeWindowsWindowDecorationMode(WindowsWindowDecorationMode mode) {
    if (_disposed || _activeWindowsWindowDecorationMode == mode) return;
    _activeWindowsWindowDecorationMode = mode;
    _notifyChromeChanged();
  }

  /// Optional maximum ambient shader FPS (`null` = uncapped display vsync).
  int? get maxShaderFps => _preferences.maxShaderFps;

  /// Active GPU adapter description reported by the native host or backend
  /// (e.g. `NVIDIA GeForce RTX 5080 Laptop GPU` or `Intel(R) Graphics`).
  String? get activeGpuAdapterName =>
      _activeGpuAdapterName ?? readShaderBackendDiagnostics()?.gpuRenderer;

  /// Dedicated GPU video memory in MiB reported by the native host, if known.
  int? get activeGpuVramMb => _activeGpuVramMb;

  /// Records the active GPU adapter description and dedicated VRAM reported by
  /// the native platform runner.
  void setActiveGpuAdapterInfo({String? name, int? dedicatedVramMb}) {
    final trimmed = name?.trim();
    final nextName = (trimmed == null || trimmed.isEmpty) ? null : trimmed;
    final nextVram = (dedicatedVramMb != null && dedicatedVramMb > 0)
        ? dedicatedVramMb
        : null;
    if (_disposed ||
        (_activeGpuAdapterName == nextName && _activeGpuVramMb == nextVram)) {
      return;
    }
    _activeGpuAdapterName = nextName;
    _activeGpuVramMb = nextVram;
    _notifyChromeChanged();
  }

  /// Whether a performance trace capture is currently active.
  bool get isRecordingTrace => traceRecorder.isRecording;

  /// Most recent completed trace export result, if any.
  TraceExportResult? get lastTraceExport => traceRecorder.lastExport;

  /// Reads live GPU diagnostics when the active backend supports inspection.
  ShaderBackendDiagnostics? readShaderBackendDiagnostics() =>
      switch (_shaderController.backend) {
        final DiagnosableShaderBackend diagnosable =>
          diagnosable.readDiagnostics(),
        _ => null,
      };

  /// Active trust policy for CLI `ESC _ S` shaders on local panes.
  CliShaderPolicy get localCliShaderPolicy => _preferences.localCliShaderPolicy;

  /// Active trust policy for CLI `ESC _ S` shaders on remote `termui_cast` panes.
  CliShaderPolicy get remoteCliShaderPolicy =>
      _preferences.remoteCliShaderPolicy;

  /// Active stacking policy when CLI full-pane `a=set` shaders coexist with user shaders.
  CliFullPaneShaderMode get cliFullPaneShaderMode =>
      _preferences.cliFullPaneShaderMode;

  /// Persisted lowercase SHA-256 hashes of user-trusted custom CLI GLSL shaders.
  Set<String> get trustedCliShaderHashes => _preferences.trustedCliShaderHashes;

  /// Queued custom CLI GLSL approval prompts across mounted panes (focused pane first).
  List<PendingCliShaderApproval> get pendingCliShaderApprovals {
    final focusedId = focusedPane?.paneId;
    final focused = <PendingCliShaderApproval>[];
    final others = <PendingCliShaderApproval>[];
    for (final pane in _panes.values) {
      final list = pane.cliShaderState.pendingApprovals;
      if (list.isEmpty) continue;
      if (pane.paneId == focusedId) {
        focused.addAll(list);
      } else {
        others.addAll(list);
      }
    }
    return List<PendingCliShaderApproval>.unmodifiable([...focused, ...others]);
  }

  /// Active full-pane conflict prompt when [cliFullPaneShaderMode] is
  /// [CliFullPaneShaderMode.askOnConflict], prioritizing the focused pane.
  PendingCliFullPaneConflict? get activeCliFullPaneConflict {
    final focusedConflict = focusedPane?.cliShaderState.pendingFullPaneConflict;
    if (focusedConflict != null) return focusedConflict;
    for (final pane in _panes.values) {
      final conflict = pane.cliShaderState.pendingFullPaneConflict;
      if (conflict != null) return conflict;
    }
    return null;
  }

  /// Active blocked-remote-shader notice when a remote pane received `0x1C`
  /// shader frames while [remoteCliShaderPolicy] is [CliShaderPolicy.disabled],
  /// prioritizing the focused pane.
  PendingBlockedRemoteShadersNotice? get activeBlockedRemoteShadersNotice {
    final focusedNotice =
        focusedPane?.cliShaderState.pendingBlockedRemoteNotice;
    if (focusedNotice != null) return focusedNotice;
    for (final pane in _panes.values) {
      final notice = pane.cliShaderState.pendingBlockedRemoteNotice;
      if (notice != null) return notice;
    }
    return null;
  }

  /// Dismisses the blocked remote CLI shader notice on [paneId].
  void dismissBlockedRemoteShadersNotice(String paneId) {
    if (_disposed) return;
    _panes[paneId]?.cliShaderState.dismissBlockedRemoteNotice();
    _notifyChromeChanged();
  }

  /// Updates the local pane CLI shader trust policy and syncs all local panes.
  void setLocalCliShaderPolicy(CliShaderPolicy policy) {
    if (_disposed || _preferences.localCliShaderPolicy == policy) return;
    updatePreferences(_preferences.copyWith(localCliShaderPolicy: policy));
    _syncAllCliShaderPolicies();
  }

  /// Updates the remote `termui_cast` CLI shader trust policy and syncs all remote panes.
  ///
  /// When upgrading away from [CliShaderPolicy.disabled], requests a keyframe
  /// for each mounted remote session so active `0x1C` shader definitions,
  /// regions, and transforms replay immediately.
  void setRemoteCliShaderPolicy(CliShaderPolicy policy) {
    if (_disposed || _preferences.remoteCliShaderPolicy == policy) return;
    final wasDisabled =
        _preferences.remoteCliShaderPolicy == CliShaderPolicy.disabled;
    updatePreferences(_preferences.copyWith(remoteCliShaderPolicy: policy));
    _syncAllCliShaderPolicies();
    if (wasDisabled && policy != CliShaderPolicy.disabled) {
      _requestKeyframesForActiveRemoteSessions();
    }
  }

  void _requestKeyframesForActiveRemoteSessions() {
    final requested = <RemoteSessionRef>{};
    for (final pane in _panes.values) {
      final ref = pane.remoteSessionRef;
      if (ref == null || !requested.add(ref)) continue;
      relayManager.requestKeyframe(ref);
    }
  }

  /// Updates how CLI `a=set` full-pane shaders combine with user Settings shaders.
  void setCliFullPaneShaderMode(CliFullPaneShaderMode mode) {
    if (_disposed || _preferences.cliFullPaneShaderMode == mode) return;
    updatePreferences(_preferences.copyWith(cliFullPaneShaderMode: mode));
    _syncAllCliShaderPolicies();
  }

  /// Clears all persisted trusted custom CLI GLSL SHA-256 digests.
  void clearTrustedCliShaderHashes() {
    if (_disposed || _preferences.trustedCliShaderHashes.isEmpty) return;
    updatePreferences(
      _preferences.copyWith(trustedCliShaderHashes: const <String>{}),
    );
    _syncAllCliShaderPolicies();
  }

  /// Approves all pending custom CLI GLSL prompts strictly matching [sha256].
  ///
  /// When [remember] is `true`, persists [sha256] in [trustedCliShaderHashes].
  void approveCliShaderHash(String sha256, {required bool remember}) {
    if (_disposed) return;
    final normalized = sha256.trim().toLowerCase();
    if (remember && !_preferences.trustedCliShaderHashes.contains(normalized)) {
      final next = <String>{..._preferences.trustedCliShaderHashes, normalized};
      updatePreferences(_preferences.copyWith(trustedCliShaderHashes: next));
    }
    for (final pane in _panes.values) {
      pane.cliShaderState.approveHash(normalized, remember: remember);
    }
    _syncActiveCliFullPaneShaders();
    _notifyChromeChanged();
  }

  /// Denies any pending custom CLI GLSL prompt matching [sha256].
  void denyCliShaderHash(String sha256) {
    if (_disposed) return;
    final normalized = sha256.trim().toLowerCase();
    for (final pane in _panes.values) {
      pane.cliShaderState.denyHash(normalized);
    }
    _notifyChromeChanged();
  }

  /// Denies and clears all queued custom CLI GLSL prompts on [paneId].
  void denyAllPendingCliShaders(String paneId) {
    if (_disposed) return;
    _panes[paneId]?.cliShaderState.denyAllPending();
    _notifyChromeChanged();
  }

  /// Resolves an active [CliFullPaneShaderMode.askOnConflict] prompt on [paneId].
  void resolveCliFullPaneConflict(
    String paneId,
    CliFullPaneConflictChoice choice,
  ) {
    if (_disposed) return;
    _panes[paneId]?.cliShaderState.resolveFullPaneConflict(choice);
    _syncActiveCliFullPaneShaders();
    _notifyChromeChanged();
  }

  /// Ordered background shader presets or custom `.glsl` paths.
  List<String> get backgroundShaderChain =>
      _preferences.backgroundShaderPaths.isNotEmpty
      ? _preferences.backgroundShaderPaths
      : _workspaceSettings.themeSettings.backgroundShaderChain;

  /// Ordered foreground shader presets or custom `.glsl` paths.
  List<String> get foregroundShaderChain =>
      _preferences.foregroundShaderPaths.isNotEmpty
      ? _preferences.foregroundShaderPaths
      : _workspaceSettings.themeSettings.foregroundShaderChain;

  /// Active `iTime` animation policy for time-varying fragment shaders.
  ShaderAnimationMode get shaderAnimationMode =>
      _preferences.shaderAnimationMode;

  /// Optional runtime backend rollback override (`null` = auto).
  ShaderBackendKind? get shaderBackendOverride =>
      _preferences.shaderBackendOverride;

  /// Configured wallpaper path or Web storage key, or `null` if none.
  String? get backgroundImagePath => _preferences.backgroundImagePath;

  /// Path to the user's desktop shaders directory, or `null` on Web/test.
  String? get shadersDirectoryPath => _shaderProfileStore.shadersDirectoryPath;

  /// Most recent GLSL compilation or validation error, if any.
  ShaderCompileException? get lastShaderCompileError =>
      _shaderController.lastCompileError;

  /// Most recent wallpaper or shader file I/O validation error, if any.
  String? get lastShaderAssetError => _lastShaderAssetError;

  /// Latest wallpaper image load or upload error, or `null` when healthy.
  String? get lastWallpaperError => _lastWallpaperError;

  /// Sorted custom `.glsl` / `.frag` paths discovered in [shaderProfileStore].
  List<String> get availableCustomShaders => _availableCustomShaders;

  /// Returns the 8-float uniform parameter vector (`uParams0`, `uParams1`)
  /// configured for [passId].
  Float32List shaderParamsFor(String passId) {
    final stored = _shaderParamsByPass[passId];
    final result = Float32List(ShaderPassSpec.paramCount);
    if (stored == null) return result;
    final count = math.min(stored.length, result.length);
    for (var i = 0; i < count; i++) {
      result[i] = stored[i];
    }
    return result;
  }

  /// Whether the 28px tab bar should collapse when `<= 1` tab is open.
  bool get shouldShowTabBar {
    if (dockPosition == DockPosition.hidden) return false;
    if (_preferences.autoHideSingleTab && _tabs.length <= 1) return false;
    return true;
  }

  /// Aggregate relay WebSocket connection state across managed connections.
  ClientConnectionState get connectionState =>
      relayManager.aggregateConnectionState;

  /// Latest authentication rejection message from the primary or failing
  /// connection.
  String? get authErrorMessage {
    for (final conn in relayManager.connections) {
      if (conn.authErrorMessage case final msg?) return msg;
    }
    return null;
  }

  /// Current relay subscriber count reported for remote [ref], or `0`.
  int subscriberCountFor(RemoteSessionRef ref) =>
      relayManager.subscriberCountFor(ref);

  /// Counts of bell events observed during this session.
  int get bellEventsCount => _bellEventsCount;

  /// Count of `ESC _ A` audio events observed during this session.
  int get audioEventsCount => _audioEventsCount;

  /// Count of shell title updates observed during this session.
  int get titleEventsCount => _titleEventsCount;

  /// Remote sessions discovered across connected relays, excluding sessions
  /// currently cast by local panes inside this `fterm` process.
  List<RemoteSessionEntry> get availableRemoteSessions =>
      relayManager.availableRemoteSessions;

  /// Remote sessions across connected relays (excluding locally shared panes)
  /// that advertise [SessionSummary.allowSpawn].
  List<RemoteSessionEntry> get spawnableRemoteSessions => <RemoteSessionEntry>[
    for (final entry in availableRemoteSessions)
      if (entry.session.allowSpawn) entry,
  ];

  /// Whether [ref] is currently advertised by its relay directory with
  /// [SessionSummary.allowSpawn] enabled.
  bool canSpawnRemoteSession(RemoteSessionRef ref) =>
      relayManager.canSpawnRemoteSession(ref);

  /// Spawnable remote session belonging to the currently active tab (focused
  /// pane first, then any other pane in the active tab), or `null` when the
  /// active tab has no spawnable remote pane.
  RemoteSessionEntry? get activeTabSpawnableRemoteSession {
    final focused = _findSpawnableRemoteSession(focusedPane?.remoteSessionRef);
    if (focused != null) return focused;
    final tab = activeTab;
    if (tab == null) return null;
    for (final paneId in tab.splitTree.paneIds) {
      final match = _findSpawnableRemoteSession(
        _panes[paneId]?.remoteSessionRef,
      );
      if (match != null) return match;
    }
    return null;
  }

  /// Best candidate remote session reference for a top-level "New Remote
  /// Shell" action (active tab's spawnable remote session if present, else
  /// first spawnable remote session).
  RemoteSessionRef? get primarySpawnableRemoteSessionRef {
    if (activeTabSpawnableRemoteSession case final active?) {
      return (connectionId: active.connectionId, sessionId: active.session.id);
    }
    for (final entry in availableRemoteSessions) {
      if (entry.session.allowSpawn) {
        return (connectionId: entry.connectionId, sessionId: entry.session.id);
      }
    }
    return null;
  }

  RemoteSessionEntry? _findSpawnableRemoteSession(RemoteSessionRef? ref) {
    if (ref == null) return null;
    for (final entry in availableRemoteSessions) {
      if (entry.connectionId == ref.connectionId &&
          entry.session.id == ref.sessionId &&
          entry.session.allowSpawn) {
        return entry;
      }
    }
    return null;
  }

  /// Number of in-flight remote shell spawn requests awaiting a newly
  /// registered session in a relay directory.
  int get pendingRemoteSpawnCount => _pendingRemoteSpawns.length;

  /// Requests the caster owning [sourceRef] to spawn a fresh remote shell PTY
  /// (`SpawnSessionFrame`) into a new top-level tab on arrival.
  bool requestRemoteShellSpawn(RemoteSessionRef sourceRef) =>
      _enqueueRemoteShellSpawn(sourceRef);

  bool _enqueueRemoteShellSpawn(
    RemoteSessionRef sourceRef, {
    ({SplitAxis axis, String targetPaneId})? splitTarget,
  }) {
    if (_disposed ||
        !relayManager.requestSpawnSession(
          sourceRef,
          maxScrollbackLines: effectiveScrollbackLines,
        )) {
      return false;
    }
    final dirSessions =
        relayManager
            .connectionById(sourceRef.connectionId)
            ?.directorySessions ??
        const <SessionSummary>[];
    late final _PendingRemoteSpawn pending;
    pending = _PendingRemoteSpawn(
      connectionId: sourceRef.connectionId,
      baselineSessionIds: <SessionId>{
        for (final session in dirSessions) session.id,
      },
      splitAxis: splitTarget?.axis,
      targetPaneId: splitTarget?.targetPaneId,
      timeoutTimer: Timer(_remoteSpawnTimeout, () {
        _pendingRemoteSpawns.remove(pending);
      }),
    );
    _pendingRemoteSpawns.add(pending);
    return true;
  }

  /// Immutable copy of local self-casted session identifiers across panes.
  Set<SessionId> get ownedSharedSessionIds =>
      Set<SessionId>.unmodifiable(<SessionId>{
        for (final pane in _panes.values)
          if (pane.localHost?.shareSnapshot case LocalShareSnapshot(
            state: != .unshared,
            sessionId: final sessionId?,
          ))
            sessionId,
      });

  /// Current clock instance.
  Clock get workspaceClock => _clock;

  /// Counts live local shell panes and active outbound relay broadcasts so
  /// restarting for an update warns before terminating running sessions.
  ({int activeLocalShells, int activeLiveShares}) get activeLocalSessionCounts {
    var shells = 0;
    var shares = 0;
    for (final pane in _panes.values) {
      if (!pane.isLocal) continue;
      if (!pane.hasExited) {
        shells += 1;
      }
      final shareState = pane.shareSnapshot.state;
      if (shareState == LocalShareState.live ||
          shareState == LocalShareState.connecting) {
        shares += 1;
      }
    }
    return (activeLocalShells: shells, activeLiveShares: shares);
  }

  /// Flushes settings and closes all local PTYs and outbound shares in parallel
  /// before an update swap, bounded by a 2-second timeout.
  Future<void> prepareForUpdateSwap() async {
    if (_disposed) return;
    _updateSwapGeneration += 1;
    _quitOnExitPaneIds.clear();
    _settingsSaver.flush();
    await _settingsSaver.flushAsync();
    final activePanes = [..._panes.values];
    final activeEditors = [..._editorPanes.values];
    _panes.clear();
    _editorPanes.clear();
    _pendingEditorShaderNames.clear();
    _latchedPaneAutoShaders.clear();
    _latchedPaneAutoShaderPatterns.clear();
    _tabs.clear();
    relayManager.prepareForUpdateSwap();
    _quitOnExitPaneIds.clear();
    _activeTabIndex = 0;
    for (final editor in activeEditors) {
      _disposeEditorPane(editor);
    }
    if (activeEditors.isNotEmpty) {
      try {
        await _syncActiveShaders().timeout(const Duration(seconds: 1));
      } on TimeoutException {
        // Best-effort GPU handle teardown before update swap.
      }
    }
    try {
      await Future.wait([
        for (final pane in activePanes) pane.dispose(disposePort: true),
      ]).timeout(const Duration(seconds: 2));
    } on TimeoutException {
      // Local PTYs already received terminate concurrently with stopShare().
    }
  }

  /// Starts initial tabs (local shell on Desktop; auto-relay or Connect modal on Web).
  Future<void> start() async {
    if (!_lifecycle.tryStart()) return;
    updateViewModel.start();
    if (localHostDriver.isSupported) {
      final swapGen = _updateSwapGeneration;
      await _openStartupLocalTab();
      final pendingQuit = _activeQuitOnExit;
      if (pendingQuit != null) {
        await pendingQuit;
      }
      if (_disposed || _quitOnExitPending || _updateSwapGeneration != swapGen) {
        return;
      }
      unawaited(_startDesktopAutoConnections());
      _maybeStartLaunchTrace();
      await _maybeStartAutomationDriver();
      return;
    }
    final webStored = loadStoredRelayConnections(_storage);
    final webHasToken =
        launchConfig.token.isNotEmpty ||
        (webStored.connections.isNotEmpty &&
            webStored.connections.first.serverUrl ==
                '${launchConfig.serverUri}' &&
            webStored.connections.first.clientToken.isNotEmpty);
    if (launchConfig.promptForConnection && !webHasToken) {
      setOverlay(.connect);
    } else {
      unawaited(relayManager.startAutoConnections(launchConfig));
    }
    _syncAutoRemoteTabs();
    _maybeStartLaunchTrace();
    await _maybeStartAutomationDriver();
  }

  Future<void> _startDesktopAutoConnections() async {
    try {
      await relayManager.startAutoConnections(launchConfig);
      if (_injectedRepository != null &&
          !launchConfig.promptForConnection &&
          !launchConfig.hasExplicitServerUrl) {
        final primaryId = relayManager.primaryConnectionId;
        if (primaryId != null &&
            relayManager.connectionById(primaryId)?.connectionState ==
                .unconnected) {
          await relayManager.connect(primaryId);
        }
      }
    } on Object catch (error) {
      if (!_disposed) {
        _setStatusBanner('Saved Cloud Run IAP config invalid: $error');
      }
    }
  }

  Future<void> _maybeStartAutomationDriver() async {
    if (_disposed) return;
    if (!launchConfig.automationDriverEnabled &&
        !launchConfig.automationAllowPty &&
        launchConfig.automationPort == null &&
        launchConfig.automationTokenOverride == null) {
      return;
    }
    await _automationDriver.applyStartupFlags(
      enabled: launchConfig.automationDriverEnabled,
      allowPty: launchConfig.automationAllowPty,
      portOverride: launchConfig.automationPort,
      tokenOverride: launchConfig.automationTokenOverride,
    );
  }

  void _maybeStartLaunchTrace() {
    if (_disposed) return;
    if (launchConfig.traceOutPath == null &&
        launchConfig.traceDuration == null) {
      return;
    }
    unawaited(
      startTraceRecording(
        outputBasePath: launchConfig.traceOutPath,
        duration: launchConfig.traceDuration,
        exitOnComplete: launchConfig.traceExitOnComplete,
      ),
    );
  }

  /// Resolves an audience-scoped [IapTokenProvider] for [targetUri] (`wss://`
  /// only) from [connectionId] (or the primary connection when omitted).
  IapTokenProvider? resolveIapTokenProviderFor(
    Uri targetUri, {
    RelayConnectionId? connectionId,
  }) {
    final id = connectionId ?? relayManager.primaryConnectionId;
    if (id == null) return null;
    return relayManager.resolveIapProviderFor(id, targetUri);
  }

  /// Legacy single-relay connect helper bridging `FtermOverlay.connect` to
  /// [relayManager] (removed in PR 4C).
  Future<void> connectRelay({
    required Uri serverUri,
    required String clientToken,
    String? casterToken,
    String? iapServiceAccount,
    String? iapKeyFilePath,
    String? gcloudPath,
    Map<String, String>? gcloudEnvironment,
    String? tlsCaPath,
    bool persistCredentials = true,
  }) async {
    if (_disposed) return;
    final current = _primaryLegacyProfile;
    final isWss = serverUri.scheme == 'wss';
    final nextIap = RelayIapConfig(
      serviceAccount:
          iapServiceAccount?.trim() ?? (isWss ? activeIapServiceAccount : ''),
      keyFilePath:
          iapKeyFilePath?.trim() ?? (isWss ? activeIapKeyFilePath : ''),
      gcloudPath: gcloudPath?.trim() ?? activeGcloudPath,
      gcloudEnvironment: gcloudEnvironment ?? activeGcloudEnvironment,
    );
    final previousTlsCa = activeTlsCaPath;
    final nextTlsCa = tlsCaPath?.trim() ?? (isWss ? previousTlsCa : '');
    if (tlsCaPath != null) {
      _legacyAmbientTlsCaPath = null;
    } else if (!isWss && previousTlsCa.isNotEmpty) {
      _legacyAmbientTlsCaPath = previousTlsCa;
    } else if (isWss) {
      _legacyAmbientTlsCaPath = null;
    }
    final primaryId = relayManager.primaryConnectionId;
    final draft = RelayConnectionProfile(
      id: primaryId ?? const RelayConnectionId(''),
      name: current?.name ?? '',
      emoji: current?.emoji,
      serverUrl: '$serverUri',
      clientToken: clientToken,
      casterToken: casterToken ?? activeCasterToken,
      iap: nextIap,
      tlsCaPath: nextTlsCa,
      autoConnect: true,
    );
    _legacyRelayDisabled = false;
    _statusBanner = null;
    _lastConnectError = null;
    if (primaryId != null) {
      final effect = await relayManager.saveProfile(draft);
      if (!localHostDriver.isSupported) {
        relayManager.setWebPersistOnAuth(
          primaryId,
          persist: persistCredentials,
        );
      }
      if (_disposed) return;
      if (effect == .serverUrlChanged) {
        if (!localHostDriver.isSupported) {
          _pendingWebResumeSnapshot = WebWorkspaceResumeSnapshot.empty;
          _webResumeReconciled = true;
        }
        _cancelPendingSpawnsForConnection(primaryId);
        await _closeOpenRemotePanes(connectionId: primaryId);
        await _stopLocalPaneSharesForConnection(primaryId, <Object>[]);
      }
      if (!_disposed) await relayManager.connect(primaryId);
    } else if (persistCredentials) {
      await relayManager.addProfile(draft, connectNow: true);
    } else {
      final runtimeId = relayManager.registerRuntimeConnection(
        draft,
        source: .cliEphemeral,
      );
      await relayManager.connect(runtimeId);
    }
    if (persistCredentials && localHostDriver.isSupported && !_disposed) {
      saveStoredRelayCredentials(_storage, relayCredentials);
    }
    if (!_disposed && activeOverlay == .connect) {
      dismissOverlay();
    }
  }

  /// Legacy single-relay disable helper bridging `FtermOverlay.connect` to
  /// [relayManager] (removed in PR 4C).
  Future<void> disableRelay() async {
    if (_disposed) return;
    _legacyRelayDisabled = true;
    final primaryId = relayManager.primaryConnectionId;
    if (primaryId != null) {
      final snap = relayManager.connectionById(primaryId);
      if (snap != null && snap.profile.autoConnect) {
        await relayManager.saveProfile(
          snap.profile.copyWith(autoConnect: false),
        );
      }
    }
    if (localHostDriver.isSupported) {
      final creds = relayCredentials;
      saveStoredRelayCredentials(
        _storage,
        creds.isEmpty
            ? RelayCredentials(
                serverUrl: '$activeRelayUri',
                clientToken: activeClientToken,
                casterToken: activeCasterToken,
                disabled: true,
              )
            : RelayCredentials(
                serverUrl: creds.serverUrl,
                clientToken: creds.clientToken,
                casterToken: creds.casterToken,
                iapServiceAccount: creds.iapServiceAccount,
                iapKeyFilePath: creds.iapKeyFilePath,
                gcloudPath: creds.gcloudPath,
                gcloudEnvironment: creds.gcloudEnvironment,
                tlsCaPath: creds.tlsCaPath,
                disabled: true,
              ),
      );
    }
    _activeDisconnectAllCalls += 1;
    _notifyChromeChanged();
    try {
      _globalDisconnectEpoch += 1;
      _overlayMachine.cancelFileUpload();
      _cancelAllPendingRemoteSpawns();
      final errors = <Object>[];
      final [disconnectErrors, _] = await [
        relayManager.disconnectAll(),
        _stopAllLocalPaneShares(errors),
      ].wait;
      errors.addAll(disconnectErrors as List<Object>);
      if (_storage is BatchSettingsStorage) {
        await _runTeardownStep(() async {
          await _storage.flush();
          if (_storage.lastError case final writeErr?) {
            errors.add(writeErr);
          }
        }, errors);
      }
      if (!_disposed) {
        if (errors.isNotEmpty) {
          _setStatusBanner('Failed to fully disable relay: ${errors.first}');
        } else {
          _lastConnectError = null;
          _statusBanner = null;
          if (activeOverlay == .connect) dismissOverlay();
        }
      }
    } finally {
      _activeDisconnectAllCalls -= 1;
      if (!_disposed) _notifyChromeChanged();
    }
  }

  /// Legacy single-relay re-enable helper (removed in PR 4C).
  Future<void> enableRelay() async {
    if (_disposed || !canEnableRelay) return;
    final primaryId = relayManager.primaryConnectionId;
    if (primaryId == null) return;
    _legacyRelayDisabled = false;
    final snap = relayManager.connectionById(primaryId);
    if (snap != null && !snap.profile.autoConnect) {
      await relayManager.saveProfile(snap.profile.copyWith(autoConnect: true));
    }
    if (localHostDriver.isSupported) {
      saveStoredRelayCredentials(_storage, relayCredentials);
    }
    await relayManager.connect(primaryId);
  }

  /// Legacy single-relay enable/disable toggle (removed in PR 4C).
  Future<void> toggleRelayEnabled() async {
    if (_disposed) return;
    if (canDisableRelay) {
      await disableRelay();
    } else if (canEnableRelay) {
      await enableRelay();
    }
  }

  Future<void> _runTeardownStep(
    Future<void> Function() step,
    List<Object> errors,
  ) async {
    try {
      await step();
    } on Object catch (error) {
      errors.add(error);
    }
  }

  Future<void> _closeOpenRemotePanes({RelayConnectionId? connectionId}) async {
    final remotePaneIds = <String>[
      for (final pane in _panes.values)
        if (pane.remoteSessionRef case final ref?
            when connectionId == null || ref.connectionId == connectionId)
          pane.paneId,
    ];
    for (final paneId in remotePaneIds) {
      if (_disposed) return;
      await _closePaneInternal(paneId, force: true);
    }
    if (connectionId == null) {
      _dismissedRemoteSessions.clear();
    } else {
      _dismissedRemoteSessions.removeWhere(
        (ref) => ref.connectionId == connectionId,
      );
    }
  }

  Future<void> _stopLocalPaneSharesForConnection(
    RelayConnectionId connectionId,
    List<Object> errors,
  ) async {
    final panes = <FtermPaneController>[
      for (final pane in _panes.values)
        if (pane.shareConnectionId == connectionId &&
            pane.localHost != null &&
            pane.localHost!.shareSnapshot.state != .unshared)
          pane,
    ];
    if (panes.isEmpty) return;
    try {
      await [
        for (final pane in panes)
          _runTeardownStep(() => _stopShareForPane(pane), errors),
      ].wait;
    } finally {
      _syncOwnedShareSessions();
    }
  }

  Future<void> _stopAllLocalPaneShares(List<Object> errors) async {
    final panes = <FtermPaneController>[
      for (final pane in _panes.values)
        if (pane.localHost case final host?
            when host.shareSnapshot.state != .unshared)
          pane,
    ];
    try {
      if (panes.isNotEmpty) {
        await [
          for (final pane in panes)
            _runTeardownStep(() => _stopShareForPane(pane), errors),
        ].wait;
      }
    } finally {
      _syncOwnedShareSessions();
    }
  }

  /// Opens a new local shell tab (desktop only).
  Future<String?> openLocalShellTab([LocalShellConfig? config]) =>
      _openLocalShellTab(config ?? _defaultLocalShellConfig());

  Future<void> _openStartupLocalTab() async {
    final command = launchConfig.initialCommand?.trim();
    final hasInitialCommand = command != null && command.isNotEmpty;
    final quitOnExit = hasInitialCommand && launchConfig.quitOnExit;
    try {
      await _openLocalShellTab(
        _startupLocalShellConfig(),
        quitOnExit: quitOnExit,
      );
      if (quitOnExit && !_disposed) {
        // Yield one microtask so an already-completed exitCode callback can
        // mark _quitOnExitPending before start() launches relay/trace/automation.
        await Future<void>.microtask(() {});
      }
    } on Object catch (error) {
      if (!_disposed) {
        _setStatusBanner('Local shell failed: $error');
      }
    }
  }

  Future<String?> _openLocalShellTab(
    LocalShellConfig shellConfig, {
    bool quitOnExit = false,
  }) async {
    if (_disposed || !localHostDriver.isSupported) return null;
    final swapGen = _updateSwapGeneration;
    final host = await localHostDriver.openShell(shellConfig);
    if (_disposed || _updateSwapGeneration != swapGen) {
      await host.dispose();
      return null;
    }
    final paneId = _allocatePaneId();
    if (quitOnExit) {
      _quitOnExitPaneIds.add(paneId);
    }
    final pane = _createPaneController(
      paneId: paneId,
      port: host.port,
      localHost: host,
    );
    _panes[paneId] = pane;
    final tabId = _allocateTabId();
    final tab = FtermTabState(
      tabId: tabId,
      splitTree: SplitTreeModel.single(paneId),
    );
    _tabs.add(tab);
    _latchAutoColorIfNeeded(tab);
    _attachNewPaneAutoShader(tab, pane);
    _activeTabIndex = _tabs.length - 1;
    _syncFocusedPaneStates();
    _overlayMachine.open(FtermOverlay.none);
    _notifyChromeChanged();
    return tabId;
  }

  /// Opens or focuses a tab viewing [ref] from its relay connection.
  String? openRemoteSessionTab(RemoteSessionRef ref) {
    if (_disposed) return null;
    _dismissedRemoteSessions.remove(ref);
    final existingIdx = _findTabIndexForSession(ref);
    if (existingIdx >= 0) {
      selectTab(existingIdx);
      _overlayMachine.open(FtermOverlay.none);
      _notifyChromeChanged();
      return _tabs[existingIdx].tabId;
    }
    final port = relayManager.openTerminalPort(ref);
    final paneId = _allocatePaneId();
    final pane = _createPaneController(
      paneId: paneId,
      port: port,
      remoteSessionRef: ref,
    );
    _panes[paneId] = pane;
    final tabId = _allocateTabId();
    final tab = FtermTabState(
      tabId: tabId,
      splitTree: SplitTreeModel.single(paneId),
    );
    _tabs.add(tab);
    _latchAutoColorIfNeeded(tab);
    _attachNewPaneAutoShader(tab, pane);
    _activeTabIndex = _tabs.length - 1;
    _syncFocusedPaneStates();
    _overlayMachine.open(FtermOverlay.none);
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
    return tabId;
  }

  static const String _defaultStarterShaderGlsl = '''
// @fterm-stage: bg
void mainImage(out vec4 fragColor, in vec2 fragCoord) {
  vec2 uv = fragCoord / max(iResolution.xy, vec2(1.0));
  vec3 col = 0.5 + 0.5 * cos(iTime + uv.xyx + vec3(0.0, 2.0, 4.0));
  fragColor = vec4(col * 0.35, 1.0);
}
''';

  /// Opens an in-app GLSL shader editor tab for an existing custom shader
  /// ([pathOrKey]), a cloned built-in preset ([clonePreset]), or a fresh
  /// starter shader when both are omitted.
  ///
  /// When [pathOrKey] is already open in an editor pane, focuses that pane
  /// instead of opening a duplicate tab.
  Future<String?> openShaderEditorTab({
    String? pathOrKey,
    TerminalShaderPreset? clonePreset,
  }) async {
    if (_disposed) return null;
    final trimmedPath = pathOrKey?.trim();
    if (_focusExistingEditorTab(trimmedPath) case final existingTabId?) {
      return existingTabId;
    }

    final spec = await _resolveEditorTabSpec(
      pathOrKey: trimmedPath,
      clonePreset: clonePreset,
    );
    final reservedName = spec != null && spec.sourcePath == null
        ? spec.shaderName
        : null;
    try {
      if (_disposed || spec == null) return null;
      if (_focusExistingEditorTab(trimmedPath) case final existingTabId?) {
        return existingTabId;
      }

      final paneId = _allocatePaneId();
      final editor = _createShaderEditorPane(
        paneId: paneId,
        shaderName: spec.shaderName,
        sourcePath: spec.sourcePath,
        initialSource: spec.initialSource,
      );
      _editorPanes[paneId] = editor;
      final tabId = _allocateTabId();
      final tab = FtermTabState(
        tabId: tabId,
        splitTree: SplitTreeModel.single(paneId),
      );
      _tabs.add(tab);
      _latchAutoColorIfNeeded(tab);
      final latched = _latchEditorTabAutoShaderIfNeeded(tab);
      if (latched || _resolveNonTerminalTabAutoShader(tab) != null) {
        _syncActiveShadersIfPassSetChanged();
      }
      _activeTabIndex = _tabs.length - 1;
      _syncFocusedPaneStates();
      _overlayMachine.open(FtermOverlay.none);
      _notifyChromeChanged();
      return tabId;
    } finally {
      if (reservedName != null) {
        _pendingEditorShaderNames.remove(reservedName);
      }
    }
  }

  String? _focusExistingEditorTab(String? trimmedPath) {
    if (trimmedPath == null || trimmedPath.isEmpty) return null;
    final existing = _findExistingEditorPane(trimmedPath);
    if (existing == null) return null;
    focusPane(existing.paneId);
    _overlayMachine.open(FtermOverlay.none);
    _notifyChromeChanged();
    return _tabs[existing.tabIndex].tabId;
  }

  /// Persists the open shader editor pane [paneId] via [shaderProfileStore]
  /// and reloads custom shaders on success.
  Future<bool> saveShaderEditorPane(String paneId) async {
    if (_disposed) return false;
    final editor = _editorPanes[paneId];
    if (editor == null) return false;
    return editor.controller.save();
  }

  /// Copies the full source of shader editor pane [paneId] to the host
  /// clipboard and reports a status banner confirmation when the write
  /// succeeds.
  Future<bool> copyShaderEditorSource(String paneId) async {
    if (_disposed) return false;
    final editor = _editorPanes[paneId];
    if (editor == null) return false;
    final source = editor.source;
    if (source.isEmpty) return false;
    final shaderName = editor.shaderName;
    try {
      await _clipboardWriter(source);
    } on Object {
      return false;
    }
    if (_disposed) return false;
    _setStatusBanner('Copied $shaderName to clipboard.');
    return true;
  }

  /// Reads plain text from the host clipboard and pastes it into the currently
  /// focused shader editor pane, if any.
  Future<bool> pasteClipboardToFocusedEditor() async {
    if (_disposed || activeOverlay != FtermOverlay.none) return false;
    final editor = focusedEditorPane;
    if (editor == null || editor.controller.confirmingClose) return false;
    final wasPromptingSaveAs = editor.controller.promptingSaveAs;
    final String? text;
    try {
      text = await _clipboardReader();
    } on Object {
      return false;
    }
    if (_disposed ||
        text == null ||
        text.isEmpty ||
        activeOverlay != FtermOverlay.none ||
        focusedEditorPane != editor ||
        editor.controller.promptingSaveAs != wasPromptingSaveAs) {
      return false;
    }
    return editor.pasteText(text);
  }

  static String? _canonicalShaderKey(String? raw, String? shadersDir) {
    final trimmed = raw?.trim();
    if (trimmed == null || trimmed.isEmpty) return null;
    if (shadersDir != null && !p.isAbsolute(trimmed)) {
      return p.normalize(p.join(shadersDir, trimmed));
    }
    return p.normalize(trimmed);
  }

  ({int tabIndex, String paneId})? _findExistingEditorPane(String pathOrKey) {
    final shadersDir = _shaderProfileStore.shadersDirectoryPath;
    final targetKey = _canonicalShaderKey(pathOrKey, shadersDir);
    if (targetKey == null) return null;
    for (final editor in _editorPanes.values) {
      final existingKey = _canonicalShaderKey(editor.sourcePath, shadersDir);
      if (existingKey == null || !p.equals(existingKey, targetKey)) continue;
      final tabIndex = _findTabIndexContainingPane(editor.paneId);
      if (tabIndex >= 0) {
        return (tabIndex: tabIndex, paneId: editor.paneId);
      }
    }
    return null;
  }

  Future<({String shaderName, String? sourcePath, String initialSource})?>
  _resolveEditorTabSpec({
    String? pathOrKey,
    TerminalShaderPreset? clonePreset,
  }) async {
    if (pathOrKey != null && pathOrKey.isNotEmpty) {
      try {
        final loaded = await _shaderProfileStore.loadShaderSource(pathOrKey);
        final base = p.basename(pathOrKey);
        return (
          shaderName: base.isNotEmpty ? base : pathOrKey,
          sourcePath: pathOrKey,
          initialSource: loaded,
        );
      } on Object catch (error) {
        if (!_disposed) {
          _lastShaderAssetError = '$error';
          _setStatusBanner('Unable to open shader: $error');
        }
        return null;
      }
    }

    if (clonePreset != null && clonePreset != TerminalShaderPreset.none) {
      final source =
          BuiltinShaders.sourceForPreset(clonePreset) ??
          _defaultStarterShaderGlsl;
      return (
        shaderName: _allocateUniqueShaderName('${clonePreset.wireName}_custom'),
        sourcePath: null,
        initialSource: source,
      );
    }

    return (
      shaderName: _allocateUniqueShaderName('shader'),
      sourcePath: null,
      initialSource: _defaultStarterShaderGlsl,
    );
  }

  String _allocateUniqueShaderName(String prefix) {
    final usedNames = <String>{
      for (final editor in _editorPanes.values) editor.shaderName,
      for (final path in _availableCustomShaders) p.basename(path),
      ..._pendingEditorShaderNames,
    };
    if (prefix != 'shader') {
      final direct = '$prefix.glsl';
      if (!usedNames.contains(direct)) {
        _pendingEditorShaderNames.add(direct);
        return direct;
      }
    }
    while (true) {
      final index = ++_untitledShaderCounter;
      final candidate = '${prefix}_$index.glsl';
      if (!usedNames.contains(candidate)) {
        _pendingEditorShaderNames.add(candidate);
        return candidate;
      }
    }
  }

  ShaderEditorPane _createShaderEditorPane({
    required String paneId,
    required String shaderName,
    required String? sourcePath,
    required String initialSource,
  }) {
    final controller = ShaderEditorController(
      shaderName: shaderName,
      sourcePath: sourcePath,
      initialSource: initialSource,
      onCompile: (source, mode) => _compileEditorDraft(paneId, source, mode),
      onSave: _persistEditorShader,
    );
    final watchdog = GpuFrameWatchdog(
      warmupFrameCount: GpuFrameWatchdog.recommendedWarmupFrameCount,
      onShaderQuarantined: (shaderId, reason) {
        if (_disposed) return;
        triggerShaderEmergencyStop(
          reason: 'Shader "$shaderId" quarantined: $reason',
          autoRecoverable: true,
        );
      },
    );
    if (!_workspaceVisible) {
      watchdog.setSuspended(true, source: _visibilityWatchdogSource);
    }
    if (_windowSizeMoveActive) {
      watchdog.setSuspended(true, source: _sizeMoveWatchdogSource);
    }
    final editor = ShaderEditorPane(
      paneId: paneId,
      controller: controller,
      theme: _colorResolver.theme,
      gpuFrameWatchdog: watchdog,
      onCopyText: _writeHostClipboard,
      onCloseConfirmed: () =>
          unawaited(_closePaneInternal(paneId, force: true)),
    );
    _attachEditorListeners(editor);
    return editor;
  }

  void _attachEditorListeners(ShaderEditorPane editor) {
    final controller = editor.controller;
    var wasDirty = controller.isDirty;
    var lastMode = controller.previewMode;
    var lastName = controller.shaderName;
    var hadPreviewPass = editor.activePreviewPassSpec != null;
    void listener() {
      if (_disposed) return;
      final dirtyChanged = controller.isDirty != wasDirty;
      final modeChanged = controller.previewMode != lastMode;
      final nameChanged = controller.shaderName != lastName;
      final hasPreviewPass = editor.activePreviewPassSpec != null;
      final previewPassCleared = hadPreviewPass && !hasPreviewPass;
      wasDirty = controller.isDirty;
      lastMode = controller.previewMode;
      lastName = controller.shaderName;
      hadPreviewPass = hasPreviewPass;
      if ((modeChanged &&
              controller.previewMode == ShaderEditorPreviewMode.off) ||
          previewPassCleared) {
        unawaited(_syncActiveShaders());
      }
      if (dirtyChanged || nameChanged) {
        _syncActiveShadersIfPassSetChanged();
        _notifyChromeChanged();
      }
    }

    _editorListeners[editor.paneId] = listener;
    controller.addListener(listener);
  }

  void _disposeEditorPane(ShaderEditorPane editor) {
    final listener = _editorListeners.remove(editor.paneId);
    if (listener != null) {
      editor.controller.removeListener(listener);
    }
    editor.dispose();
    editor.gpuFrameWatchdog.dispose();
    editor.controller.dispose();
  }

  Future<List<ShaderDiagnostic>> _compileEditorDraft(
    String paneId,
    String source,
    ShaderEditorPreviewMode mode,
  ) async {
    if (_disposed) return const <ShaderDiagnostic>[];
    final passId = 'editor:$paneId';
    if (mode != ShaderEditorPreviewMode.off &&
        !_shaderGuard.isEmergencyStopped) {
      await _syncActiveShaders();
      final error = _shaderController.compileErrorForPass(passId);
      if (error != null) throw error;
      return const <ShaderDiagnostic>[];
    }
    if (!_shaderController.supportsCustomGlsl) {
      return const <ShaderDiagnostic>[];
    }
    final handle = await _shaderController.backend.compile(passId, source);
    handle.dispose();
    return const <ShaderDiagnostic>[];
  }

  bool _isExternalShaderPath(String? sourcePath) {
    final trimmed = sourcePath?.trim();
    if (trimmed == null || trimmed.isEmpty) return false;
    if (!p.isAbsolute(trimmed)) {
      return trimmed.contains('/') || trimmed.contains(r'\');
    }
    final shadersDir = _shaderProfileStore.shadersDirectoryPath;
    if (shadersDir == null) return true;
    final resolvedFile = resolveCanonicalShaderPath(trimmed);
    final resolvedDir = resolveCanonicalShaderPath(shadersDir);
    return !p.equals(p.dirname(resolvedFile), resolvedDir);
  }

  Future<bool> _persistEditorShader(
    String shaderName,
    String? sourcePath,
    String source,
  ) async {
    if (_disposed) return false;
    if (_isExternalShaderPath(sourcePath)) {
      _lastShaderAssetError =
          'External shader "$sourcePath" is outside the managed shaders folder. Use Save As to copy it into fterm.';
      _setStatusBanner(_lastShaderAssetError!);
      return false;
    }
    final targetName = _resolveSaveShaderName(shaderName, sourcePath);
    try {
      await _shaderProfileStore.saveShaderSource(targetName, source);
      if (_disposed) return false;
      _lastShaderAssetError = null;
      await reloadShaders();
      return true;
    } on Object catch (error) {
      if (!_disposed) {
        _lastShaderAssetError = '$error';
        _setStatusBanner('Shader save failed: $error');
      }
      return false;
    }
  }

  static String _resolveSaveShaderName(String shaderName, String? sourcePath) {
    final raw = (sourcePath != null && sourcePath.trim().isNotEmpty)
        ? sourcePath.trim()
        : shaderName.trim();
    final candidate = (raw.contains('/') || raw.contains(r'\'))
        ? p.basename(raw)
        : raw;
    if (candidate.isEmpty) return 'shader.glsl';
    return isSupportedShaderFilename(candidate) ? candidate : '$candidate.glsl';
  }

  /// Splits the currently focused pane along [axis].
  ///
  /// On Desktop hosts, spawns a new local shell in the new split pane (unless
  /// [remoteSessionRef] is explicitly specified). On Web/viewer hosts, spawns a
  /// fresh remote shell when [remoteSessionRef] is `null` and the focused
  /// session advertises `allowSpawn`, or mirrors [remoteSessionRef] / the
  /// focused remote session otherwise.
  Future<String?> splitFocusedPane(
    SplitAxis axis, {
    RemoteSessionRef? remoteSessionRef,
    LocalShellConfig? localShellConfig,
  }) async {
    if (_disposed) return null;
    final tab = activeTab;
    if (tab == null) {
      return _openSplitInEmptyWorkspace(
        remoteSessionRef: remoteSessionRef,
        localShellConfig: localShellConfig,
      );
    }

    final targetPaneId = tab.splitTree.focusedPaneId;
    if (_trySpawnRemoteSplit(
      axis: axis,
      targetPaneId: targetPaneId,
      remoteSessionRef: remoteSessionRef,
    )) {
      return null;
    }

    final newPaneId = _allocatePaneId();
    final newPane = await _createSplitPane(
      tab: tab,
      targetPaneId: targetPaneId,
      newPaneId: newPaneId,
      currentPane: _panes[targetPaneId],
      remoteSessionRef: remoteSessionRef,
      localShellConfig: localShellConfig,
    );
    if (newPane == null) return null;

    _panes[newPaneId] = newPane;
    tab.splitTree = tab.splitTree.splitPane(
      targetPaneId: targetPaneId,
      newPaneId: newPaneId,
      axis: axis,
    );
    _attachNewPaneAutoShader(tab, newPane);
    _syncFocusedPaneStates();
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
    return newPaneId;
  }

  bool _trySpawnRemoteSplit({
    required SplitAxis axis,
    required String targetPaneId,
    required RemoteSessionRef? remoteSessionRef,
  }) {
    if (localHostDriver.isSupported || remoteSessionRef != null) return false;
    final currentRef = _panes[targetPaneId]?.remoteSessionRef;
    if (currentRef == null || !canSpawnRemoteSession(currentRef)) {
      return false;
    }
    return _enqueueRemoteShellSpawn(
      currentRef,
      splitTarget: (axis: axis, targetPaneId: targetPaneId),
    );
  }

  Future<String?> _openSplitInEmptyWorkspace({
    RemoteSessionRef? remoteSessionRef,
    LocalShellConfig? localShellConfig,
  }) async {
    if (localHostDriver.isSupported && remoteSessionRef == null) {
      return openLocalShellTab(localShellConfig);
    }
    if (remoteSessionRef != null) {
      return openRemoteSessionTab(remoteSessionRef);
    }
    return null;
  }

  Future<FtermPaneController?> _createSplitPane({
    required FtermTabState tab,
    required String targetPaneId,
    required String newPaneId,
    required FtermPaneController? currentPane,
    required RemoteSessionRef? remoteSessionRef,
    required LocalShellConfig? localShellConfig,
  }) async {
    final useLocal =
        remoteSessionRef == null &&
        localHostDriver.isSupported &&
        (currentPane?.isLocal ?? true);
    if (!useLocal) {
      final firstAvailable = availableRemoteSessions.firstOrNull;
      final targetRef =
          remoteSessionRef ??
          currentPane?.remoteSessionRef ??
          (firstAvailable == null
              ? null
              : (
                  connectionId: firstAvailable.connectionId,
                  sessionId: firstAvailable.session.id,
                ));
      if (targetRef == null) return null;
      return _createPaneController(
        paneId: newPaneId,
        port: relayManager.openTerminalPort(targetRef),
        remoteSessionRef: targetRef,
      );
    }

    final host = await localHostDriver.openShell(
      localShellConfig ??
          _defaultLocalShellConfig(
            workingDirectory: currentPane?.localHost?.port.workingDirectory,
          ),
    );
    if (_disposed ||
        !_tabs.contains(tab) ||
        !tab.splitTree.containsPane(targetPaneId)) {
      await host.dispose();
      return null;
    }
    return _createPaneController(
      paneId: newPaneId,
      port: host.port,
      localHost: host,
    );
  }

  /// Closes [paneId] (or the currently focused pane), promoting its sibling or
  /// closing the containing tab when it is the final pane.
  ///
  /// When [force] is `true`, closes dirty shader editor panes immediately
  /// without opening the inline unsaved-changes confirmation prompt.
  Future<void> closePane([String? paneId, bool force = false]) async {
    if (_disposed) return;
    final targetPaneId = paneId ?? activeTab?.splitTree.focusedPaneId;
    if (targetPaneId == null) return;
    await _closePaneInternal(targetPaneId, force: force);
  }

  Future<void> _closePaneInternal(
    String targetPaneId, {
    required bool force,
  }) async {
    if (_disposed) return;
    final tabIdx = _findTabIndexContainingPane(targetPaneId);
    if (tabIdx < 0) return;

    final editor = _editorPanes[targetPaneId];
    if (!force && editor != null && !editor.controller.requestClose()) {
      focusPane(targetPaneId);
      return;
    }

    final tab = _tabs[tabIdx];
    _cancelPendingSpawnsForPane(targetPaneId);
    _latchedPaneAutoShaders.remove(targetPaneId);
    _latchedPaneAutoShaderPatterns.remove(targetPaneId);
    _quitOnExitPaneIds.remove(targetPaneId);
    final removedPane = _panes.remove(targetPaneId);
    final removedEditor = _editorPanes.remove(targetPaneId);
    final nextTree = tab.splitTree.closePane(targetPaneId);
    if (nextTree == null) {
      _removeTabAt(_tabs.indexOf(tab));
    } else {
      tab.splitTree = nextTree;
    }
    _recordClosedPaneMetadata(removedPane);
    if (removedPane != null) {
      _disposeScopeIfUnused(removedPane);
    }
    _syncFocusedPaneStates();
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
    if (removedEditor != null) {
      _disposeEditorPane(removedEditor);
      if (!_disposed) {
        unawaited(_syncActiveShaders());
      }
    } else if (removedPane != null) {
      _syncActiveShadersIfPassSetChanged();
    }
    if (removedPane != null) {
      await removedPane.dispose(disposePort: true);
    }
  }

  static String _scopeKeyForPane(FtermPaneController pane) =>
      switch (pane.remoteSessionRef) {
        final ref? => '${ref.connectionId.value}:${ref.sessionId.value}',
        null => pane.paneId,
      };

  void _disposeScopeIfUnused(
    FtermPaneController pane, {
    String? excludingPaneId,
    bool requireLive = false,
  }) {
    final scopeKey = _scopeKeyForPane(pane);
    final stillInUse = _panes.values.any(
      (other) =>
          other.paneId != excludingPaneId &&
          _scopeKeyForPane(other) == scopeKey &&
          (!requireLive || !other.hasExited),
    );
    if (!stillInUse) {
      audioController.disposeScope(scopeKey);
    }
  }

  void _recordClosedPaneMetadata(FtermPaneController? pane) {
    if (pane == null) return;
    if (pane.shareConnectionId != null) {
      pane.shareConnectionId = null;
      _syncOwnedShareSessions();
    }
    if (pane.remoteSessionRef case final ref?) {
      final stillOpenElsewhere = _panes.values.any(
        (other) => other.remoteSessionRef == ref,
      );
      if (!stillOpenElsewhere) {
        _dismissedRemoteSessions.add(ref);
      }
    }
  }

  void _removeTabAt(int tabIdx) {
    _tabs.removeAt(tabIdx);
    if (_tabs.isEmpty) {
      _activeTabIndex = 0;
    } else if (_activeTabIndex >= _tabs.length) {
      _activeTabIndex = _tabs.length - 1;
    } else if (tabIdx < _activeTabIndex) {
      _activeTabIndex -= 1;
    }
  }

  /// Closes an entire tab at [tabIndex] and disposes all of its panes.
  ///
  /// When [force] is `false` and the tab contains a dirty shader editor pane,
  /// focuses that pane and opens its inline close confirmation prompt instead
  /// of discarding unsaved changes.
  Future<void> closeTab(int tabIndex, {bool force = false}) async {
    if (_disposed || tabIndex < 0 || tabIndex >= _tabs.length) return;
    final tab = _tabs[tabIndex];
    if (!force) {
      for (final paneId in tab.splitTree.paneIds) {
        final editor = _editorPanes[paneId];
        if (editor != null && !editor.controller.requestClose()) {
          focusPane(paneId);
          return;
        }
      }
    }
    for (final paneId in [...tab.splitTree.paneIds]) {
      await _closePaneInternal(paneId, force: true);
    }
  }

  /// Selects tab [index] and clears its unread bell badge.
  void selectTab(int index) {
    if (_disposed || index < 0 || index >= _tabs.length) return;
    _activeTabIndex = index;
    _tabs[index].unreadBellCount = 0;
    _syncFocusedPaneStates();
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Switches to the next or previous tab cyclically.
  void cycleTab({bool reverse = false}) {
    if (_tabs.length <= 1) return;
    final step = reverse ? -1 : 1;
    selectTab((activeTabIndex + step + _tabs.length) % _tabs.length);
  }

  /// Reorders the tab at [oldIndex] to the pre-removal insertion slot [newIndex]
  /// (`0..tabs.length`, matching Flutter's `ReorderCallback` convention).
  ///
  /// When [newIndex] is greater than [oldIndex], it is decremented by 1 after
  /// removal, so `newIndex == oldIndex + 1` is a no-op.
  void reorderTabs(int oldIndex, int newIndex) {
    if (_disposed ||
        oldIndex < 0 ||
        oldIndex >= _tabs.length ||
        newIndex < 0 ||
        newIndex > _tabs.length) {
      return;
    }
    final insertAt = (newIndex > oldIndex ? newIndex - 1 : newIndex).clamp(
      0,
      _tabs.length - 1,
    );
    if (insertAt == oldIndex) return;
    final activeId = activeTab?.tabId;
    final item = _tabs.removeAt(oldIndex);
    _tabs.insert(insertAt, item);
    if (activeId != null) {
      final nextActive = _tabs.indexWhere((t) => t.tabId == activeId);
      if (nextActive >= 0) _activeTabIndex = nextActive;
    }
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Focuses [paneId] directly (e.g., on pointer down inside a split leaf).
  void focusPane(String paneId) {
    final tabIdx = _findTabIndexContainingPane(paneId);
    if (tabIdx < 0) return;
    final tab = _tabs[tabIdx];
    if (tabIdx == _activeTabIndex &&
        tab.splitTree.focusedPaneId == paneId &&
        tab.unreadBellCount == 0) {
      return;
    }
    _activeTabIndex = tabIdx;
    tab.unreadBellCount = 0;
    tab.splitTree = tab.splitTree.focusPane(paneId);
    _syncFocusedPaneStates();
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Moves pane focus directionally (`hjkl` / arrows) in the active tab.
  void focusDirection(FocusDirection direction) {
    final tab = activeTab;
    if (tab == null) return;
    final next = tab.splitTree.focusDirection(direction);
    if (identical(next, tab.splitTree)) return;
    tab.splitTree = next;
    _syncFocusedPaneStates();
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Updates split divider [ratio] for [splitId] in the active tab.
  void setSplitRatio(String splitId, double ratio) {
    final tab = activeTab;
    if (tab == null) return;
    final next = tab.splitTree.setSplitRatio(splitId, ratio);
    if (identical(next, tab.splitTree)) return;
    tab.splitTree = next;
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Toggles `tmux`-style fullscreen zoom on the focused pane.
  void toggleZoom() {
    final tab = activeTab;
    if (tab == null) return;
    final next = tab.splitTree.toggleZoom();
    if (identical(next, tab.splitTree)) return;
    tab.splitTree = next;
    _notifyChromeChanged();
  }

  /// Renames [tabIndex] (or [activeTabIndex]) with a pinned title, or clears
  /// the pin when [clearPin] is true to follow live shell titles again.
  void renameTab({
    int? tabIndex,
    required String title,
    bool clearPin = false,
  }) {
    final idx = tabIndex ?? activeTabIndex;
    if (idx < 0 || idx >= _tabs.length) return;
    final tab = _tabs[idx];
    final trimmed = title.trim();
    if (clearPin || trimmed.isEmpty) {
      tab.pinnedTitle = null;
    } else {
      tab.pinnedTitle = trimmed;
    }
    _reconcileTabColorAfterRename(tab);
    _reconcileTabShaderAfterRename(tab);
    final pane = _panes[tab.splitTree.focusedPaneId];
    if (pane?.remotePort case final remote?) {
      final wireTitle = clearPin
          ? (remote.shellTitle.isNotEmpty
                ? remote.shellTitle
                : remote.displayTitle)
          : (trimmed.isNotEmpty ? trimmed : remote.displayTitle);
      remote.rename(wireTitle, clearPin: clearPin || trimmed.isEmpty);
    }
    _overlayMachine.open(FtermOverlay.none);
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Active customizable tab color palette from user preferences.
  TabColorPalette get tabColorPalette => _preferences.tabColorPalette;

  /// Global tab background opacity multiplier in `[0.0, 1.0]`.
  double get tabColorOpacity => _preferences.tabColorOpacity;

  /// Ordered tab-title auto-coloring rules (`PATTERN=COLOR_OR_NAME`).
  TabAutoColorRules get tabAutoColorRules => _preferences.tabAutoColorRules;

  /// Policy controlling when [tabAutoColorRules] evaluate against tab titles.
  TabAutoColorMode get tabAutoColorMode => _preferences.tabAutoColorMode;

  /// Updates and persists the customizable [TabColorPalette], reconciling
  /// auto-color rules and open tabs for any renamed or removed swatches.
  void updateTabColorPalette(
    TabColorPalette palette, {
    String? renamedFrom,
    String? renamedTo,
  }) {
    if (_disposed || palette.isEmpty) return;
    final previous = _preferences.tabColorPalette;
    if (palette == previous) return;
    final nextRules = _reconcileAutoColorRules(
      previous: previous,
      next: palette,
      renamedFrom: renamedFrom,
      renamedTo: renamedTo,
    );
    final tabsChanged = _reconcileTabColorNames(
      previous: previous,
      next: palette,
      renamedFrom: renamedFrom,
      renamedTo: renamedTo,
    );
    _reconcileLatchedAutoColors(
      previous: previous,
      next: palette,
      renamedFrom: renamedFrom,
      renamedTo: renamedTo,
    );
    updatePreferences(
      _preferences.copyWith(
        tabColorPalette: palette,
        tabAutoColorRules: nextRules,
      ),
    );
    if (tabsChanged) _persistWebWorkspaceResumeSnapshot();
  }

  /// Resets the tab color palette back to the built-in CharmTone defaults.
  void resetTabColorPalette() =>
      updateTabColorPalette(TabColorPalette.defaults);

  TabAutoColorRules _reconcileAutoColorRules({
    required TabColorPalette previous,
    required TabColorPalette next,
    String? renamedFrom,
    String? renamedTo,
  }) {
    final current = _preferences.tabAutoColorRules;
    if (current.isEmpty) return current;
    final fromLower = renamedFrom?.trim().toLowerCase();
    var changed = false;
    final updated = <TabAutoColorRule>[];
    for (final rule in current.rules) {
      final nextRef = _reconcileRuleColorRef(
        ref: rule.colorRef,
        previous: previous,
        next: next,
        fromLower: fromLower,
        renamedTo: renamedTo,
      );
      if (nextRef != rule.colorRef) changed = true;
      updated.add(TabAutoColorRule(pattern: rule.pattern, colorRef: nextRef));
    }
    return changed ? TabAutoColorRules.fromRules(updated) : current;
  }

  static String _reconcileRuleColorRef({
    required String ref,
    required TabColorPalette previous,
    required TabColorPalette next,
    required String? fromLower,
    required String? renamedTo,
  }) {
    if (ref.startsWith('#')) return ref;
    if (fromLower != null &&
        renamedTo != null &&
        ref.toLowerCase() == fromLower) {
      return next.findByName(renamedTo)?.name ?? renamedTo;
    }
    if (next.findByName(ref) != null) return ref;
    return previous.findByName(ref)?.hex ?? ref;
  }

  bool _reconcileTabColorNames({
    required TabColorPalette previous,
    required TabColorPalette next,
    String? renamedFrom,
    String? renamedTo,
  }) {
    final fromLower = renamedFrom?.trim().toLowerCase();
    final renamedEntry = renamedTo != null ? next.findByName(renamedTo) : null;
    var changed = false;
    for (final tab in _tabs) {
      if (_reconcileSingleTabColor(
        tab,
        previous: previous,
        next: next,
        fromLower: fromLower,
        renamedTo: renamedTo,
        renamedEntry: renamedEntry,
      )) {
        changed = true;
      }
    }
    return changed;
  }

  static bool _reconcileSingleTabColor(
    FtermTabState tab, {
    required TabColorPalette previous,
    required TabColorPalette next,
    required String? fromLower,
    required String? renamedTo,
    required TabColorEntry? renamedEntry,
  }) {
    final assigned = tab.colorName;
    if (assigned == null) return false;
    if (fromLower != null &&
        renamedTo != null &&
        assigned.toLowerCase() == fromLower) {
      tab
        ..colorName = renamedEntry?.name ?? renamedTo
        ..customColorArgb = renamedEntry?.argb ?? tab.customColorArgb;
      return true;
    }
    if (next.findByName(assigned) case final live?) {
      if (tab.customColorArgb == live.argb) return false;
      tab.customColorArgb = live.argb;
      return true;
    }
    final prior = previous.findByName(assigned);
    if (prior == null) return false;
    tab
      ..colorName = null
      ..customColorArgb = prior.argb;
    return true;
  }

  void _reconcileLatchedAutoColors({
    required TabColorPalette previous,
    required TabColorPalette next,
    String? renamedFrom,
    String? renamedTo,
  }) {
    final fromLower = renamedFrom?.trim().toLowerCase();
    final renamedEntry = renamedTo != null ? next.findByName(renamedTo) : null;
    for (final tab in _tabs) {
      _reconcileSingleLatchedColor(
        tab,
        previous: previous,
        next: next,
        fromLower: fromLower,
        renamedTo: renamedTo,
        renamedEntry: renamedEntry,
      );
    }
  }

  static void _reconcileSingleLatchedColor(
    FtermTabState tab, {
    required TabColorPalette previous,
    required TabColorPalette next,
    required String? fromLower,
    required String? renamedTo,
    required TabColorEntry? renamedEntry,
  }) {
    final latched = tab.latchedAutoColorName;
    if (latched == null) return;
    if (fromLower != null &&
        renamedTo != null &&
        latched.toLowerCase() == fromLower) {
      tab
        ..latchedAutoColorName = renamedEntry?.name ?? renamedTo
        ..latchedAutoColorArgb = renamedEntry?.argb ?? tab.latchedAutoColorArgb;
      return;
    }
    if (next.findByName(latched) case final live?) {
      tab.latchedAutoColorArgb = live.argb;
      return;
    }
    final prior = previous.findByName(latched);
    tab
      ..latchedAutoColorName = null
      ..latchedAutoColorArgb = prior?.argb ?? tab.latchedAutoColorArgb;
  }

  /// Updates and persists the ordered [TabAutoColorRules].
  ///
  /// When [tabAutoColorMode] is active, open tabs whose resolved titles match
  /// newly added or modified rules — or the tab identified by [promoteTabId]
  /// (when invoked from right-click **Customize Tab Colors…**) if it matches
  /// [rules] — release any prior manual color pin or clear suppression so the
  /// saved rule takes effect immediately.
  void updateTabAutoColorRules(
    TabAutoColorRules rules, {
    String? promoteTabId,
  }) {
    if (_disposed) return;
    final previous = _preferences.tabAutoColorRules;
    final rulesChanged = rules != previous;
    if (!rulesChanged && promoteTabId == null) return;
    if (rulesChanged) {
      updatePreferences(_preferences.copyWith(tabAutoColorRules: rules));
    }
    final tabsReleased = _promoteTabsForUpdatedRules(
      previous: previous,
      next: rules,
      promoteTabId: promoteTabId,
      relatchPromoted: !rulesChanged,
    );
    if (!rulesChanged && !tabsReleased) return;
    if (rulesChanged) {
      _syncLatchedAutoColors();
    } else {
      _notifyChromeChanged();
    }
    if (tabsReleased) _persistWebWorkspaceResumeSnapshot();
  }

  bool _promoteTabsForUpdatedRules({
    required TabAutoColorRules previous,
    required TabAutoColorRules next,
    String? promoteTabId,
    required bool relatchPromoted,
  }) {
    if (_preferences.tabAutoColorMode == .off || next.isEmpty) return false;
    final changedPatterns = _addedOrChangedRulePatterns(
      previous: previous,
      next: next,
    );
    var released = false;
    for (final tab in _tabs) {
      if (!hasActiveManualTabColor(tab) && !tab.colorExplicitlyCleared) {
        continue;
      }
      final title = tab.resolveTitle(_panes, editorPanes: _editorPanes);
      final winningRule = next.matchRule(
        title,
        palette: _preferences.tabColorPalette,
      );
      if (winningRule == null) continue;
      final winningLower = winningRule.pattern.toLowerCase();
      final isOriginRuleUnchanged =
          promoteTabId != null &&
          tab.tabId == promoteTabId &&
          previous
                  .matchRule(title, palette: _preferences.tabColorPalette)
                  ?.pattern
                  .toLowerCase() ==
              winningLower;
      final shouldPromote =
          isOriginRuleUnchanged || changedPatterns.contains(winningLower);
      if (!shouldPromote) continue;
      tab
        ..colorName = null
        ..customColorArgb = null
        ..latchedAutoColorName = null
        ..latchedAutoColorArgb = null
        ..colorExplicitlyCleared = false;
      if (relatchPromoted) {
        _latchAutoColorIfNeeded(tab, forceReevaluate: true);
      }
      released = true;
    }
    return released;
  }

  static Set<String> _addedOrChangedRulePatterns({
    required TabAutoColorRules previous,
    required TabAutoColorRules next,
  }) {
    final prevByLower = <String, String>{
      for (final rule in previous.rules)
        rule.pattern.toLowerCase(): rule.colorRef,
    };
    return <String>{
      for (final rule in next.rules)
        if (prevByLower[rule.pattern.toLowerCase()] != rule.colorRef)
          rule.pattern.toLowerCase(),
    };
  }

  void _reconcileTabColorAfterRename(FtermTabState tab) {
    tab.colorExplicitlyCleared = false;
    if (_preferences.tabAutoColorMode != .off &&
        _matchesAutoColorRules(tab, _preferences.tabAutoColorRules)) {
      tab
        ..colorName = null
        ..customColorArgb = null;
    }
    _latchAutoColorIfNeeded(tab, forceReevaluate: true);
  }

  bool _matchesAutoColorRules(FtermTabState tab, TabAutoColorRules rules) {
    if (rules.isEmpty) return false;
    final title = tab.resolveTitle(_panes, editorPanes: _editorPanes);
    return rules.match(title, palette: _preferences.tabColorPalette) != null;
  }

  /// Updates and persists [TabAutoColorMode] (`off`, `onOpen`, or `live`).
  void setTabAutoColorMode(TabAutoColorMode mode) {
    if (_disposed) return;
    if (mode == _preferences.tabAutoColorMode) return;
    updatePreferences(_preferences.copyWith(tabAutoColorMode: mode));
    _syncLatchedAutoColors();
  }

  void _syncLatchedAutoColors() {
    for (final tab in _tabs) {
      tab
        ..latchedAutoColorName = null
        ..latchedAutoColorArgb = null;
      if (_preferences.tabAutoColorMode == .onOpen) {
        _latchAutoColorIfNeeded(tab, forceReevaluate: true);
      }
    }
    _notifyChromeChanged();
  }

  /// Updates and persists the global tab background opacity multiplier.
  void setTabColorOpacity(double opacity) {
    if (_disposed) return;
    final clamped = opacity.isFinite ? opacity.clamp(0.0, 1.0).toDouble() : 1.0;
    if (clamped == _preferences.tabColorOpacity) return;
    updatePreferences(_preferences.copyWith(tabColorOpacity: clamped));
  }

  /// Assigns a palette [colorName] and/or direct [customColorArgb] to
  /// [tabIndex] (or [activeTabIndex]).
  void setTabColor({int? tabIndex, String? colorName, int? customColorArgb}) {
    if (_disposed) return;
    final idx = tabIndex ?? activeTabIndex;
    if (idx < 0 || idx >= _tabs.length) return;
    final tab = _tabs[idx];
    final cleanName = colorName != null
        ? TabColorPalette.normalizeName(colorName)
        : null;
    final matched = cleanName != null
        ? _preferences.tabColorPalette.findByName(cleanName)
        : null;
    final resolvedName = matched?.name ?? cleanName;
    final resolvedArgb = (customColorArgb ?? matched?.argb) != null
        ? (customColorArgb ?? matched!.argb) & 0xFFFFFFFF
        : null;
    if (resolvedArgb == null) return;
    if (tab.colorName == resolvedName &&
        tab.customColorArgb == resolvedArgb &&
        !tab.colorExplicitlyCleared) {
      return;
    }
    tab
      ..colorName = resolvedName
      ..customColorArgb = resolvedArgb
      ..colorExplicitlyCleared = false;
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Clears the active color on [tabIndex] (or [activeTabIndex]).
  ///
  /// When the tab has a manual color pin, removes the pin and re-evaluates
  /// auto-color rules (falling back to any matching rule without suppressing
  /// auto-color). When the tab is auto-colored with no manual pin, suppresses
  /// auto-color for the tab until it is manually colored, renamed, or matched
  /// by a newly saved rule.
  void clearTabColor({int? tabIndex}) {
    if (_disposed) return;
    final idx = tabIndex ?? activeTabIndex;
    if (idx < 0 || idx >= _tabs.length) return;
    final tab = _tabs[idx];
    if (hasActiveManualTabColor(tab)) {
      tab
        ..colorName = null
        ..customColorArgb = null
        ..latchedAutoColorName = null
        ..latchedAutoColorArgb = null
        ..colorExplicitlyCleared = false;
      _latchAutoColorIfNeeded(tab, forceReevaluate: true);
      _persistWebWorkspaceResumeSnapshot();
      _notifyChromeChanged();
      return;
    }
    final hasAuto =
        !tab.colorExplicitlyCleared && _resolveAutoColor(tab) != null;
    if (!hasAuto &&
        tab.latchedAutoColorName == null &&
        tab.latchedAutoColorArgb == null) {
      if (tab.colorName != null) {
        tab.colorName = null;
        _persistWebWorkspaceResumeSnapshot();
        _notifyChromeChanged();
      }
      return;
    }
    tab
      ..colorName = null
      ..latchedAutoColorName = null
      ..latchedAutoColorArgb = null
      ..colorExplicitlyCleared = true;
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  /// Whether [tab] currently resolves to an active manual color override
  /// (excluding orphaned palette names that have no fallback ARGB).
  bool hasActiveManualTabColor(FtermTabState tab) =>
      tab.customColorArgb != null ||
      (tab.colorName != null &&
          _preferences.tabColorPalette.findByName(tab.colorName!) != null);

  /// Whether [tab]'s resolved color currently comes from an auto-color rule.
  bool isTabAutoColored(FtermTabState tab) =>
      !hasActiveManualTabColor(tab) &&
      !tab.colorExplicitlyCleared &&
      _resolveAutoColor(tab) != null;

  /// Whether [tab]'s current title matches an active [tabAutoColorRules] entry
  /// (ignoring any manual override or clear suppression on [tab]).
  bool hasMatchingAutoColorRule(FtermTabState tab) =>
      _preferences.tabAutoColorMode != .off &&
      _matchesAutoColorRules(tab, _preferences.tabAutoColorRules);

  /// Resolves the effective packed ARGB background color for [tab] (with
  /// [tabColorOpacity] applied), or `null` when [tab] uses the default chrome.
  int? resolveTabColor(FtermTabState tab) {
    final baseArgb = _resolveBaseTabColorArgb(tab);
    if (baseArgb == null) return null;
    return TabColorPalette.applyOpacity(baseArgb, _preferences.tabColorOpacity);
  }

  /// Resolves the unscaled base packed ARGB color for [tab] (before applying
  /// [tabColorOpacity]), or `null` when [tab] uses the default chrome.
  int? resolveBaseTabColor(FtermTabState tab) => _resolveBaseTabColorArgb(tab);

  /// Resolves the active palette/group name for [tab], or `null` if unnamed or
  /// uncolored.
  String? resolveTabColorName(FtermTabState tab) {
    if (tab.colorName case final assigned?) {
      final live = _preferences.tabColorPalette.findByName(assigned);
      if (live != null) return live.name;
      if (tab.customColorArgb != null) return assigned;
    }
    if (tab.customColorArgb != null || tab.colorExplicitlyCleared) return null;
    return _resolveAutoColor(tab)?.colorName;
  }

  int? _resolveBaseTabColorArgb(FtermTabState tab) {
    if (tab.colorName case final assigned?) {
      final live = _preferences.tabColorPalette.findByName(assigned);
      if (live != null) return live.argb;
      if (tab.customColorArgb case final fallback?) return fallback;
    }
    if (tab.customColorArgb case final direct?) return direct;
    if (tab.colorExplicitlyCleared) return null;
    return _resolveAutoColor(tab)?.argb;
  }

  ({String? colorName, int argb})? _resolveAutoColor(FtermTabState tab) {
    final mode = _preferences.tabAutoColorMode;
    if (mode == .off || _preferences.tabAutoColorRules.isEmpty) return null;
    if (mode == .onOpen) {
      if (tab.latchedAutoColorName case final latchedName?) {
        final live = _preferences.tabColorPalette.findByName(latchedName);
        if (live != null) return (colorName: live.name, argb: live.argb);
        if (tab.latchedAutoColorArgb case final fallback?) {
          return (colorName: latchedName, argb: fallback);
        }
      }
      if (tab.latchedAutoColorArgb case final latchedArgb?) {
        return (colorName: null, argb: latchedArgb);
      }
      return null;
    }
    final title = tab.resolveTitle(_panes, editorPanes: _editorPanes);
    return _preferences.tabAutoColorRules.match(
      title,
      palette: _preferences.tabColorPalette,
    );
  }

  void _latchAutoColorIfNeeded(
    FtermTabState tab, {
    bool forceReevaluate = false,
  }) {
    if (_preferences.tabAutoColorMode != .onOpen ||
        _preferences.tabAutoColorRules.isEmpty ||
        tab.colorExplicitlyCleared ||
        hasActiveManualTabColor(tab)) {
      return;
    }
    if (!forceReevaluate &&
        (tab.latchedAutoColorName != null ||
            tab.latchedAutoColorArgb != null)) {
      return;
    }
    final title = tab.resolveTitle(_panes, editorPanes: _editorPanes);
    final match = _preferences.tabAutoColorRules.match(
      title,
      palette: _preferences.tabColorPalette,
    );
    if (match != null) {
      tab
        ..latchedAutoColorName = match.colorName
        ..latchedAutoColorArgb = match.argb;
    } else if (forceReevaluate) {
      tab
        ..latchedAutoColorName = null
        ..latchedAutoColorArgb = null;
    }
  }

  /// Stably clusters tabs sharing the same resolved color group in order of
  /// first appearance, placing uncolored tabs at the end in relative order.
  void groupTabsByColor() {
    if (_disposed || _tabs.length <= 1) return;
    final groupOrder = <String>[];
    final buckets = <String, List<FtermTabState>>{};
    final uncolored = <FtermTabState>[];
    for (final tab in _tabs) {
      final key = _colorGroupKeyFor(tab);
      if (key == null) {
        uncolored.add(tab);
        continue;
      }
      final bucket = buckets[key];
      if (bucket == null) {
        groupOrder.add(key);
        buckets[key] = <FtermTabState>[tab];
      } else {
        bucket.add(tab);
      }
    }
    if (groupOrder.isEmpty) return;
    final reordered = <FtermTabState>[
      for (final key in groupOrder) ...buckets[key]!,
      ...uncolored,
    ];
    if (_sameTabOrder(_tabs, reordered)) return;
    final activeId = activeTab?.tabId;
    _tabs
      ..clear()
      ..addAll(reordered);
    if (activeId != null) {
      final nextActive = _tabs.indexWhere((t) => t.tabId == activeId);
      if (nextActive >= 0) _activeTabIndex = nextActive;
    }
    _persistWebWorkspaceResumeSnapshot();
    _notifyChromeChanged();
  }

  String? _colorGroupKeyFor(FtermTabState tab) {
    final name = resolveTabColorName(tab);
    if (name != null) return 'name:${name.toLowerCase()}';
    final argb = _resolveBaseTabColorArgb(tab);
    if (argb != null) return 'argb:${argb & 0xFFFFFFFF}';
    return null;
  }

  static bool _sameTabOrder(List<FtermTabState> a, List<FtermTabState> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!identical(a[i], b[i])) return false;
    }
    return true;
  }

  /// Ordered tab-title auto-shader rules from user preferences.
  TabAutoShaderRules get tabAutoShaderRules => _preferences.tabAutoShaderRules;

  /// Policy controlling when [tabAutoShaderRules] evaluate against tab/pane
  /// titles (`off`, `onOpen`, or `live`).
  TabAutoMatchMode get tabAutoShaderMode => _preferences.tabAutoShaderMode;

  /// Updates and persists [TabAutoMatchMode] (`off`, `onOpen`, or `live`) for
  /// automatic tab/pane shaders and re-syncs latched per-pane entries.
  void setTabAutoShaderMode(TabAutoMatchMode mode) {
    if (_disposed || mode == _preferences.tabAutoShaderMode) return;
    updatePreferences(_preferences.copyWith(tabAutoShaderMode: mode));
    _syncLatchedAutoShaders();
  }

  /// Updates and persists the ordered [TabAutoShaderRules].
  ///
  /// When [tabAutoShaderMode] is active, open tabs whose resolved title or
  /// split-pane title matches newly added or modified rules — or the tab
  /// identified by [promoteTabId] (when invoked from right-click **Customize
  /// Tab Shaders…**) if it matches [rules] — release any prior manual shader
  /// pin or clear suppression so the saved rule takes effect immediately.
  void updateTabAutoShaderRules(
    TabAutoShaderRules rules, {
    String? promoteTabId,
  }) {
    if (_disposed) return;
    final previous = _preferences.tabAutoShaderRules;
    final rulesChanged = rules != previous;
    if (!rulesChanged && promoteTabId == null) return;
    if (rulesChanged) {
      updatePreferences(_preferences.copyWith(tabAutoShaderRules: rules));
    }
    final tabsReleased = _promoteTabsForUpdatedShaderRules(
      previous: previous,
      next: rules,
      promoteTabId: promoteTabId,
      relatchPromoted: !rulesChanged,
    );
    if (!rulesChanged && !tabsReleased) return;
    if (rulesChanged) {
      _syncLatchedAutoShaders();
    } else {
      _syncAllCliShaderPoliciesIfNeeded();
      _syncActiveShadersIfPassSetChanged();
      _notifyChromeChanged();
    }
    if (tabsReleased) _persistWebWorkspaceResumeSnapshot();
  }

  /// Pins [spec] manually onto [tabIndex] (or [activeTabIndex]), overriding
  /// both auto-shader rules and workspace global chains for every pane in the
  /// tab.
  void setTabShader({int? tabIndex, required TabShaderSpec spec}) {
    if (_disposed) return;
    final idx = tabIndex ?? activeTabIndex;
    if (idx < 0 || idx >= _tabs.length) return;
    final tab = _tabs[idx];
    if (tab.pinnedShader == spec && !tab.shaderExplicitlyCleared) return;
    tab
      ..pinnedShader = spec
      ..shaderExplicitlyCleared = false;
    _afterTabShaderStateChanged(tab: tab, persistResume: true);
  }

  /// Pins a single shader [entry] (built-in preset or custom `.glsl` path)
  /// onto [tabIndex] (or [activeTabIndex]), routing it to background or
  /// foreground via [shaderStageHint].
  void pinSingleTabShader({int? tabIndex, required String entry}) {
    final trimmed = entry.trim();
    if (_disposed || trimmed.isEmpty) return;
    if (trimmed.toLowerCase() == TerminalShaderPreset.none.wireName) {
      disableTabShader(tabIndex: tabIndex);
      return;
    }
    final hint = shaderStageHint(trimmed, TerminalShaderStage.foreground);
    final spec = hint == ShaderStageHint.background
        ? TabShaderSpec(backgroundChain: <String>[trimmed])
        : TabShaderSpec(foregroundChain: <String>[trimmed]);
    if (spec.isNone) return;
    setTabShader(tabIndex: tabIndex, spec: spec);
  }

  /// Pins explicit [TabShaderSpec.none] onto [tabIndex] (or [activeTabIndex])
  /// to disable both auto-shader rules and workspace global shaders for the
  /// tab.
  void disableTabShader({int? tabIndex}) =>
      setTabShader(tabIndex: tabIndex, spec: TabShaderSpec.none);

  /// Clears the active shader override on [tabIndex] (or [activeTabIndex]).
  ///
  /// Uses two-step clear semantics matching `#671`:
  /// 1. When the tab has a manual shader pin (including explicit `None`),
  ///    removes the pin and falls back to any matching auto-shader rule (or
  ///    workspace baseline) without suppressing auto-shaders.
  /// 2. When the tab has no manual pin and is currently auto-shaded, suppresses
  ///    auto-shaders for the tab until it is pinned, renamed, or matched by a
  ///    newly saved rule.
  void clearTabShader({int? tabIndex}) {
    if (_disposed) return;
    final idx = tabIndex ?? activeTabIndex;
    if (idx < 0 || idx >= _tabs.length) return;
    final tab = _tabs[idx];
    if (tab.pinnedShader != null) {
      tab
        ..pinnedShader = null
        ..shaderExplicitlyCleared = false;
      _clearTabLatchedAutoShaders(tab);
      _latchTabPaneAutoShaders(tab, forceReevaluate: true);
      _afterTabShaderStateChanged(tab: tab, persistResume: true);
      return;
    }
    final hasLatched = tab.splitTree.paneIds.any(
      _latchedPaneAutoShaders.containsKey,
    );
    if (!isTabAutoShaded(tab) && !hasLatched) return;
    _clearTabLatchedAutoShaders(tab);
    tab.shaderExplicitlyCleared = true;
    _afterTabShaderStateChanged(tab: tab, persistResume: true);
  }

  /// Whether [tab] currently holds a manual shader pin (including explicit
  /// [TabShaderSpec.none]).
  bool hasActiveManualTabShader(FtermTabState tab) => tab.pinnedShader != null;

  /// Whether any pane in [tab] is currently shaded by an active auto-shader
  /// rule.
  bool isTabAutoShaded(FtermTabState tab) {
    if (tab.pinnedShader != null || tab.shaderExplicitlyCleared) return false;
    for (final paneId in tab.splitTree.paneIds) {
      if (_panes[paneId] case final pane?) {
        if (resolvePaneShaderState(tab, pane).source == .autoRule) return true;
      } else if (_resolveNonTerminalPaneAutoShader(tab, paneId) != null) {
        return true;
      }
    }
    return false;
  }

  /// Whether [tab]'s current title or any split pane's title matches an active
  /// [tabAutoShaderRules] entry (ignoring manual pins or clear suppression).
  bool hasMatchingAutoShaderRule(FtermTabState tab) {
    final rules = _preferences.tabAutoShaderRules;
    if (_preferences.tabAutoShaderMode == .off || rules.isEmpty) return false;
    for (final paneId in tab.splitTree.paneIds) {
      final title = switch (_panes[paneId]) {
        final pane? => _resolvePaneMatchTitle(tab, pane),
        null => _resolveNonTerminalPaneTitle(tab, paneId),
      };
      if (rules.findMatchingRule(title) != null) return true;
    }
    return false;
  }

  /// Compact display label describing [tab]'s effective shader state (e.g.
  /// `None`, `crt_lottes`, `crt_lottes (Auto)`, `Mixed (Auto)`), or `null`
  /// when the tab inherits Workspace Default.
  String? resolveTabShaderLabel(FtermTabState tab) {
    if (tab.pinnedShader case final pinned?) {
      return _formatTabShaderSpecLabel(pinned);
    }
    if (tab.shaderExplicitlyCleared) return null;
    return _resolveSplitAutoShaderLabel(tab);
  }

  String? _resolveSplitAutoShaderLabel(FtermTabState tab) {
    final resolvedSpecs = <TabShaderSpec?>[
      for (final paneId in tab.splitTree.paneIds)
        switch (_panes[paneId]) {
          final pane? => resolvePaneShaderState(tab, pane).spec,
          null => _resolveNonTerminalPaneAutoShader(tab, paneId)?.spec,
        },
    ];
    final firstNonNull = resolvedSpecs.whereType<TabShaderSpec>().firstOrNull;
    if (firstNonNull == null) return null;
    if (!resolvedSpecs.every((spec) => spec == firstNonNull)) {
      return 'Mixed (Auto)';
    }
    return '${_formatTabShaderSpecLabel(firstNonNull)} (Auto)';
  }

  static String _formatTabShaderSpecLabel(TabShaderSpec spec) {
    if (spec.isNone) return 'None';
    final entries = <String>[...spec.backgroundChain, ...spec.foregroundChain];
    final first = _shaderDisplayName(entries.first);
    return entries.length == 1 ? first : '$first +${entries.length - 1}';
  }

  /// Resolves the hybrid shader precedence state for [pane] inside [tab].
  ///
  /// Precedence:
  /// 1. Manual tab pin (`pinned` or `pinnedNone` for [TabShaderSpec.none]).
  /// 2. Explicit clear suppression (`autoSuppressed`).
  /// 3. Active auto-shader rule (`tab.pinnedTitle` when set, else [pane]'s own
  ///    title with per-pane `onOpen` latching).
  /// 4. Workspace default (`workspaceDefault`).
  ({TabShaderSource source, TabShaderSpec? spec, String? matchedPattern})
  resolvePaneShaderState(FtermTabState tab, FtermPaneController pane) {
    if (tab.pinnedShader case final pinned?) {
      return (
        source: pinned.isNone ? .pinnedNone : .pinned,
        spec: pinned,
        matchedPattern: null,
      );
    }
    if (tab.shaderExplicitlyCleared) {
      return (source: .autoSuppressed, spec: null, matchedPattern: null);
    }
    final mode = _preferences.tabAutoShaderMode;
    final rules = _preferences.tabAutoShaderRules;
    if (mode == .off || rules.isEmpty) {
      return (source: .workspaceDefault, spec: null, matchedPattern: null);
    }
    if (mode == .onOpen) {
      final latched = _latchedPaneAutoShaders[pane.paneId];
      if (latched == null) {
        return (source: .workspaceDefault, spec: null, matchedPattern: null);
      }
      return (
        source: .autoRule,
        spec: latched,
        matchedPattern: _latchedPaneAutoShaderPatterns[pane.paneId],
      );
    }
    final rule = rules.findMatchingRule(_resolvePaneMatchTitle(tab, pane));
    if (rule == null) {
      return (source: .workspaceDefault, spec: null, matchedPattern: null);
    }
    return (source: .autoRule, spec: rule.spec, matchedPattern: rule.pattern);
  }

  /// Resolves the user [TerminalShaderConfig] for [pane] inside [tab] (before
  /// composing per-pane CLI full-pane overrides).
  ///
  /// Preserves `enabled: !_shaderGuard.isEmergencyStopped` even when
  /// [TabShaderSpec.none] is pinned so Emergency Stop stays distinguishable
  /// from an intentionally empty shader chain.
  TerminalShaderConfig resolvePaneUserShaderConfig(
    FtermTabState tab,
    FtermPaneController pane,
  ) => _buildUserShaderConfigFromSpec(resolvePaneShaderState(tab, pane).spec);

  /// Resolves the base [TerminalShaderConfig] for non-PTY panes in [tab] such
  /// as `ShaderEditorPane`, preserving `enabled: !_shaderGuard.isEmergencyStopped`
  /// even when [TabShaderSpec.none] is pinned so `solo` preview keeps working.
  ///
  /// When [paneId] is provided, auto-shader rules resolve against that specific
  /// pane rather than [tab]'s focused pane so mixed editor+terminal splits do
  /// not change an editor pane's base shader when a sibling pane gains focus.
  TerminalShaderConfig resolveTabBaseShaderConfig(
    FtermTabState tab, {
    String? paneId,
  }) {
    if (tab.pinnedShader case final pinned?) {
      return _buildUserShaderConfigFromSpec(pinned);
    }
    if (tab.shaderExplicitlyCleared) return _activeShaderConfig;
    final targetPaneId = paneId ?? tab.splitTree.focusedPaneId;
    if (_panes[targetPaneId] case final pane?) {
      return resolvePaneUserShaderConfig(tab, pane);
    }
    final auto = _resolveNonTerminalPaneAutoShader(tab, targetPaneId);
    return _buildUserShaderConfigFromSpec(auto?.spec);
  }

  /// Resolves the active auto-shader [TabShaderSpec] for [paneId] (or [tab]'s
  /// focused pane when omitted), respecting manual pins, explicit clear
  /// suppression, and `onOpen` latches, or `null` when no auto-shader rule
  /// applies.
  TabShaderSpec? resolveTabAutoShaderSpec(FtermTabState tab, {String? paneId}) {
    if (tab.pinnedShader != null || tab.shaderExplicitlyCleared) return null;
    final targetPaneId = paneId ?? tab.splitTree.focusedPaneId;
    if (_panes[targetPaneId] case final pane?) {
      final state = resolvePaneShaderState(tab, pane);
      return state.source == .autoRule ? state.spec : null;
    }
    return _resolveNonTerminalPaneAutoShader(tab, targetPaneId)?.spec;
  }

  TerminalShaderConfig _buildUserShaderConfigFromSpec(TabShaderSpec? spec) {
    if (spec == null) return _activeShaderConfig;
    final bgPasses = _buildPassSpecs(
      spec.backgroundChain,
      TerminalShaderStage.background,
    );
    final fgPasses = _buildPassSpecs(
      spec.foregroundChain,
      TerminalShaderStage.foreground,
    );
    final opacity =
        spec.backgroundOpacity ??
        (bgPasses.isNotEmpty && backgroundOpacity >= 1.0
            ? autoRevealBackgroundOpacity
            : backgroundOpacity);
    return TerminalShaderConfig(
      backgroundPasses: bgPasses,
      foregroundPasses: fgPasses,
      animationMode: shaderAnimationMode,
      backgroundOpacity: opacity,
      backgroundImage: _shaderController.wallpaperImage,
      enabled: !_shaderGuard.isEmergencyStopped,
    );
  }

  String _resolveNonTerminalPaneTitle(FtermTabState tab, String paneId) {
    final pinned = tab.pinnedTitle;
    if (pinned != null && pinned.isNotEmpty) return pinned;
    if (_editorPanes[paneId] case final editor?) {
      return editor.isDirty ? '${editor.shaderName}*' : editor.shaderName;
    }
    return tab.resolveTitle(_panes, editorPanes: _editorPanes);
  }

  ({TabShaderSpec spec, String? matchedPattern})?
  _resolveNonTerminalPaneAutoShader(FtermTabState tab, String paneId) {
    final mode = _preferences.tabAutoShaderMode;
    final rules = _preferences.tabAutoShaderRules;
    if (mode == .off || rules.isEmpty) return null;
    if (mode == .onOpen) {
      final latched = _latchedPaneAutoShaders[paneId];
      if (latched == null) return null;
      return (
        spec: latched,
        matchedPattern: _latchedPaneAutoShaderPatterns[paneId],
      );
    }
    final title = _resolveNonTerminalPaneTitle(tab, paneId);
    final rule = rules.findMatchingRule(title);
    if (rule == null) return null;
    return (spec: rule.spec, matchedPattern: rule.pattern);
  }

  ({TabShaderSpec spec, String? matchedPattern})?
  _resolveNonTerminalTabAutoShader(FtermTabState tab) =>
      _resolveNonTerminalPaneAutoShader(tab, tab.splitTree.focusedPaneId);

  static String _resolvePaneMatchTitle(
    FtermTabState tab,
    FtermPaneController pane,
  ) {
    final pinned = tab.pinnedTitle;
    if (pinned != null && pinned.isNotEmpty) return pinned;
    return FtermTabState.resolvePaneTitle(pane);
  }

  bool _promoteTabsForUpdatedShaderRules({
    required TabAutoShaderRules previous,
    required TabAutoShaderRules next,
    String? promoteTabId,
    required bool relatchPromoted,
  }) {
    if (_preferences.tabAutoShaderMode == .off || next.isEmpty) return false;
    final changedPatterns =
        TitlePatternMatcher.addedOrChangedPatterns<TabShaderSpec>(
          previous: [
            for (final rule in previous.rules)
              (pattern: rule.pattern, value: rule.spec),
          ],
          next: [
            for (final rule in next.rules)
              (pattern: rule.pattern, value: rule.spec),
          ],
        );
    var released = false;
    for (final tab in _tabs) {
      if (!hasActiveManualTabShader(tab) && !tab.shaderExplicitlyCleared) {
        continue;
      }
      if (!_shouldPromoteTabForShaderRules(
        tab: tab,
        previous: previous,
        next: next,
        changedPatterns: changedPatterns,
        isPromotedTab: promoteTabId != null && tab.tabId == promoteTabId,
      )) {
        continue;
      }
      tab
        ..pinnedShader = null
        ..shaderExplicitlyCleared = false;
      _clearTabLatchedAutoShaders(tab);
      if (relatchPromoted) {
        _latchTabPaneAutoShaders(tab, forceReevaluate: true);
      }
      released = true;
    }
    return released;
  }

  bool _shouldPromoteTabForShaderRules({
    required FtermTabState tab,
    required TabAutoShaderRules previous,
    required TabAutoShaderRules next,
    required Set<String> changedPatterns,
    required bool isPromotedTab,
  }) {
    for (final paneId in tab.splitTree.paneIds) {
      final title = switch (_panes[paneId]) {
        final pane? => _resolvePaneMatchTitle(tab, pane),
        null => _resolveNonTerminalPaneTitle(tab, paneId),
      };
      if (_shouldPromoteTitleForShaderRules(
        title: title,
        previous: previous,
        next: next,
        changedPatterns: changedPatterns,
        isPromotedTab: isPromotedTab && paneId == tab.splitTree.focusedPaneId,
      )) {
        return true;
      }
    }
    return false;
  }

  static bool _shouldPromoteTitleForShaderRules({
    required String title,
    required TabAutoShaderRules previous,
    required TabAutoShaderRules next,
    required Set<String> changedPatterns,
    required bool isPromotedTab,
  }) {
    final winningRule = next.findMatchingRule(title);
    if (winningRule == null) return false;
    final previousWinningLower = previous
        .findMatchingRule(title)
        ?.pattern
        .toLowerCase();
    return TitlePatternMatcher.shouldPromoteForRuleUpdate(
      winningPatternLower: winningRule.pattern.toLowerCase(),
      changedPatterns: changedPatterns,
      isPromotedTab: isPromotedTab,
      previousWinningPatternLower: previousWinningLower,
    );
  }

  void _reconcileTabShaderAfterRename(FtermTabState tab) {
    final hadSuppression = tab.shaderExplicitlyCleared;
    final hadPin = tab.pinnedShader != null;
    final hadLatches = tab.splitTree.paneIds.any(
      _latchedPaneAutoShaders.containsKey,
    );
    tab.shaderExplicitlyCleared = false;
    if (_preferences.tabAutoShaderMode != .off &&
        hasMatchingAutoShaderRule(tab)) {
      tab.pinnedShader = null;
    }
    _clearTabLatchedAutoShaders(tab);
    final latched = _latchTabPaneAutoShaders(tab, forceReevaluate: true);
    final hasAutoRules =
        _preferences.tabAutoShaderMode != .off &&
        _preferences.tabAutoShaderRules.isNotEmpty;
    if (hadSuppression || hadPin || hadLatches || latched || hasAutoRules) {
      _syncCliShaderPoliciesForTabIfNeeded(tab);
      _syncActiveShadersIfPassSetChanged();
    }
  }

  void _reconcilePaneShaderAfterTitleChanged(
    FtermTabState tab,
    FtermPaneController pane,
  ) {
    final mode = _preferences.tabAutoShaderMode;
    if (mode == .off ||
        _preferences.tabAutoShaderRules.isEmpty ||
        tab.shaderExplicitlyCleared ||
        tab.pinnedShader != null) {
      return;
    }
    if (mode == .onOpen && !_latchPaneAutoShaderIfNeeded(tab, pane)) return;
    final nextHasUserShaders = _paneHasUserFullPaneShaders(tab, pane);
    if (pane.cliShaderState.userHasFullPaneShaders != nextHasUserShaders) {
      _syncCliShaderPolicyForPane(pane, tab: tab);
    }
    _syncActiveShadersIfPassSetChanged();
  }

  void _attachNewPaneAutoShader(FtermTabState tab, FtermPaneController pane) {
    _latchPaneAutoShaderIfNeeded(tab, pane);
    final nextHasUserShaders = _paneHasUserFullPaneShaders(tab, pane);
    if (pane.cliShaderState.userHasFullPaneShaders != nextHasUserShaders) {
      _syncCliShaderPolicyForPane(pane, tab: tab);
    }
    _syncActiveShadersIfPassSetChanged();
  }

  void _afterTabShaderStateChanged({
    required FtermTabState tab,
    required bool persistResume,
  }) {
    _syncCliShaderPoliciesForTabIfNeeded(tab);
    _syncActiveShadersIfPassSetChanged();
    if (persistResume) {
      _persistWebWorkspaceResumeSnapshot();
    }
    _notifyChromeChanged();
  }

  void _relatchAllPaneAutoShaders() {
    _latchedPaneAutoShaders.clear();
    _latchedPaneAutoShaderPatterns.clear();
    if (_preferences.tabAutoShaderMode == .onOpen) {
      for (final tab in _tabs) {
        _latchTabPaneAutoShaders(tab, forceReevaluate: true);
      }
    }
  }

  void _syncLatchedAutoShaders() {
    _relatchAllPaneAutoShaders();
    _syncAllCliShaderPoliciesIfNeeded();
    _syncActiveShadersIfPassSetChanged();
    _notifyChromeChanged();
  }

  void _clearTabLatchedAutoShaders(FtermTabState tab) {
    for (final paneId in tab.splitTree.paneIds) {
      _latchedPaneAutoShaders.remove(paneId);
      _latchedPaneAutoShaderPatterns.remove(paneId);
    }
  }

  bool _latchTabPaneAutoShaders(
    FtermTabState tab, {
    bool forceReevaluate = false,
  }) {
    var changed = false;
    for (final paneId in tab.splitTree.paneIds) {
      final pane = _panes[paneId];
      final latched = pane != null
          ? _latchPaneAutoShaderIfNeeded(
              tab,
              pane,
              forceReevaluate: forceReevaluate,
            )
          : _latchPaneIdAutoShaderIfNeeded(
              tab: tab,
              paneId: paneId,
              title: _resolveNonTerminalPaneTitle(tab, paneId),
              forceReevaluate: forceReevaluate,
            );
      if (latched) changed = true;
    }
    return changed;
  }

  bool _latchPaneAutoShaderIfNeeded(
    FtermTabState tab,
    FtermPaneController pane, {
    bool forceReevaluate = false,
  }) => _latchPaneIdAutoShaderIfNeeded(
    tab: tab,
    paneId: pane.paneId,
    title: _resolvePaneMatchTitle(tab, pane),
    forceReevaluate: forceReevaluate,
  );

  bool _latchEditorTabAutoShaderIfNeeded(
    FtermTabState tab, {
    bool forceReevaluate = false,
  }) => _latchPaneIdAutoShaderIfNeeded(
    tab: tab,
    paneId: tab.splitTree.focusedPaneId,
    title: _resolveNonTerminalPaneTitle(tab, tab.splitTree.focusedPaneId),
    forceReevaluate: forceReevaluate,
  );

  bool _latchPaneIdAutoShaderIfNeeded({
    required FtermTabState tab,
    required String paneId,
    required String title,
    required bool forceReevaluate,
  }) {
    if (_preferences.tabAutoShaderMode != .onOpen ||
        _preferences.tabAutoShaderRules.isEmpty ||
        tab.shaderExplicitlyCleared ||
        tab.pinnedShader != null) {
      return false;
    }
    if (!forceReevaluate && _latchedPaneAutoShaders.containsKey(paneId)) {
      return false;
    }
    final rule = _preferences.tabAutoShaderRules.findMatchingRule(title);
    if (rule != null) {
      final changed =
          _latchedPaneAutoShaders[paneId] != rule.spec ||
          _latchedPaneAutoShaderPatterns[paneId] != rule.pattern;
      _latchedPaneAutoShaders[paneId] = rule.spec;
      _latchedPaneAutoShaderPatterns[paneId] = rule.pattern;
      return changed;
    }
    if (forceReevaluate) {
      final removed = _latchedPaneAutoShaders.remove(paneId) != null;
      _latchedPaneAutoShaderPatterns.remove(paneId);
      return removed;
    }
    return false;
  }

  /// Toggles live relay sharing for [paneId] (or focused pane).
  ///
  /// Returns `true` when share state changed cleanly, or `false` if sharing is
  /// unavailable or awaiting relay credentials.
  Future<bool> togglePaneShare({
    String? paneId,
    RelayConnectionId? connectionId,
    Uri? serverUri,
    String? casterToken,
    CasterTransportOpener? channelOpener,
  }) async {
    if (_disposed) return false;
    final targetId = paneId ?? activeTab?.splitTree.focusedPaneId;
    if (targetId == null || !_togglingSharePaneIds.add(targetId)) return false;
    try {
      final pane = _panes[targetId];
      final host = pane?.localHost;
      if (pane == null || host == null) return false;

      final shareState = host.shareSnapshot.state;
      if (shareState == .connecting || shareState == .live) {
        await _stopShareForPane(pane);
        _notifyChromeChanged();
        return true;
      }
      if (shareState == .error) {
        final preStopGlobalEpoch = _globalDisconnectEpoch;
        final priorConnId = pane.shareConnectionId;
        final preStopConnEpoch = priorConnId == null
            ? null
            : relayManager.disconnectEpochFor(priorConnId);
        await _stopShareForPane(pane);
        final connEpochChanged =
            priorConnId != null &&
            relayManager.disconnectEpochFor(priorConnId) != preStopConnEpoch;
        if (_disposed ||
            _globalDisconnectEpoch != preStopGlobalEpoch ||
            connEpochChanged) {
          return false;
        }
      }

      final target = _tryResolveShareDestination(
        targetPaneId: targetId,
        explicitConnectionId: connectionId,
        explicitServerUri: serverUri,
        explicitCasterToken: casterToken,
        channelOpener: channelOpener,
      );
      if (target == null) return false;

      final tabTitle = _resolveShareTitle(targetId, pane);
      return await _startShareForPane(
        pane: pane,
        host: host,
        connectionId: target.connectionId,
        serverUri: target.serverUri,
        casterToken: target.casterToken,
        iapTokenProvider: target.iapTokenProvider,
        tlsCaPath: target.tlsCaPath,
        title: tabTitle,
        disconnectEpoch: target.connectionId == null
            ? 0
            : relayManager.disconnectEpochFor(target.connectionId!),
        globalDisconnectEpoch: _globalDisconnectEpoch,
        channelOpener: channelOpener,
      );
    } finally {
      _togglingSharePaneIds.remove(targetId);
    }
  }

  ({
    RelayConnectionId? connectionId,
    Uri serverUri,
    String casterToken,
    IapTokenProvider? iapTokenProvider,
    String? tlsCaPath,
  })?
  _validateShareDestination({
    required RelayConnectionId? connectionId,
    required Uri serverUri,
    required String casterToken,
    required IapTokenProvider? iapTokenProvider,
    required String? tlsCaPath,
    required CasterTransportOpener? channelOpener,
  }) {
    if (_requiresCasterTokenPrompt(
      channelOpener: channelOpener,
      resolvedToken: casterToken,
      serverUri: serverUri,
    )) {
      _setStatusBanner('Configure relay caster token before sharing.');
      setOverlay(.connect);
      return null;
    }
    return (
      connectionId: connectionId,
      serverUri: serverUri,
      casterToken: casterToken,
      iapTokenProvider: iapTokenProvider,
      tlsCaPath: tlsCaPath,
    );
  }

  ({
    RelayConnectionId? connectionId,
    Uri serverUri,
    String casterToken,
    IapTokenProvider? iapTokenProvider,
    String? tlsCaPath,
  })?
  _tryResolveShareDestination({
    required String targetPaneId,
    required RelayConnectionId? explicitConnectionId,
    required Uri? explicitServerUri,
    required String? explicitCasterToken,
    required CasterTransportOpener? channelOpener,
  }) {
    try {
      return _resolveShareDestination(
        targetPaneId: targetPaneId,
        explicitConnectionId: explicitConnectionId,
        explicitServerUri: explicitServerUri,
        explicitCasterToken: explicitCasterToken,
        channelOpener: channelOpener,
      );
    } on Object catch (error) {
      if (!_disposed) {
        _setStatusBanner('Share failed: $error');
      }
      return null;
    }
  }

  ({
    RelayConnectionId? connectionId,
    Uri serverUri,
    String casterToken,
    IapTokenProvider? iapTokenProvider,
    String? tlsCaPath,
  })?
  _resolveShareDestination({
    required String targetPaneId,
    required RelayConnectionId? explicitConnectionId,
    required Uri? explicitServerUri,
    required String? explicitCasterToken,
    required CasterTransportOpener? channelOpener,
  }) {
    if (explicitServerUri != null) {
      final connId = explicitConnectionId ?? relayManager.primaryConnectionId;
      final profile = connId == null
          ? _primaryConnectionSnapshot?.profile
          : relayManager.connectionById(connId)?.profile;
      final tlsCa = profile?.tlsCaPath ?? launchConfig.tlsCaPath.trim();
      return _validateShareDestination(
        connectionId: connId,
        serverUri: explicitServerUri,
        casterToken:
            explicitCasterToken ??
            profile?.casterToken ??
            launchConfig.casterToken,
        iapTokenProvider: resolveIapTokenProviderFor(
          explicitServerUri,
          connectionId: connId,
        ),
        tlsCaPath: explicitServerUri.scheme == 'wss' && tlsCa.isNotEmpty
            ? tlsCa
            : null,
        channelOpener: channelOpener,
      );
    }

    final chosenId = _selectShareConnectionId(
      targetPaneId: targetPaneId,
      explicitConnectionId: explicitConnectionId,
    );
    if (chosenId == null &&
        explicitConnectionId == null &&
        _pendingShareTargetPaneId == targetPaneId) {
      return null;
    }
    if (chosenId != null) {
      final shareCfg = relayManager.shareConfigFor(chosenId);
      if (shareCfg != null) {
        return _validateShareDestination(
          connectionId: chosenId,
          serverUri: shareCfg.casterServerUri,
          casterToken: explicitCasterToken ?? shareCfg.casterToken,
          iapTokenProvider: shareCfg.iapTokenProvider,
          tlsCaPath: shareCfg.tlsCaPath,
          channelOpener: channelOpener,
        );
      }
      if (explicitConnectionId != null) return null;
    }

    final fallbackUri = CastLaunchConfig.deriveCasterServerUri(activeRelayUri);
    final primaryProfile = _primaryConnectionSnapshot?.profile;
    final fallbackTlsCa =
        primaryProfile?.tlsCaPath ?? launchConfig.tlsCaPath.trim();
    return _validateShareDestination(
      connectionId: chosenId,
      serverUri: fallbackUri,
      casterToken:
          explicitCasterToken ??
          primaryProfile?.casterToken ??
          launchConfig.casterToken,
      iapTokenProvider: resolveIapTokenProviderFor(fallbackUri),
      tlsCaPath: fallbackUri.scheme == 'wss' && fallbackTlsCa.isNotEmpty
          ? fallbackTlsCa
          : null,
      channelOpener: channelOpener,
    );
  }

  RelayConnectionId? _selectShareConnectionId({
    required String targetPaneId,
    required RelayConnectionId? explicitConnectionId,
  }) {
    if (explicitConnectionId != null) return explicitConnectionId;
    switch (relayManager.resolveShareTarget()) {
      case ShareTargetResolved(:final connectionId):
        return connectionId;
      case ShareTargetAmbiguous(:final candidates):
        _pendingShareTargetPaneId = targetPaneId;
        _pendingShareTargetCandidates = candidates;
        _notifyChromeChanged();
        return null;
      case ShareTargetUnavailable():
        return relayManager.primaryConnectionId;
    }
  }

  Future<bool> _startShareForPane({
    required FtermPaneController pane,
    required LocalPaneHost host,
    required RelayConnectionId? connectionId,
    required Uri serverUri,
    required String casterToken,
    required IapTokenProvider? iapTokenProvider,
    required String? tlsCaPath,
    required String title,
    required int disconnectEpoch,
    required int globalDisconnectEpoch,
    required CasterTransportOpener? channelOpener,
  }) async {
    if (host case final TlsShareConfigurablePaneHost tlsHost) {
      tlsHost.setShareTlsCaPath(tlsCaPath);
    }
    try {
      pane.shareConnectionId = connectionId;
      await host.startShare(
        serverUri: serverUri,
        casterToken: casterToken,
        title: title,
        iapTokenProvider: iapTokenProvider,
        channelOpener: channelOpener,
      );
      final epochChanged =
          globalDisconnectEpoch != _globalDisconnectEpoch ||
          (connectionId != null &&
              disconnectEpoch != relayManager.disconnectEpochFor(connectionId));
      if (_disposed || epochChanged) {
        if (!_disposed && host.shareSnapshot.state != .unshared) {
          await _stopShareForPane(pane);
        }
        return false;
      }
      if (host.shareSnapshot.state == .unshared) {
        pane.shareConnectionId = null;
        return false;
      }
      _syncOwnedShareSessions();
      _notifyChromeChanged();
      return true;
    } on Object catch (error) {
      pane.shareConnectionId = null;
      final epochMatches =
          globalDisconnectEpoch == _globalDisconnectEpoch &&
          (connectionId == null ||
              disconnectEpoch == relayManager.disconnectEpochFor(connectionId));
      if (!_disposed && epochMatches) {
        _setStatusBanner('Share failed: $error');
      }
      return false;
    }
  }

  Future<void> _stopShareForPane(FtermPaneController pane) async {
    final host = pane.localHost;
    pane.shareConnectionId = null;
    if (host != null) {
      await host.stopShare();
    }
    _syncOwnedShareSessions();
  }

  static bool _requiresCasterTokenPrompt({
    required CasterTransportOpener? channelOpener,
    required String resolvedToken,
    required Uri serverUri,
  }) =>
      channelOpener == null &&
      resolvedToken.isEmpty &&
      !serverUri.host.isLoopbackHost;

  String _resolveShareTitle(String paneId, FtermPaneController pane) {
    final tabIdx = _findTabIndexContainingPane(paneId);
    if (tabIdx >= 0) {
      return _tabs[tabIdx].resolveTitle(_panes, editorPanes: _editorPanes);
    }
    return pane.shellTitle.isNotEmpty ? pane.shellTitle : 'fterm';
  }

  /// Arms or disarms the `Ctrl+\` leader chord indicator.
  void setLeaderArmed(bool armed) {
    if (_leaderArmed == armed) return;
    _leaderArmed = armed;
    _notifyChromeChanged();
  }

  /// Opens or dismisses a workspace modal overlay.
  void setOverlay(FtermOverlay overlay) => _setOverlay(overlay);

  /// Last sidebar section selected in [FtermOverlay.settings] during this
  /// session (defaults to [FtermSettingsSection.interface]).
  FtermSettingsSection get lastSettingsSection =>
      _overlayMachine.lastSettingsSection;

  /// Records [section] as the last visited Settings sidebar section for this
  /// session so reopening Settings restores the user's place.
  void rememberSettingsSection(FtermSettingsSection section) {
    _overlayMachine.rememberSettingsSection(section);
  }

  /// Opens [FtermOverlay.settings] focused on [initialSection], optional
  /// [initialPanelId], optional [initialAutoColorTitle] /
  /// [initialAutoColorTabId] (to open the Auto-Color Rule modal pre-populated
  /// with a tab's current title), and optional [initialAutoShaderTitle] /
  /// [initialAutoShaderTabId] (to open the Auto-Shader Rule modal pre-populated
  /// with a tab's current title).
  void openSettingsOverlay({
    FtermSettingsSection initialSection = FtermSettingsSection.interface,
    String? initialPanelId,
    String? initialAutoColorTitle,
    String? initialAutoColorTabId,
    String? initialAutoShaderTitle,
    String? initialAutoShaderTabId,
  }) {
    if (_overlayMachine.openSettings(
      initialSection: initialSection,
      initialPanelId: initialPanelId,
      initialAutoColorTitle: initialAutoColorTitle,
      initialAutoColorTabId: initialAutoColorTabId,
      initialAutoShaderTitle: initialAutoShaderTitle,
      initialAutoShaderTabId: initialAutoShaderTabId,
    )) {
      _notifyChromeChanged();
    }
  }

  /// Currently active (or most recently selected) Settings sidebar section.
  FtermSettingsSection get activeSettingsSection =>
      _overlayMachine.lastSettingsSection;

  /// Returns and clears the most recent section requested via
  /// [openSettingsOverlay], or `null` if none is pending.
  FtermSettingsSection? consumeRequestedSettingsSection() =>
      _overlayMachine.consumeRequestedSettingsSection();

  /// Returns and clears the most recent panel ID requested via
  /// [openSettingsOverlay], or `null` if none is pending.
  String? consumeRequestedSettingsPanelId() =>
      _overlayMachine.consumeRequestedSettingsPanelId();

  /// Returns and clears the pending tab title requested via
  /// [openSettingsOverlay] to open the Auto-Color Rule modal, or `null`.
  String? consumeRequestedAutoColorTitle() =>
      _overlayMachine.consumeRequestedAutoColorTitle();

  /// Returns and clears the pending tab ID requested via
  /// [openSettingsOverlay] to open the Auto-Color Rule modal, or `null`.
  String? consumeRequestedAutoColorTabId() =>
      _overlayMachine.consumeRequestedAutoColorTabId();

  /// Returns and clears the pending tab title requested via
  /// [openSettingsOverlay] to open the Auto-Shader Rule modal, or `null`.
  String? consumeRequestedAutoShaderTitle() =>
      _overlayMachine.consumeRequestedAutoShaderTitle();

  /// Returns and clears the pending tab ID requested via
  /// [openSettingsOverlay] to open the Auto-Shader Rule modal, or `null`.
  String? consumeRequestedAutoShaderTabId() =>
      _overlayMachine.consumeRequestedAutoShaderTabId();

  /// Session-only recently executed Command Palette command IDs, newest first
  /// (capped at 20 entries).
  List<String> get recentCommandIds => _overlayMachine.recentCommandIds;

  /// Records [commandId] at the front of the session-only MRU list.
  void recordRecentCommand(String commandId) {
    _overlayMachine.recordRecentCommand(commandId);
  }

  /// Opens [FtermOverlay.commandPalette] pre-filled with [initialInput], or
  /// updates the requested input when already visible.
  void openCommandPalette({String initialInput = '>'}) {
    if (_overlayMachine.openCommandPalette(initialInput: initialInput)) {
      _notifyChromeChanged();
    }
  }

  /// Returns and clears the most recent initial input requested via
  /// [openCommandPalette], or `null` if none is pending.
  String? consumeRequestedCommandPaletteInput() =>
      _overlayMachine.consumeRequestedCommandPaletteInput();

  /// Captures the focused pane scrollback offset or shader editor navigation
  /// snapshot so uncommitted Command Palette previews can roll back cleanly.
  void captureCommandPalettePreviewSnapshot() {
    if (_disposed || _commandPalettePreviewSnapshot != null) return;
    final pane = focusedPane;
    final editor = focusedEditorPane;
    _commandPalettePreviewSnapshot = (
      paneId: pane?.paneId,
      scrollOffsetLines: pane?.scrollOffsetLines,
      editorPaneId: editor?.paneId,
      editorNavigation: editor?.controller.captureNavigationSnapshot(),
    );
  }

  /// Commits the current Command Palette preview by discarding the rollback
  /// snapshot and clearing transient terminal search highlights.
  void commitCommandPalettePreview() {
    _overlayMachine.commitCommandPalettePreview();
  }

  /// Rolls back any uncommitted Command Palette preview (scrollback offset or
  /// shader editor navigation snapshot) and clears transient search highlights.
  void rollbackCommandPalettePreview() {
    _overlayMachine.rollbackCommandPalettePreview();
  }

  void _onCommitCommandPalettePreview() {
    _commandPalettePreviewSnapshot = null;
    rollbackThemePreview();
    _clearAllPaneSearchHighlights();
  }

  void _clearAllPaneSearchHighlights() {
    for (final pane in _panes.values) {
      pane.setSearchHighlights(const <TerminalSearchHighlight>[]);
    }
  }

  /// Temporarily previews [theme] across all panes, shader editors, and chrome
  /// without persisting settings or emitting DEC `2031` host color-scheme
  /// notifications.
  void previewTheme(tui.TerminalColorTheme theme) {
    if (_disposed) return;
    if (!_hasThemePreview) {
      _previewBaseBrightness = _colorResolver.theme.brightness;
    }
    _hasThemePreview = true;
    final settings = _workspaceSettings.themeSettings;
    final previewResolver = TerminalColorResolver(
      theme: theme.withOverrides(settings.customOverrides),
      settings: settings,
    );
    _applyColorResolverInstance(previewResolver, notifyHostColorScheme: false);
    _notifyChromeChanged();
  }

  /// Restores the persisted theme if a transient preview from [previewTheme]
  /// is currently active.
  ///
  /// Suppresses DEC `2031` host color-scheme notifications unless the persisted
  /// theme's brightness changed while previewing (for example via an OS
  /// brightness flip in `system` mode).
  void rollbackThemePreview() {
    if (_disposed || !_hasThemePreview) return;
    _hasThemePreview = false;
    final baseBrightness = _previewBaseBrightness;
    _previewBaseBrightness = null;
    final persistedResolver = _buildColorResolver(
      _workspaceSettings.themeSettings,
      _platformBrightness,
      preferences: _preferences,
      catalog: themeCatalog,
    );
    _applyColorResolverInstance(
      persistedResolver,
      notifyHostColorScheme:
          baseBrightness != null &&
          persistedResolver.theme.brightness != baseBrightness,
    );
    _notifyChromeChanged();
  }

  void _rollbackCommandPalettePreview() {
    final snapshot = _commandPalettePreviewSnapshot;
    _commandPalettePreviewSnapshot = null;
    _clearAllPaneSearchHighlights();
    rollbackThemePreview();
    if (snapshot == null) return;
    if (snapshot.paneId case final paneId?) {
      if (snapshot.scrollOffsetLines case final offset?) {
        _panes[paneId]?.setScrollOffsetLines(offset);
      }
    }
    if (snapshot.editorPaneId case final editorPaneId?) {
      if (snapshot.editorNavigation case final nav?) {
        _editorPanes[editorPaneId]?.controller.restoreNavigationSnapshot(nav);
      }
    }
  }

  void _setOverlay(FtermOverlay overlay) {
    if (_overlayMachine.open(overlay)) {
      _notifyChromeChanged();
    }
  }

  /// Builds an allowlisted, opt-in diagnostic summary of workspace state for
  /// GitHub issue reports (never includes URLs, hostnames, tokens, paths, or
  /// terminal contents).
  FtermWorkspaceDiagnosticSummary buildDiagnosticSummary({
    required bool isWeb,
  }) {
    final focused = focusedPane;
    final hasRemoteOrSharedPane = _panes.values.any(
      (pane) =>
          !pane.isLocal || pane.shareSnapshot.state != LocalShareState.unshared,
    );
    final usesRelay =
        isWeb ||
        hasRemoteOrSharedPane ||
        connectionState != ClientConnectionState.unconnected;
    return FtermWorkspaceDiagnosticSummary(
      tabCount: _tabs.length,
      paneCount: activeSplitTree?.paneCount ?? 0,
      focusedPaneKind: focused != null
          ? (focused.isLocal ? 'local shell' : 'remote session (via relay)')
          : (focusedEditorPane != null ? 'shader editor' : 'none'),
      usesRelay: usesRelay,
      activePtySize: focused == null
          ? null
          : '${focused.activePtySize.$1}x${focused.activePtySize.$2}',
      themeId: activeTerminalTheme.id,
      appearanceMode: _workspaceSettings.themeSettings.appearanceMode.name,
      fontSize: effectiveFontSize,
      dockPosition: _workspaceSettings.dockPosition.name,
      connectionState: connectionState.name,
      audioInitialized: audioController.isInitialized,
      isWeb: isWeb,
      updateStatus: isWeb ? null : updateViewModel.status.name,
    );
  }

  /// Dismisses the transient banner and active modal overlay.
  void dismissOverlay() {
    if (_disposed) return;
    _statusBanner = null;
    _overlayMachine.dismiss();
    _notifyChromeChanged();
  }

  /// Cancels any active or staged file upload, clears pending files, and closes the overlay.
  void cancelFileUpload() {
    if (_disposed) return;
    _overlayMachine.cancelFileUpload();
    _notifyChromeChanged();
  }

  /// Stages dropped files onto the active remote pane and opens [FtermOverlay.fileUpload].
  void stageDroppedFiles(List<DroppedFileSource> files) {
    if (_disposed || files.isEmpty) return;
    final target = focusedPane?.remoteSessionRef;
    if (target == null) {
      _setStatusBanner('Drop uploads target remote shared panes.');
      return;
    }
    if (_overlayMachine.stageFileUpload(sessionRef: target, files: files)) {
      _notifyChromeChanged();
    }
  }

  /// Uploads staged [pendingUploadFiles] to the remote session pinned at drop time.
  Future<bool> confirmFileUpload() async {
    final sessionRef = _overlayMachine.stagedUploadSessionRef;
    final files = _overlayMachine.pendingUploadFiles;
    if (sessionRef == null || files.isEmpty) return false;
    final ok = await relayManager.uploadFiles(sessionRef, files);
    if (ok && !_disposed) {
      _overlayMachine.clearStagedUploadFiles();
      _overlayMachine.open(FtermOverlay.none);
      _notifyChromeChanged();
    }
    return ok;
  }

  /// Cycles dock mode `top` -> `left` -> `hidden` -> `top`.
  void cycleDockPosition() {
    final next = switch (_workspaceSettings.dockPosition) {
      DockPosition.top => DockPosition.left,
      DockPosition.left => DockPosition.hidden,
      DockPosition.hidden => DockPosition.top,
    };
    setDockPosition(next);
  }

  /// Updates and persists dock position.
  void setDockPosition(DockPosition position) => updateWorkspaceSettings(
    _workspaceSettings.copyWith(dockPosition: position),
  );

  /// Updates and persists copy-on-select setting.
  void setCopyOnSelect(bool enabled) => updateWorkspaceSettings(
    _workspaceSettings.copyWith(copyOnSelect: enabled),
  );

  /// Updates and persists inbound remote `OSC 52` clipboard policy.
  void setOsc52Policy(Osc52ClipboardPolicy policy) =>
      updateWorkspaceSettings(_workspaceSettings.copyWith(osc52Policy: policy));

  /// Updates and persists F12 shortcut capture setting.
  void setF12ShortcutsEnabled(bool enabled) => updateWorkspaceSettings(
    _workspaceSettings.copyWith(f12ShortcutsEnabled: enabled),
  );

  /// Updates and persists active theme settings.
  void setThemeSettings(TerminalThemeSettings nextThemeSettings) =>
      updateWorkspaceSettings(
        _workspaceSettings.copyWith(themeSettings: nextThemeSettings),
      );

  /// Updates and persists the preferred Settings theme picker sort mode.
  void setThemeSortMode(ThemeSortMode mode) {
    if (_disposed || _preferences.themeSortMode == mode) return;
    updatePreferences(_preferences.copyWith(themeSortMode: mode));
  }

  /// Selects [themeId] (and optional un-overridden base [theme], e.g.
  /// `ThemeCatalogEntry.theme`) for brightness [slot], optionally updating
  /// [appearanceMode] and synchronizing the cached startup snapshot in
  /// [FtermPreferences].
  void selectThemeForSlot({
    required tui.TerminalBrightness slot,
    required String themeId,
    tui.TerminalColorTheme? theme,
    ThemeAppearanceMode? appearanceMode,
  }) {
    if (_disposed) return;
    _hasThemePreview = false;
    _previewBaseBrightness = null;
    final canonicalId = canonicalizeThemeId(themeId);
    final current = _workspaceSettings.themeSettings;
    final nextThemeSettings = current.copyWith(
      appearanceMode: appearanceMode ?? current.appearanceMode,
      darkThemeId: slot == .dark ? canonicalId : null,
      lightThemeId: slot == .light ? canonicalId : null,
    );
    final cacheableTheme =
        theme != null &&
            theme.id == canonicalId &&
            !ThemeCatalogController.isCoreBuiltInId(canonicalId)
        ? theme
        : null;
    final prevPreferences = _preferences;
    if (cacheableTheme != null) {
      _preferences = slot == .dark
          ? _preferences.copyWith(cachedDarkTheme: cacheableTheme)
          : _preferences.copyWith(cachedLightTheme: cacheableTheme);
    }
    final nextSettings = _workspaceSettings.copyWith(
      themeSettings: nextThemeSettings,
    );
    if (nextSettings == _workspaceSettings) {
      final synced = _syncCachedThemeSnapshots(persist: true);
      if (!synced && _preferences != prevPreferences) {
        _settingsSaver.savePreferences(_preferences);
      }
      _applyColorResolver();
      _scheduleThemeCatalogLoadIfNeeded();
      _notifyChromeChanged();
      return;
    }
    final preUpdatePrefs = _preferences;
    updateWorkspaceSettings(nextSettings);
    if (_preferences == preUpdatePrefs && _preferences != prevPreferences) {
      _settingsSaver.savePreferences(_preferences);
    }
  }

  /// Updates [CastWorkspaceSettings], propagates colors, and saves throttled.
  void updateWorkspaceSettings(CastWorkspaceSettings next) {
    if (_disposed || _workspaceSettings == next) return;
    final shaderChainsChanged =
        !listEquals(
          _workspaceSettings.themeSettings.backgroundShaderChain,
          next.themeSettings.backgroundShaderChain,
        ) ||
        !listEquals(
          _workspaceSettings.themeSettings.foregroundShaderChain,
          next.themeSettings.foregroundShaderChain,
        );
    _workspaceSettings = next;
    _hasThemePreview = false;
    _previewBaseBrightness = null;
    _syncCachedThemeSnapshots(persist: true);
    _applyColorResolver();
    _scheduleThemeCatalogLoadIfNeeded();
    _rebuildActiveShaderConfig();
    if (shaderChainsChanged) {
      _syncAllCliShaderPoliciesIfNeeded();
      _syncActiveShadersIfPassSetChanged();
    }
    _syncClipboardPolicies();
    _settingsSaver.save(next);
    _notifyChromeChanged();
  }

  /// Updates and persists default background cell [opacity] (`0.0..1.0`).
  void setBackgroundOpacity(double opacity) {
    final safe = opacity.isFinite ? opacity.clamp(0.0, 1.0) : 1.0;
    setThemeSettings(
      _workspaceSettings.themeSettings.copyWith(backgroundOpacity: safe),
    );
  }

  /// Shows or hides the in-app FPS and frame-timing performance HUD and
  /// persists the preference.
  void setShowPerfHud(bool enabled) {
    if (_disposed || _preferences.showPerfHud == enabled) return;
    _preferences = _preferences.copyWith(showPerfHud: enabled);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Toggles the in-app FPS and frame-timing performance HUD (`Ctrl+Shift+F9`).
  void togglePerfHud() => setShowPerfHud(!showPerfHud);

  /// Updates and persists the native GPU adapter selection preference (takes
  /// effect on next process launch).
  void setGpuDriverPreference(GpuDriverPreference preference) {
    if (_disposed || _preferences.gpuDriverPreference == preference) return;
    _preferences = _preferences.copyWith(gpuDriverPreference: preference);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Updates and persists the Linux desktop window decoration style (takes
  /// effect on next process launch).
  void setLinuxWindowDecorationMode(LinuxWindowDecorationMode mode) {
    if (_disposed || _preferences.linuxWindowDecorationMode == mode) return;
    _preferences = _preferences.copyWith(linuxWindowDecorationMode: mode);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Updates the active Windows desktop window decoration style and persists it
  /// when it differs from the saved preference.
  void setWindowsWindowDecorationMode(WindowsWindowDecorationMode mode) {
    if (_disposed) return;
    final prefChanged = _preferences.windowsWindowDecorationMode != mode;
    final activeChanged = _activeWindowsWindowDecorationMode != mode;
    if (!prefChanged && !activeChanged) return;
    _activeWindowsWindowDecorationMode = mode;
    if (prefChanged) {
      updatePreferences(
        _preferences.copyWith(windowsWindowDecorationMode: mode),
      );
    } else {
      _notifyChromeChanged();
    }
  }

  /// Updates and persists the maximum ambient shader FPS (`null` = uncapped).
  void setMaxShaderFps(int? maxFps) {
    final normalized = (maxFps == null || maxFps <= 0)
        ? null
        : maxFps.clamp(15, 240);
    if (_disposed || _preferences.maxShaderFps == normalized) return;
    _preferences = _preferences.copyWith(
      maxShaderFps: normalized,
      clearMaxShaderFps: normalized == null,
    );
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Starts capturing a paired `.trace.json` and `.summary.json` performance
  /// trace via [traceRecorder].
  Future<bool> startTraceRecording({
    String? outputBasePath,
    Duration? duration,
    bool exitOnComplete = false,
  }) async {
    if (_disposed) return false;
    return traceRecorder.start(
      outputBasePath: outputBasePath,
      duration: duration,
      onAutoStop: exitOnComplete
          ? (result) async {
              if (!_disposed && result != null) {
                await _onRequestExit();
              }
            }
          : null,
    );
  }

  /// Stops an active performance trace recording and exports its bundle.
  Future<TraceExportResult?> stopTraceRecording() async {
    if (_disposed) return null;
    return traceRecorder.stop();
  }

  /// Starts or stops performance trace recording (`Ctrl+Shift+F10` or HUD
  /// `[REC]` / `[STOP]` button).
  Future<void> toggleTraceRecording() async {
    if (_disposed) return;
    if (traceRecorder.isRecording) {
      await stopTraceRecording();
      return;
    }
    await startTraceRecording();
  }

  TraceSessionMetadata _buildTraceSessionMetadata() {
    final activeShaders = <String>[
      for (final pass in _activeShaderConfig.backgroundPasses) pass.id,
      for (final pass in _activeShaderConfig.foregroundPasses) pass.id,
      if (focusedPane case final pane?)
        for (final region in pane.displayBuffer.shaderRegions) region.shaderId,
    ];
    return TraceSessionMetadata.fromPlatform(
      backendKind: _shaderController.backendKind.name,
      activeShaders: activeShaders,
      gpuAdapter: activeGpuAdapterName,
    );
  }

  static Future<void> _defaultRequestExit() async {
    await ServicesBinding.instance.exitApplication(ui.AppExitType.required);
  }

  static Future<bool> _defaultRelaunchApp(List<String> args) =>
      relaunchDesktopApp(args: args);

  /// Flushes persisted settings, launches a replacement `fterm` instance, tears
  /// down local sessions cleanly, and exits the current process (e.g. to apply
  /// a changed Windows GPU adapter preference).
  Future<bool> restartApplication() async {
    if (_disposed) return false;
    _settingsSaver.flush();
    await _settingsSaver.flushAsync();
    final launched = await _onRelaunchApp(launchConfig.relaunchArgs);
    if (!launched) {
      if (!_disposed) {
        _setStatusBanner(
          'Unable to relaunch fterm automatically. Please restart manually.',
        );
      }
      return false;
    }
    await prepareForUpdateSwap();
    if (!_disposed) {
      await _onRequestExit();
    }
    return true;
  }

  /// Copies the latest exported trace summary path to the clipboard and opens
  /// its containing directory on desktop when available.
  Future<bool> revealLastTraceExport() async {
    final export = traceRecorder.lastExport;
    if (_disposed || export == null) return false;
    unawaited(
      Clipboard.setData(ClipboardData(text: export.summaryPath))
          .catchError((_) {}),
    );
    final dirPath = p.dirname(export.summaryPath);
    final handler = _openDirectoryHandler;
    if (handler != null && dirPath.isNotEmpty && dirPath != '.') {
      await handler(dirPath);
    } else if (dirPath.isNotEmpty && dirPath != '.') {
      await openDesktopDirectory(dirPath);
    }
    if (!_disposed) {
      _setStatusBanner('Trace path copied: ${export.summaryPath}');
    }
    return true;
  }

  void _maybeAutoLowerBackgroundOpacity() {
    if (backgroundOpacity < 1.0) return;
    _workspaceSettings = _workspaceSettings.copyWith(
      themeSettings: _workspaceSettings.themeSettings.copyWith(
        backgroundOpacity: autoRevealBackgroundOpacity,
      ),
    );
    _settingsSaver.save(_workspaceSettings);
  }

  /// Updates and persists the active [ShaderAnimationMode] across both
  /// [FtermPreferences] and [TerminalThemeSettings].
  void setShaderAnimationMode(ShaderAnimationMode mode) {
    if (_disposed) return;
    _preferences = _preferences.copyWith(shaderAnimationMode: mode);
    _workspaceSettings = _workspaceSettings.copyWith(
      themeSettings: _workspaceSettings.themeSettings.copyWith(
        animationMode: mode,
      ),
    );
    _rebuildActiveShaderConfig();
    _settingsSaver.save(_workspaceSettings);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Switches and persists the runtime [ShaderBackendKind] override (`null`
  /// restores platform auto-selection) and recompiles active shaders.
  Future<void> setShaderBackendOverride(ShaderBackendKind? override) async {
    if (_disposed) return;
    _preferences = _preferences.copyWith(
      shaderBackendOverride: override,
      clearShaderBackendOverride: override == null,
    );
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
    await _shaderController.setBackendOverride(
      override,
      sourceLoader: _shaderProfileStore.loadShaderSource,
    );
    if (_disposed) return;
    _rebuildActiveShaderConfig();
    _syncShaderCompileBanner();
    _notifyChromeChanged();
  }

  /// Replaces the ordered background shader chain (`preset` wire names or
  /// custom `.glsl` paths) and compiles updated passes.
  Future<void> setBackgroundShaderChain(List<String> entries) async {
    if (_disposed) return;
    final normalized = _normalizeShaderEntries(entries);
    _preferences = _preferences.copyWith(backgroundShaderPaths: normalized);
    _workspaceSettings = _workspaceSettings.copyWith(
      themeSettings: _workspaceSettings.themeSettings.copyWith(
        backgroundShaderChain: normalized,
      ),
    );
    if (normalized.isNotEmpty) {
      _maybeAutoLowerBackgroundOpacity();
    }
    _rebuildActiveShaderConfig();
    _syncAllCliShaderPoliciesIfNeeded();
    _settingsSaver.save(_workspaceSettings);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
    await _syncActiveShaders();
  }

  /// Replaces the ordered foreground shader chain (`preset` wire names or
  /// custom `.glsl` paths) and compiles updated passes.
  Future<void> setForegroundShaderChain(List<String> entries) async {
    if (_disposed) return;
    final normalized = _normalizeShaderEntries(entries);
    _preferences = _preferences.copyWith(foregroundShaderPaths: normalized);
    _workspaceSettings = _workspaceSettings.copyWith(
      themeSettings: _workspaceSettings.themeSettings.copyWith(
        foregroundShaderChain: normalized,
      ),
    );
    _rebuildActiveShaderConfig();
    _syncAllCliShaderPoliciesIfNeeded();
    _settingsSaver.save(_workspaceSettings);
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
    await _syncActiveShaders();
  }

  /// Adds or removes [entry] in [backgroundShaderChain].
  Future<void> toggleBackgroundShader(String entry) {
    final trimmed = entry.trim();
    if (trimmed.isEmpty) return Future<void>.value();
    final next = <String>[...backgroundShaderChain];
    if (!next.remove(trimmed)) {
      next.add(trimmed);
    }
    return setBackgroundShaderChain(next);
  }

  /// Adds or removes [entry] in [foregroundShaderChain].
  Future<void> toggleForegroundShader(String entry) {
    final trimmed = entry.trim();
    if (trimmed.isEmpty) return Future<void>.value();
    final next = <String>[...foregroundShaderChain];
    if (!next.remove(trimmed)) {
      next.add(trimmed);
    }
    return setForegroundShaderChain(next);
  }

  /// Moves the background shader at [fromIndex] to [toIndex] in
  /// [backgroundShaderChain], changing pass execution order (`0 -> N - 1`,
  /// where later passes run on top of earlier ones).
  Future<void> moveBackgroundShader(int fromIndex, int toIndex) {
    final reordered = _moveChainEntry(
      backgroundShaderChain,
      fromIndex,
      toIndex,
    );
    if (reordered == null) return Future<void>.value();
    return setBackgroundShaderChain(reordered);
  }

  /// Moves the foreground shader at [fromIndex] to [toIndex] in
  /// [foregroundShaderChain], changing pass execution order (`0 -> N - 1`).
  Future<void> moveForegroundShader(int fromIndex, int toIndex) {
    final reordered = _moveChainEntry(
      foregroundShaderChain,
      fromIndex,
      toIndex,
    );
    if (reordered == null) return Future<void>.value();
    return setForegroundShaderChain(reordered);
  }

  ShadertoyGlslAnalysis? _analysisForEntry(
    String entry,
    TerminalShaderStage stage,
  ) {
    final direct = _shaderController.analysisForPass(
      _passIdForEntry(entry, stage),
    );
    if (direct != null) return direct;
    final otherStage = stage == TerminalShaderStage.background
        ? TerminalShaderStage.foreground
        : TerminalShaderStage.background;
    return _shaderController.analysisForPass(
          _passIdForEntry(entry, otherStage),
        ) ??
        _customShaderAnalyses[entry];
  }

  /// Whether shader [entry] in [stage] samples `iChannel0` (chains on top of
  /// the previous pass), `false` when it is a standalone base/source shader,
  /// or `null` when its GLSL source has not been analyzed yet.
  bool? shaderSamplesChannel0(String entry, TerminalShaderStage stage) {
    final analysis = _analysisForEntry(entry, stage);
    if (analysis != null) return analysis.samplesChannel0;
    final preset = TerminalShaderPreset.fromWireName(entry);
    if (preset != TerminalShaderPreset.none) {
      return BuiltinShaders.samplesChannel0(preset);
    }
    return null;
  }

  /// Recommended pipeline stage (`BG`, `FG`, or `Any`) inferred for [entry]
  /// from an optional `// @fterm-stage:` directive or static GLSL analysis.
  ShaderStageHint? shaderStageHint(String entry, TerminalShaderStage stage) {
    final analysis = _analysisForEntry(entry, stage);
    if (analysis != null) return analysis.stageHint;
    final preset = TerminalShaderPreset.fromWireName(entry);
    if (preset != TerminalShaderPreset.none) {
      return BuiltinShaders.stageHint(preset);
    }
    return null;
  }

  /// Returns a human-readable warning when [stage]'s active shader chain has
  /// overlapping or overwriting passes, or `null` when no conflict exists.
  ///
  /// Passes execute sequentially (`0 -> N - 1`), feeding each pass's output
  /// into the next pass's `iChannel0`. Any pass after index `0` that does not
  /// sample `iChannel0` overwrites all earlier passes; in
  /// [TerminalShaderStage.foreground], even pass `0` ignoring `iChannel0`
  /// covers terminal text. For [TerminalShaderStage.background], selecting
  /// multiple shaders always surfaces an ordering notice.
  String? shaderChainWarningFor(TerminalShaderStage stage) {
    final chain = stage == TerminalShaderStage.background
        ? backgroundShaderChain
        : foregroundShaderChain;
    if (chain.isEmpty) return null;

    final minCheckIndex = stage == TerminalShaderStage.foreground ? 0 : 1;
    for (var i = chain.length - 1; i >= minCheckIndex; i--) {
      final entry = chain[i];
      if (shaderSamplesChannel0(entry, stage) == false) {
        final overwriter = _shaderDisplayName(entry);
        if (i == 0) {
          return '$overwriter does not sample iChannel0 and will cover '
              'terminal text. Move it to Background Shaders.';
        }
        final hidden = <String>[
          for (var j = 0; j < i; j++) _shaderDisplayName(chain[j]),
        ].join(', ');
        return '$overwriter does not sample iChannel0 and overwrites '
            '$hidden. Reorder or disable extra shaders.';
      }
    }

    if (stage == TerminalShaderStage.background && chain.length > 1) {
      return '${chain.length} background shaders active. Passes run in order '
          '(1 → ${chain.length}); the final pass wins unless it blends '
          'iChannel0.';
    }
    return null;
  }

  /// Per-custom-shader GPU watchdog frame budget overrides persisted in
  /// preferences.
  Map<String, ShaderFrameBudget> get shaderFrameBudgets =>
      _preferences.shaderFrameBudgets;

  /// Returns the explicit Settings frame budget override for custom shader
  /// [shaderEntry], or `null` when the shader uses its source directive or the
  /// default 33ms watchdog limit.
  ShaderFrameBudget? shaderFrameBudgetFor(String shaderEntry) {
    final key = shaderEntry.trim();
    return key.isEmpty ? null : _preferences.shaderFrameBudgets[key];
  }

  /// Returns the `// @fterm-frame-budget:` directive parsed for custom shader
  /// [shaderEntry], checking active compiled passes and cached static analyses.
  ShaderFrameBudget? shaderFrameBudgetDirectiveFor(String shaderEntry) {
    final key = shaderEntry.trim();
    if (key.isEmpty ||
        TerminalShaderPreset.fromWireName(key) != TerminalShaderPreset.none) {
      return null;
    }
    return _analysisForEntry(key, TerminalShaderStage.foreground)?.frameBudget;
  }

  /// Sets or clears (`budget == null`) the persisted GPU watchdog frame budget
  /// override for custom shader [shaderEntry].
  ///
  /// Built-in preset wire names and blank keys are ignored.
  void setShaderFrameBudget(String shaderEntry, ShaderFrameBudget? budget) {
    if (_disposed) return;
    final key = shaderEntry.trim();
    if (key.isEmpty ||
        TerminalShaderPreset.fromWireName(key) != TerminalShaderPreset.none) {
      return;
    }
    if (_preferences.shaderFrameBudgets[key] == budget) return;
    final next = <String, ShaderFrameBudget>{
      for (final MapEntry(key: existingKey, value: existingBudget)
          in _preferences.shaderFrameBudgets.entries)
        if (existingKey != key) existingKey: existingBudget,
      key: ?budget,
    };
    _preferences = _preferences.copyWith(shaderFrameBudgets: next);
    _rebuildActiveShaderConfig();
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Updates float parameter [index] (`0..7`) for shader pass [passId] and
  /// persists it inside [FtermPreferences.customShaderProfileJson].
  void setShaderParam(String passId, int index, double value) {
    if (_disposed ||
        index < 0 ||
        index >= ShaderPassSpec.paramCount ||
        !value.isFinite) {
      return;
    }
    final existing = _shaderParamsByPass[passId];
    final nextList = existing != null
        ? List<double>.of(existing)
        : List<double>.filled(ShaderPassSpec.paramCount, 0.0);
    nextList[index] = value;
    _shaderParamsByPass[passId] = nextList;
    _preferences = _preferences.copyWith(
      customShaderProfileJson: jsonEncode(_shaderParamsByPass),
    );
    _rebuildActiveShaderConfig();
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
  }

  /// Sets or clears the wallpaper image path/key, decoding validated bytes
  /// asynchronously into [shaderController].
  Future<void> setBackgroundImagePath(String? path) async {
    if (_disposed) return;
    final trimmed = path?.trim();
    if (trimmed == null || trimmed.isEmpty) {
      _lastShaderAssetError = null;
      _lastWallpaperError = null;
      _preferences = _preferences.copyWith(clearBackgroundImagePath: true);
      _shaderController.clearWallpaperImage();
      _rebuildActiveShaderConfig();
      _settingsSaver.savePreferences(_preferences);
      _notifyChromeChanged();
      return;
    }
    _lastWallpaperError = null;
    _preferences = _preferences.copyWith(backgroundImagePath: trimmed);
    _maybeAutoLowerBackgroundOpacity();
    _rebuildActiveShaderConfig();
    _settingsSaver.savePreferences(_preferences);
    _notifyChromeChanged();
    await _loadPersistedWallpaper(trimmed);
  }

  /// Validates, persists, and activates uploaded wallpaper [bytes] under [key].
  Future<void> uploadWallpaperBytes(String key, Uint8List bytes) async {
    if (_disposed) return;
    try {
      await _shaderProfileStore.saveWallpaperBytes(key, bytes);
      if (_disposed) return;
      await _shaderController.setWallpaperBytes(bytes);
      if (_disposed) return;
      _lastShaderAssetError = null;
      _lastWallpaperError = null;
      _preferences = _preferences.copyWith(backgroundImagePath: key.trim());
      _maybeAutoLowerBackgroundOpacity();
      _rebuildActiveShaderConfig();
      _settingsSaver.savePreferences(_preferences);
      _notifyChromeChanged();
    } on Object catch (error) {
      if (_disposed) return;
      final message = '$error';
      _lastShaderAssetError = message;
      _lastWallpaperError = message;
      _setStatusBanner('Wallpaper failed: $error');
    }
  }

  /// Validates, persists, and optionally activates an inline custom `.glsl`
  /// shader snippet (used for Web uploads and quick shader creation).
  Future<void> uploadCustomShader(
    String name,
    String glslSource, {
    TerminalShaderStage stage = TerminalShaderStage.foreground,
    bool activate = true,
  }) async {
    if (_disposed) return;
    final normalizedName = name.trim();
    try {
      await _shaderProfileStore.saveShaderSource(normalizedName, glslSource);
      if (_disposed) return;
      _lastShaderAssetError = null;
      await refreshCustomShaders();
      if (_disposed || !activate) return;
      if (stage == TerminalShaderStage.background) {
        final next = <String>[
          ...backgroundShaderChain,
          if (!backgroundShaderChain.contains(normalizedName)) normalizedName,
        ];
        await setBackgroundShaderChain(next);
      } else {
        final next = <String>[
          ...foregroundShaderChain,
          if (!foregroundShaderChain.contains(normalizedName)) normalizedName,
        ];
        await setForegroundShaderChain(next);
      }
      await reloadShaders();
    } on Object catch (error) {
      if (_disposed) return;
      _lastShaderAssetError = '$error';
      _setStatusBanner('Shader upload failed: $error');
    }
  }

  /// Reloads custom `.glsl` shaders from [shaderProfileStore] and refreshes
  /// compile error notices (`Ctrl+Shift+F5`).
  Future<void> reloadShaders() async {
    if (_disposed) return;
    await refreshCustomShaders();
    if (_disposed) return;
    _rebuildActiveShaderConfig();
    final syncConfig = _buildSyncShaderConfig();
    _lastSyncedShaderConfig = syncConfig;
    await _shaderController.reloadCustomShaders(
      config: syncConfig,
      sourceLoader: _loadShaderSourceWithCli,
    );
    if (_disposed) return;
    _syncShaderCompileBanner();
    _notifyChromeChanged();
  }

  /// Refreshes the list of available custom `.glsl` / `.frag` files from
  /// [shaderProfileStore] and statically analyzes each file so the Settings UI
  /// can show `base`/`chains` and `BG`/`FG`/`Any` hints before activation.
  Future<void> refreshCustomShaders() async {
    if (_disposed) return;
    try {
      final listed = await _shaderProfileStore.listShaderFiles();
      if (_disposed) return;
      final analyzed = <String, ShadertoyGlslAnalysis>{};
      for (final path in listed) {
        if (_disposed) return;
        final analysis = await _tryAnalyzeCustomShader(path);
        if (analysis != null) {
          analyzed[path] = analysis;
        }
      }
      if (_disposed) return;
      _availableCustomShaders = listed;
      _customShaderAnalyses
        ..clear()
        ..addAll(analyzed);
      _notifyChromeChanged();
    } on Object {
      // Ignore unavailable shader directory during startup or tests.
    }
  }

  Future<ShadertoyGlslAnalysis?> _tryAnalyzeCustomShader(String path) async {
    try {
      final source = await _shaderProfileStore.loadShaderSource(path);
      return ShadertoyGlslShim.analyze(source, shaderId: path);
    } on Object {
      return null;
    }
  }

  /// Opens the user shaders directory in the OS file manager on desktop
  /// platforms, or copies its path to the clipboard when unavailable.
  Future<bool> openShadersFolder() => _openUserFolder(
    _shaderProfileStore.shadersDirectoryPath,
    label: 'Shaders',
    prepareDirectory: _prepareShadersDirectory,
  );

  /// Opens the user themes directory in the OS file manager on desktop
  /// platforms, or copies its path to the clipboard when unavailable.
  Future<bool> openThemesFolder() => _openUserFolder(
    themeCatalog.userStore.themesDirectoryPath,
    label: 'Themes',
    prepareDirectory: themeCatalog.userStore.ensureDirectory,
  );

  Future<void> _prepareShadersDirectory() async {
    await _shaderProfileStore.ensureDirectory();
    _ensureShaderWatcherArmed();
  }

  Future<bool> _openUserFolder(
    String? dirPath, {
    required String label,
    Future<void> Function()? prepareDirectory,
  }) async {
    if (_disposed) return false;
    final lowerLabel = label.toLowerCase();
    if (dirPath == null || dirPath.trim().isEmpty) {
      _setFolderNotice(
        '$label folder is unavailable on this platform.',
        isError: true,
      );
      return false;
    }
    if (!_inFlightFolderOpens.add(lowerLabel)) return false;
    try {
      if (prepareDirectory != null &&
          !await _runFolderStep(prepareDirectory, lowerLabel)) {
        return false;
      }
      if (_openDirectoryHandler case final handler?) {
        final ok = await _runFolderStep(() => handler(dirPath), lowerLabel);
        if (ok) dismissFolderStatusNotice();
        return ok;
      }
      if (await _tryOpenDesktopDirectory(dirPath)) {
        if (_disposed) return false;
        dismissFolderStatusNotice();
        return true;
      }
      return await _copyFolderPathToClipboard(dirPath, label: label);
    } finally {
      _inFlightFolderOpens.remove(lowerLabel);
    }
  }

  Future<bool> _tryOpenDesktopDirectory(String dirPath) async {
    try {
      return await openDesktopDirectory(dirPath);
    } on Exception {
      return false;
    }
  }

  String _formatFolderErrorMessage(Object error) => switch (error) {
    ShaderAssetException(:final message) when message.isNotEmpty => message,
    FormatException(:final message) when message.isNotEmpty => message,
    StateError(:final message) when message.isNotEmpty => message,
    PlatformException(:final message?) when message.isNotEmpty => message,
    _ => '$error',
  };

  Future<bool> _runFolderStep(
    Future<void> Function() action,
    String lowerLabel,
  ) async {
    try {
      await action();
      return !_disposed;
    } on Object catch (error) {
      if (!_disposed) {
        _setFolderNotice(
          'Failed to open $lowerLabel folder: ${_formatFolderErrorMessage(error)}',
          isError: true,
        );
      }
      return false;
    }
  }

  Future<bool> _copyFolderPathToClipboard(
    String dirPath, {
    required String label,
  }) async {
    if (_disposed) return false;
    try {
      await Clipboard.setData(ClipboardData(text: dirPath));
    } on Object catch (error) {
      if (!_disposed) {
        _setFolderNotice(
          'Failed to copy ${label.toLowerCase()} folder path: '
          '${_formatFolderErrorMessage(error)}',
          isError: true,
        );
      }
      return false;
    }
    if (_disposed) return false;
    _setFolderNotice('$label folder copied: $dirPath', isError: false);
    return true;
  }

  void _setFolderNotice(String message, {required bool isError}) {
    if (_disposed) return;
    final previous = _folderStatusNotice;
    if (isError) {
      _statusBanner = message;
    } else if (previous != null && _statusBanner == previous) {
      _statusBanner = null;
    }
    _folderStatusNotice = message;
    _folderStatusNoticeIsError = isError;
    _folderNoticeTimer?.cancel();
    _folderNoticeTimer = Timer(_folderNoticeDuration, () {
      _folderNoticeTimer = null;
      if (_disposed || _folderStatusNotice != message) return;
      _folderStatusNotice = null;
      _folderStatusNoticeIsError = false;
      if (_statusBanner == message) {
        _statusBanner = null;
      }
      _notifyChromeChanged();
    });
    _notifyChromeChanged();
  }

  void _ensureShaderWatcherArmed() {
    if (_disposed || _shaderWatchSubscription != null) return;
    StreamSubscription<ShaderDirectoryChange>? sub;
    var ended = false;
    sub = _shaderProfileStore.watchShaderDirectory().listen(
      _onShaderDirectoryChanged,
      onError: (Object _, StackTrace _) {
        ended = true;
        if (identical(_shaderWatchSubscription, sub)) {
          _shaderWatchSubscription = null;
        }
      },
      onDone: () {
        ended = true;
        if (identical(_shaderWatchSubscription, sub)) {
          _shaderWatchSubscription = null;
        }
      },
      cancelOnError: true,
    );
    if (!ended && !_disposed) {
      _shaderWatchSubscription = sub;
    }
  }

  void _initShaderSubsystem() {
    _shaderParamsByPass = _decodeShaderParamsMap(
      _preferences.customShaderProfileJson,
    );
    _rebuildActiveShaderConfig();
    _shaderController.addListener(_onShaderControllerChanged);
    _ensureShaderWatcherArmed();
    if (!_activeShaderConfig.isEmpty) {
      unawaited(_syncActiveShaders());
    }
    if (_preferences.backgroundImagePath case final wallpaperPath?) {
      unawaited(_loadPersistedWallpaper(wallpaperPath));
    }
    unawaited(refreshCustomShaders());
  }

  void _onShaderControllerChanged() {
    if (_disposed) return;
    for (final pane in _panes.values) {
      pane.attachShaderBackend(_shaderController.backend);
    }
    _rebuildActiveShaderConfig();
    _syncEditorRuntimeErrors();
    _syncShaderCompileBanner();
    _notifyChromeChanged();
  }

  void _syncEditorRuntimeErrors() {
    for (final editor in _editorPanes.values) {
      final ctrl = editor.controller;
      if (ctrl.previewMode == ShaderEditorPreviewMode.off) {
        ctrl.setRuntimeCompileError(null);
        continue;
      }
      if (ctrl.isCompiling) continue;
      ctrl.setRuntimeCompileError(
        _shaderController.compileErrorForPass(editor.previewPassId),
      );
    }
  }

  void _onShaderDirectoryChanged(ShaderDirectoryChange _) {
    if (_disposed) return;
    unawaited(reloadShaders());
  }

  Future<String> _loadShaderSourceWithCli(String path) {
    if (path.startsWith('cli:')) {
      for (final pane in _panes.values) {
        final cliSource = pane.cliShaderState.lookupApprovedFullPaneSource(
          path,
        );
        if (cliSource != null) {
          return Future<String>.value(cliSource);
        }
      }
    }
    return _shaderProfileStore.loadShaderSource(path);
  }

  TerminalShaderConfig _buildSyncShaderConfig() {
    final bgPasses = <ShaderPassSpec>[];
    final fgPasses = <ShaderPassSpec>[];
    final seenPassIds = <String>{};

    void addPass(ShaderPassSpec pass) {
      if (!seenPassIds.add(pass.id)) return;
      if (pass.stage == TerminalShaderStage.background) {
        bgPasses.add(pass);
      } else {
        fgPasses.add(pass);
      }
    }

    for (final pass in _activeShaderConfig.backgroundPasses) {
      addPass(pass);
    }
    for (final pass in _activeShaderConfig.foregroundPasses) {
      addPass(pass);
    }
    _collectTabAndPaneUserPasses(addPass);
    _collectCliFullPanePasses(addPass);
    _collectEditorPreviewPasses(addPass);

    return _activeShaderConfig.copyWith(
      backgroundPasses: bgPasses.isEmpty
          ? const <ShaderPassSpec>[]
          : List<ShaderPassSpec>.unmodifiable(bgPasses),
      foregroundPasses: fgPasses.isEmpty
          ? const <ShaderPassSpec>[]
          : List<ShaderPassSpec>.unmodifiable(fgPasses),
    );
  }

  void _collectTabAndPaneUserPasses(void Function(ShaderPassSpec) addPass) {
    for (final tab in _tabs) {
      if (tab.pinnedShader case final pinned?) {
        _addSpecPasses(pinned, addPass);
        continue;
      }
      if (tab.shaderExplicitlyCleared) continue;
      if (_preferences.tabAutoShaderMode == .off ||
          _preferences.tabAutoShaderRules.isEmpty) {
        continue;
      }
      _collectAutoPassesForTab(tab, addPass);
    }
  }

  void _collectAutoPassesForTab(
    FtermTabState tab,
    void Function(ShaderPassSpec) addPass,
  ) {
    for (final paneId in tab.splitTree.paneIds) {
      final pane = _panes[paneId];
      final spec = pane != null
          ? resolvePaneShaderState(tab, pane).spec
          : _resolveNonTerminalPaneAutoShader(tab, paneId)?.spec;
      if (spec != null) {
        _addSpecPasses(spec, addPass);
      }
    }
  }

  void _addSpecPasses(
    TabShaderSpec spec,
    void Function(ShaderPassSpec) addPass,
  ) {
    if (spec.isNone) return;
    for (final pass in _buildPassSpecs(
      spec.backgroundChain,
      TerminalShaderStage.background,
    )) {
      addPass(pass);
    }
    for (final pass in _buildPassSpecs(
      spec.foregroundChain,
      TerminalShaderStage.foreground,
    )) {
      addPass(pass);
    }
  }

  void _collectCliFullPanePasses(void Function(ShaderPassSpec) addPass) {
    for (final pane in _panes.values) {
      for (final pass in pane.cliShaderState.collectActiveCliFullPanePasses()) {
        addPass(pass);
      }
    }
  }

  void _collectEditorPreviewPasses(void Function(ShaderPassSpec) addPass) {
    for (final editor in _editorPanes.values) {
      if (editor.activePreviewPassSpec case final pass?) {
        addPass(pass);
      }
    }
  }

  void _syncActiveCliFullPaneShaders() {
    if (_disposed) return;
    unawaited(_syncActiveShaders());
  }

  void _syncActiveShadersIfPassSetChanged() {
    if (_disposed) return;
    final next = _buildSyncShaderConfig();
    if (_matchesShaderPassSet(_lastSyncedShaderConfig, next)) return;
    unawaited(_syncActiveShaders());
  }

  Future<void> _syncActiveShaders() async {
    if (_disposed) return;
    _shaderSyncPending = true;
    final inFlight = _activeShaderSync;
    if (inFlight != null) {
      await inFlight;
      return;
    }
    final run = _drainShaderSyncQueue();
    _activeShaderSync = run;
    try {
      await run;
    } finally {
      if (identical(_activeShaderSync, run)) {
        _activeShaderSync = null;
      }
    }
    if (!_disposed) {
      _syncShaderCompileBanner();
      _notifyChromeChanged();
    }
  }

  Future<void> _drainShaderSyncQueue() async {
    while (_shaderSyncPending && !_disposed) {
      _shaderSyncPending = false;
      final config = _buildSyncShaderConfig();
      _lastSyncedShaderConfig = config;
      await _shaderController.syncConfig(
        config,
        sourceLoader: _loadShaderSourceWithCli,
      );
      if (_disposed) return;
      if (!_matchesShaderPassSet(config, _buildSyncShaderConfig())) {
        _shaderSyncPending = true;
      }
    }
  }

  static bool _matchesShaderPassSet(
    TerminalShaderConfig a,
    TerminalShaderConfig b,
  ) {
    if (a.enabled != b.enabled ||
        a.backgroundPasses.length != b.backgroundPasses.length ||
        a.foregroundPasses.length != b.foregroundPasses.length) {
      return false;
    }
    for (var i = 0; i < a.backgroundPasses.length; i++) {
      if (a.backgroundPasses[i].id != b.backgroundPasses[i].id) return false;
    }
    for (var i = 0; i < a.foregroundPasses.length; i++) {
      if (a.foregroundPasses[i].id != b.foregroundPasses[i].id) return false;
    }
    return true;
  }

  Future<void> _loadPersistedWallpaper(String pathOrKey) async {
    try {
      final bytes = await _shaderProfileStore.loadWallpaperBytes(pathOrKey);
      if (_disposed) return;
      await _shaderController.setWallpaperBytes(bytes);
      if (_disposed) return;
      _lastShaderAssetError = null;
      _lastWallpaperError = null;
      _rebuildActiveShaderConfig();
      _notifyChromeChanged();
    } on Object catch (error) {
      if (_disposed) return;
      final message = '$error';
      _lastShaderAssetError = message;
      _lastWallpaperError = message;
      _setStatusBanner('Wallpaper failed: $error');
    }
  }

  void _syncShaderCompileBanner() {
    final compileError = _shaderController.lastCompileError;
    if (compileError != null) {
      final loc = compileError.lineNumber == null
          ? ''
          : ' (line ${compileError.lineNumber})';
      _statusBanner = 'Shader error$loc: ${compileError.message}';
      return;
    }
    if (_statusBanner?.startsWith('Shader error') ?? false) {
      _statusBanner = null;
    }
  }

  void _rebuildActiveShaderConfig() {
    final bgPasses = _buildPassSpecs(
      backgroundShaderChain,
      TerminalShaderStage.background,
    );
    final fgPasses = _buildPassSpecs(
      foregroundShaderChain,
      TerminalShaderStage.foreground,
    );
    _activeShaderConfig = TerminalShaderConfig(
      backgroundPasses: bgPasses,
      foregroundPasses: fgPasses,
      animationMode: shaderAnimationMode,
      backgroundOpacity: backgroundOpacity,
      backgroundImage: _shaderController.wallpaperImage,
      enabled: !_shaderGuard.isEmergencyStopped,
    );
  }

  List<ShaderPassSpec> _buildPassSpecs(
    List<String> entries,
    TerminalShaderStage stage,
  ) {
    if (entries.isEmpty) return const <ShaderPassSpec>[];
    final specs = <ShaderPassSpec>[];
    for (final raw in entries) {
      final entry = raw.trim();
      if (entry.isEmpty) continue;
      final preset = TerminalShaderPreset.fromWireName(entry);
      final passId = _passIdForEntry(entry, stage);
      if (preset != TerminalShaderPreset.none) {
        specs.add(
          ShaderPassSpec(
            id: passId,
            stage: stage,
            preset: preset,
            usesPrevFrame: BuiltinShaders.usesPrevFrame(preset),
            params: shaderParamsFor(passId),
          ),
        );
      } else {
        specs.add(
          ShaderPassSpec(
            id: passId,
            stage: stage,
            customSourcePath: entry,
            params: shaderParamsFor(passId),
            frameBudget: shaderFrameBudgetFor(entry),
            honorSourceFrameBudget: true,
          ),
        );
      }
    }
    return List<ShaderPassSpec>.unmodifiable(specs);
  }

  static String _passIdForEntry(String entry, TerminalShaderStage stage) {
    final preset = TerminalShaderPreset.fromWireName(entry);
    final suffix = preset != TerminalShaderPreset.none
        ? preset.wireName
        : entry;
    return '${stage.name}:$suffix';
  }

  static String _shaderDisplayName(String entry) {
    final preset = TerminalShaderPreset.fromWireName(entry);
    if (preset != TerminalShaderPreset.none) return preset.wireName;
    return p.basename(entry);
  }

  static List<String>? _moveChainEntry(
    List<String> chain,
    int fromIndex,
    int toIndex,
  ) {
    if (fromIndex < 0 ||
        fromIndex >= chain.length ||
        toIndex < 0 ||
        toIndex >= chain.length ||
        fromIndex == toIndex) {
      return null;
    }
    final next = List<String>.of(chain);
    final moved = next.removeAt(fromIndex);
    next.insert(toIndex, moved);
    return next;
  }

  static List<String> _normalizeShaderEntries(List<String> entries) {
    final seen = <String>{};
    final out = <String>[];
    for (final item in entries) {
      final trimmed = item.trim();
      if (trimmed.isNotEmpty && seen.add(trimmed)) {
        out.add(trimmed);
      }
    }
    return out.isEmpty ? const <String>[] : List<String>.unmodifiable(out);
  }

  static Map<String, List<double>> _decodeShaderParamsMap(String? raw) {
    if (raw == null || raw.trim().isEmpty) return <String, List<double>>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return <String, List<double>>{};
      final parsed = <String, List<double>>{};
      for (final MapEntry(:key, :value) in decoded.entries) {
        if (key is! String || value is! List<Object?>) continue;
        final floats = List<double>.filled(ShaderPassSpec.paramCount, 0.0);
        final count = math.min(value.length, floats.length);
        for (var i = 0; i < count; i++) {
          final item = value[i];
          if (item is num && item.isFinite) {
            floats[i] = item.toDouble();
          }
        }
        parsed[key] = floats;
      }
      return parsed;
    } on Object {
      return <String, List<double>>{};
    }
  }

  /// Updates and persists [FtermPreferences] (`audioMuted`, `audioVolume`,
  /// `autoHideSingleTab`, `macosOptionAsAlt`, `metaKeyMode`,
  /// `passthroughShortcuts`, `fontSize`, shell overrides, and update
  /// preferences).
  void updatePreferences(FtermPreferences next) {
    if (_disposed || _preferences == next) return;
    final fontChanged =
        _preferences.fontFamily != next.fontFamily ||
        _preferences.fontSource != next.fontSource;
    final cachedThemeChanged =
        _preferences.cachedDarkTheme != next.cachedDarkTheme ||
        _preferences.cachedLightTheme != next.cachedLightTheme;
    if (next.scrollbackLines != _preferences.scrollbackLines) {
      _sessionScrollbackOverride = null;
    }
    if (next.windowsWindowDecorationMode !=
        _preferences.windowsWindowDecorationMode) {
      _activeWindowsWindowDecorationMode = next.windowsWindowDecorationMode;
    }
    _preferences = next;
    final reconciledCache = _syncCachedThemeSnapshots(persist: false);
    if ((cachedThemeChanged || reconciledCache) && !_hasThemePreview) {
      _applyColorResolver();
    }
    if (cachedThemeChanged || reconciledCache) {
      _scheduleThemeCatalogLoadIfNeeded();
    }
    audioController
      ..setMuted(_preferences.audioMuted)
      ..setVolume(_preferences.audioVolume);
    _syncClipboardPolicies();
    _syncKittyLocalMediaPolicies();
    _syncKittyGpuCacheLimits();
    _syncScrollbackLimits();
    if (fontChanged &&
        (fontCatalog.resolvedTerminalFont.displayFamily !=
                _preferences.effectiveFontFamily ||
            fontCatalog.resolvedTerminalFont.source !=
                _preferences.fontSource)) {
      _fontSelectionSeq++;
      fontCatalog.syncFromPreferences(_preferences);
    }
    _settingsSaver.savePreferences(_preferences);
    updateViewModel.onPreferencesChanged();
    _notifyChromeChanged();
  }

  void _syncKittyGpuCacheLimits() {
    _shaderController.setKittyTextureCacheLimits(
      maxImages: _preferences.effectiveKittyGpuCacheImages,
      maxBytes: _preferences.effectiveKittyGpuCacheBytes,
    );
  }

  /// Effective primary-screen scrollback line capacity applied to local shells,
  /// remote client page caches, and eligible remote shell spawns.
  int get effectiveScrollbackLines =>
      _sessionScrollbackOverride ?? _preferences.effectiveScrollbackLines;

  /// Updates the persisted scrollback line capacity (clamped to
  /// `[FtermPreferences.minScrollbackLines, FtermPreferences.maxScrollbackLines]`),
  /// clearing any startup CLI/environment override and live-syncing open panes.
  void setScrollbackLines(int lines) {
    if (_disposed) return;
    final clamped = lines.clamp(
      FtermPreferences.minScrollbackLines,
      FtermPreferences.maxScrollbackLines,
    );
    final hadOverride = _sessionScrollbackOverride != null;
    _sessionScrollbackOverride = null;
    if (_preferences.scrollbackLines == clamped) {
      if (hadOverride) {
        _syncScrollbackLimits();
        _notifyChromeChanged();
      }
      return;
    }
    updatePreferences(_preferences.copyWith(scrollbackLines: clamped));
  }

  void _syncScrollbackLimits() {
    final maxLines = effectiveScrollbackLines;
    relayManager.setMaxScrollbackCachedRows(maxLines);
    for (final pane in _panes.values) {
      if (pane.localHost case final ScrollbackConfigurablePaneHost host) {
        host.setMaxScrollbackLines(maxLines);
      }
    }
  }

  /// Sets the persisted base terminal font size to [size], clamped to
  /// `[FtermPreferences.minFontSize, FtermPreferences.maxFontSize]`.
  void setFontSize(double size) {
    if (_disposed || !size.isFinite) return;
    final clamped = size
        .clamp(FtermPreferences.minFontSize, FtermPreferences.maxFontSize)
        .toDouble();
    updatePreferences(_preferences.copyWith(fontSize: clamped));
  }

  /// Adjusts the persisted base terminal font size by [delta], clamped to
  /// `[FtermPreferences.minFontSize, FtermPreferences.maxFontSize]`.
  void adjustFontSize(double delta) {
    final nextSize = (effectiveFontSize + delta).clamp(
      FtermPreferences.minFontSize,
      FtermPreferences.maxFontSize,
    );
    updatePreferences(_preferences.copyWith(fontSize: nextSize.toDouble()));
  }

  /// Clears any persisted font-size zoom override so [effectiveFontSize]
  /// falls back to [defaultFontSize].
  void resetFontSize() {
    updatePreferences(_preferences.copyWith(clearFontSize: true));
  }

  /// Selects terminal font [family] from [source], downloading via
  /// [GoogleFontService] when needed, and persists the preference once resolved.
  Future<void> selectFont(
    String family, {
    required FtermFontSource source,
  }) async {
    if (_disposed) return;
    final clean = sanitizeFontFamily(family);
    if (clean == null) {
      resetFontFamily();
      return;
    }
    final opGen = ++_fontSelectionSeq;
    final resolved = await fontCatalog.selectFont(clean, source: source);
    if (_disposed || resolved == null || opGen != _fontSelectionSeq) return;
    final isDefaultBundled =
        resolved.source == .bundled &&
        resolved.displayFamily == castPrimaryFontFamily;
    updatePreferences(
      _preferences.copyWith(
        fontFamily: isDefaultBundled ? null : resolved.displayFamily,
        clearFontFamily: isDefaultBundled,
        fontSource: resolved.source,
      ),
    );
  }

  /// Resets the terminal font family back to bundled [castPrimaryFontFamily].
  void resetFontFamily() {
    if (_disposed) return;
    _fontSelectionSeq++;
    final next = _preferences.copyWith(
      clearFontFamily: true,
      fontSource: .bundled,
    );
    fontCatalog.syncFromPreferences(next);
    updatePreferences(next);
  }

  /// Active desktop window startup restoration policy.
  WindowStartupPolicy get windowStartupPolicy =>
      _preferences.windowStartupPolicy;

  /// Last remembered logical desktop window bounds, if captured.
  WindowGeometry? get lastWindowGeometry => _preferences.lastWindowGeometry;

  /// User-configured custom default desktop window bounds, if configured.
  WindowGeometry? get customWindowGeometry => _preferences.customWindowGeometry;

  /// Whether a native desktop window bounds bridge is attached.
  bool get supportsWindowGeometryBridge =>
      _windowBridge is! UnsupportedAutomationWindowBridge;

  /// Updates the desktop startup window restoration [policy].
  void setWindowStartupPolicy(WindowStartupPolicy policy) {
    if (_disposed || _preferences.windowStartupPolicy == policy) return;
    updatePreferences(_preferences.copyWith(windowStartupPolicy: policy));
  }

  /// Updates or clears the custom default desktop window [geometry].
  void setCustomWindowGeometry(WindowGeometry? geometry) {
    if (_disposed) return;
    if (geometry == null) {
      updatePreferences(_preferences.copyWith(clearCustomWindowGeometry: true));
      return;
    }
    if (!geometry.isValid) return;
    updatePreferences(_preferences.copyWith(customWindowGeometry: geometry));
  }

  /// Clears any remembered desktop window bounds from preferences.
  void clearRememberedWindowGeometry() {
    if (_disposed) return;
    _lastRestoredWindowGeometry = null;
    updatePreferences(_preferences.copyWith(clearLastWindowGeometry: true));
  }

  /// Captures the live desktop window bounds via the native window bridge and
  /// stores them as the custom default window geometry.
  Future<WindowGeometry?> captureCurrentWindowAsCustomDefault() async {
    if (_disposed) return null;
    final WindowBoundsSnapshot snapshot;
    try {
      snapshot = await _windowBridge.getBounds();
    } on Object {
      return null;
    }
    if (_disposed) return null;
    final captured = WindowGeometry.tryFromSnapshot(snapshot);
    if (captured == null) return null;
    final next = _mergeMaximizedWithRestored(captured);
    updatePreferences(
      _preferences.copyWith(
        windowStartupPolicy: .customDefault,
        customWindowGeometry: next,
      ),
    );
    return next;
  }

  /// Restores the configured startup window bounds on desktop via the native
  /// `fterm/window` channel, returning `true` when bounds were applied.
  Future<bool> applyStartupWindowGeometry() async {
    if (_disposed) return false;
    final target = _preferences.resolveStartupWindowGeometry();
    if (target == null || !_lifecycle.beginStartupGeometry()) return false;
    try {
      final snapshot = await _windowBridge.setBounds(target.toBoundsRequest());
      return snapshot.supported;
    } on Object {
      return false;
    } finally {
      _lifecycle.endStartupGeometry();
    }
  }

  /// Signals the native desktop runner that the first workspace frame is ready
  /// so a cloaked startup window can be revealed without white flashes.
  Future<bool> revealStartupWindow() async {
    if (_disposed) return false;
    try {
      return await _windowBridge.revealWindow();
    } on Object {
      return false;
    }
  }

  /// Queries live desktop window bounds and persists them into
  /// [FtermPreferences.lastWindowGeometry] when [windowStartupPolicy] is
  /// [WindowStartupPolicy.rememberLast].
  Future<bool> captureAndPersistWindowGeometry({bool flush = false}) async {
    if (_disposed ||
        _lifecycle.isApplyingStartupGeometry ||
        _preferences.windowStartupPolicy != .rememberLast) {
      return false;
    }
    final WindowBoundsSnapshot snapshot;
    try {
      snapshot = await _windowBridge.getBounds();
    } on Object {
      return false;
    }
    if (_disposed || _lifecycle.isApplyingStartupGeometry) return false;
    final captured = WindowGeometry.tryFromSnapshot(snapshot);
    if (captured == null) return false;
    final next = _mergeMaximizedWithRestored(captured);
    if (!captured.maximized) {
      _lastRestoredWindowGeometry = captured;
    }
    if (next != _preferences.lastWindowGeometry) {
      updatePreferences(_preferences.copyWith(lastWindowGeometry: next));
    }
    if (flush) {
      _settingsSaver.flush();
    }
    return true;
  }

  WindowGeometry _mergeMaximizedWithRestored(WindowGeometry captured) {
    if (!captured.maximized) return captured;
    final restored =
        _lastRestoredWindowGeometry ?? _preferences.lastWindowGeometry;
    if (restored == null) return captured;
    return restored.copyWith(maximized: true, dpr: captured.dpr);
  }

  static final RegExp _shellTokenPattern = RegExp(
    r'''(?:"(?:\\.|[^"\\])*"|'[^']*'|\\.|[^\s"'\\])+''',
  );
  static final RegExp _needsShellQuoting = RegExp(r'''[\s"'\\]''');

  /// Parses shell arguments, honoring single quotes, double quotes, and `\` escapes.
  static List<String> parseShellArguments(String raw) => List.unmodifiable([
    for (final match in _shellTokenPattern.allMatches(raw))
      _unquoteShellToken(match[0]!),
  ]);

  /// Formats parsed shell [args] back into a round-trippable input string.
  static String formatShellArguments(List<String> args) =>
      [for (final arg in args) _formatShellArgument(arg)].join(' ');

  static String _formatShellArgument(String arg) {
    if (arg.isEmpty) return '""';
    if (!_needsShellQuoting.hasMatch(arg)) return arg;
    final escaped = arg.replaceAll(r'\', r'\\').replaceAll('"', r'\"');
    return '"$escaped"';
  }

  static String _unquoteShellToken(String token) {
    final out = StringBuffer();
    String? quote;
    for (var i = 0; i < token.length; i++) {
      final ch = token[i];
      if (ch == r'\' && quote != "'" && i + 1 < token.length) {
        out.write(token[++i]);
      } else if (ch == quote) {
        quote = null;
      } else if (quote == null && (ch == '"' || ch == "'")) {
        quote = ch;
      } else {
        out.write(ch);
      }
    }
    return out.toString();
  }

  LocalShellConfig _defaultLocalShellConfig({String? workingDirectory}) =>
      _buildLocalShellConfig(
        executable: _preferences.shellExecutable,
        arguments: _preferences.shellArguments,
        loginShell: _preferences.loginShell,
        workingDirectory: workingDirectory,
      );

  LocalShellConfig _startupLocalShellConfig() {
    final command = launchConfig.initialCommand?.trim();
    if (command == null || command.isEmpty) {
      return _defaultLocalShellConfig();
    }
    return _buildLocalShellConfig(
      executable: command,
      arguments: launchConfig.initialCommandArgs,
      loginShell: false,
      workingDirectory: launchConfig.initialWorkingDirectory,
    );
  }

  LocalShellConfig _buildLocalShellConfig({
    required String? executable,
    required List<String> arguments,
    required bool loginShell,
    String? workingDirectory,
  }) => LocalShellConfig(
    executable: executable,
    arguments: arguments,
    loginShell: loginShell,
    workingDirectory: workingDirectory,
    colorScheme: _platformBrightness,
    maxScrollbackLines: effectiveScrollbackLines,
    allowLocalKittyMedia: _preferences.kittyTempFileMedium,
    allowLocalKittyFiles: _preferences.kittyFileMedium,
    allowLocalKittyShm: _preferences.kittySharedMemoryMedium,
    allowClipboardWrite: _preferences.localClipboardWrite,
    allowClipboardRead: _preferences.localClipboardRead,
  );

  /// Reloads stored settings and preferences synchronously from disk/localStorage.
  bool reloadSettingsFromStorage() {
    if (_disposed) return false;
    _settingsSaver.cancelPending();
    if (_storage case final BatchSettingsStorage batch) {
      batch.invalidateCache();
    }
    _workspaceSettings = loadStoredSettings(
      _storage,
      defaultDockPosition: _workspaceSettings.dockPosition,
    );
    final previousScrollback = _preferences.scrollbackLines;
    final previousWindowsDecorations = _preferences.windowsWindowDecorationMode;
    _preferences = loadStoredPreferences(_storage);
    if (_preferences.scrollbackLines != previousScrollback) {
      _sessionScrollbackOverride = null;
    }
    if (_preferences.windowsWindowDecorationMode !=
        previousWindowsDecorations) {
      _activeWindowsWindowDecorationMode =
          _preferences.windowsWindowDecorationMode;
    }
    _lastRestoredWindowGeometry = _preferences.lastWindowGeometry?.copyWith(
      maximized: false,
    );
    _applyCurrentSettingsToRuntime();
    return true;
  }

  /// Resets all user-configurable workspace settings and preferences back to
  /// factory defaults and persists them to storage.
  ///
  /// Preserves internal release-tracking metadata (such as
  /// [FtermPreferences.lastSeenWhatsNewVersion]) so resetting preferences does
  /// not re-trigger one-time release modals.
  void resetSettingsToDefaults() {
    if (_disposed) return;
    _workspaceSettings = CastWorkspaceSettings.defaults;
    _preferences = FtermPreferences.defaults.copyWith(
      lastSeenWhatsNewVersion: _preferences.lastSeenWhatsNewVersion,
      lastUpdateCheckUtc: _preferences.lastUpdateCheckUtc,
      lastReleaseTagEtag: _preferences.lastReleaseTagEtag,
      cachedReleaseTags: _preferences.cachedReleaseTags,
    );
    _activeWindowsWindowDecorationMode =
        _preferences.windowsWindowDecorationMode;
    _lastRestoredWindowGeometry = null;
    _sessionScrollbackOverride = null;
    _settingsSaver.save(_workspaceSettings);
    _settingsSaver.savePreferences(_preferences);
    _settingsSaver.flush();
    _applyCurrentSettingsToRuntime();
  }

  void _applyCurrentSettingsToRuntime() {
    _lastShaderAssetError = null;
    _lastWallpaperError = null;
    _hasThemePreview = false;
    _previewBaseBrightness = null;
    audioController
      ..setMuted(_preferences.audioMuted)
      ..setVolume(_preferences.audioVolume);
    _syncCachedThemeSnapshots(persist: false);
    _applyColorResolver();
    _scheduleThemeCatalogLoadIfNeeded();
    _shaderParamsByPass = _decodeShaderParamsMap(
      _preferences.customShaderProfileJson,
    );
    if (_preferences.backgroundImagePath case final path?) {
      unawaited(_loadPersistedWallpaper(path));
    } else {
      _shaderController.clearWallpaperImage();
    }
    _rebuildActiveShaderConfig();
    _relatchAllPaneAutoShaders();
    _syncClipboardPolicies();
    _syncKittyLocalMediaPolicies();
    _syncKittyGpuCacheLimits();
    _syncScrollbackLimits();
    _syncAllCliShaderPolicies(syncShaders: false);
    if (_shaderController.backendOverride !=
        _preferences.shaderBackendOverride) {
      unawaited(_shaderController.syncConfig(TerminalShaderConfig.empty));
    }
    unawaited(
      _shaderController.setBackendOverride(
        _preferences.shaderBackendOverride,
        sourceLoader: _loadShaderSourceWithCli,
      ),
    );
    unawaited(_syncActiveShaders());
    _syncLatchedAutoColors();
    _fontSelectionSeq++;
    fontCatalog.syncFromPreferences(_preferences);
    updateViewModel.onPreferencesChanged();
    _notifyChromeChanged();
  }

  /// Synchronizes system dark/light brightness changes onto theme & local shells.
  void setPlatformBrightness(tui.TerminalBrightness brightness) {
    if (_disposed || _platformBrightness == brightness) return;
    _platformBrightness = brightness;
    _syncCachedThemeSnapshots(persist: true);
    if (!_hasThemePreview) {
      _applyColorResolver();
    }
    _notifyChromeChanged();
  }

  /// Tracks foreground window visibility (`false` increments unread bells even
  /// on focused pane, suspends GPU frame watchdogs, and flushes pending
  /// settings writes; `true` unsuspends watchdogs and attempts bounded
  /// automatic recovery from watchdog-triggered shader Emergency Stops).
  void setWorkspaceVisible(bool visible) {
    if (_disposed || _workspaceVisible == visible) return;
    _workspaceVisible = visible;
    _syncWatchdogSuspension();
    if (visible) {
      activeTab?.unreadBellCount = 0;
      focusedPane?.clearBellCount();
      tryAutoResumeShaders();
    } else {
      _settingsSaver.flush();
    }
    _notifyChromeChanged();
  }

  /// Tracks whether the `fterm` OS window currently holds input focus.
  void setWindowFocused(bool focused) {
    if (_disposed || _windowFocused == focused) return;
    _windowFocused = focused;
    if (focused && _workspaceVisible) {
      _resetWatchdogWarmups();
      tryAutoResumeShaders();
    }
    _notifyChromeChanged();
  }

  /// Pauses ambient shader ticks and suspends GPU frame watchdogs across all
  /// panes and shader editors while the host OS window is inside an
  /// interactive move/resize loop (for example Win32 `WM_ENTERSIZEMOVE` or
  /// macOS live resize) so resize stalls cannot trip false Emergency Stops.
  void setWindowSizeMoveActive(bool active) {
    if (_disposed || _windowSizeMoveActive == active) return;
    _windowSizeMoveActive = active;
    _shaderController.setAmbientTicksPaused(active);
    for (final pane in _panes.values) {
      pane.gpuFrameWatchdog.setSuspended(
        active,
        source: _sizeMoveWatchdogSource,
      );
    }
    for (final editor in _editorPanes.values) {
      editor.gpuFrameWatchdog.setSuspended(
        active,
        source: _sizeMoveWatchdogSource,
      );
    }
  }

  void _syncWatchdogSuspension() {
    final suspended = !_workspaceVisible;
    for (final pane in _panes.values) {
      pane.gpuFrameWatchdog.setSuspended(
        suspended,
        source: _visibilityWatchdogSource,
      );
    }
    for (final editor in _editorPanes.values) {
      editor.gpuFrameWatchdog.setSuspended(
        suspended,
        source: _visibilityWatchdogSource,
      );
    }
  }

  void _resetWatchdogWarmups() {
    for (final pane in _panes.values) {
      pane.gpuFrameWatchdog.resetWarmup();
    }
    for (final editor in _editorPanes.values) {
      editor.gpuFrameWatchdog.resetWarmup();
    }
  }

  void _syncClipboardPolicies() {
    final allowLocalWrite = _preferences.localClipboardWrite;
    final allowLocalRead = _preferences.localClipboardRead;
    for (final pane in _panes.values) {
      pane.remotePort?.clipboardPolicy = _workspaceSettings.osc52Policy;
      if (pane.localHost case final ClipboardConfigurablePaneHost host) {
        host.setClipboardPolicy(
          allowWrite: allowLocalWrite,
          allowRead: allowLocalRead,
        );
      }
    }
  }

  void _syncKittyLocalMediaPolicies() {
    final allowTempFiles = _preferences.kittyTempFileMedium;
    final allowFiles = _preferences.kittyFileMedium;
    final allowSharedMemory = _preferences.kittySharedMemoryMedium;
    for (final pane in _panes.values) {
      if (pane.localHost case final KittyMediaConfigurablePaneHost host) {
        host.setKittyLocalMediaPolicy(
          allowTempFiles: allowTempFiles,
          allowSharedMemory: allowSharedMemory,
          allowFiles: allowFiles,
        );
      }
    }
  }

  bool _paneHasUserFullPaneShaders(
    FtermTabState? tab,
    FtermPaneController pane,
  ) {
    final userConfig = tab != null
        ? resolvePaneUserShaderConfig(tab, pane)
        : _activeShaderConfig;
    return userConfig.backgroundPasses.isNotEmpty ||
        userConfig.foregroundPasses.isNotEmpty;
  }

  void _syncCliShaderPolicyForPane(
    FtermPaneController pane, {
    FtermTabState? tab,
  }) {
    final resolvedTab = tab ?? _findTabContainingPane(pane.paneId);
    final prevSuppress = _suppressCliPolicyShaderSync;
    _suppressCliPolicyShaderSync = true;
    try {
      pane.syncCliShaderPolicy(
        policy: pane.isLocal
            ? _preferences.localCliShaderPolicy
            : _preferences.remoteCliShaderPolicy,
        fullPaneMode: _preferences.cliFullPaneShaderMode,
        trustedHashes: _preferences.trustedCliShaderHashes,
        userHasFullPaneShaders: _paneHasUserFullPaneShaders(resolvedTab, pane),
        backendKind: _shaderController.backendKind,
      );
    } finally {
      _suppressCliPolicyShaderSync = prevSuppress;
    }
  }

  void _syncCliShaderPoliciesForTabIfNeeded(FtermTabState tab) {
    for (final paneId in tab.splitTree.paneIds) {
      final pane = _panes[paneId];
      if (pane == null) continue;
      final nextHasUserShaders = _paneHasUserFullPaneShaders(tab, pane);
      if (pane.cliShaderState.userHasFullPaneShaders != nextHasUserShaders) {
        _syncCliShaderPolicyForPane(pane, tab: tab);
      }
    }
  }

  void _syncAllCliShaderPoliciesIfNeeded() {
    for (final tab in _tabs) {
      _syncCliShaderPoliciesForTabIfNeeded(tab);
    }
  }

  void _syncAllCliShaderPolicies({bool syncShaders = true}) {
    for (final pane in _panes.values) {
      _syncCliShaderPolicyForPane(pane);
    }
    if (syncShaders) {
      _syncActiveCliFullPaneShaders();
    }
  }

  FtermTabState? _findTabContainingPane(String paneId) {
    final idx = _findTabIndexContainingPane(paneId);
    return idx >= 0 ? _tabs[idx] : null;
  }

  void _handlePaneCliShaderUiChanged(String _) {
    if (_disposed) return;
    if (!_suppressCliPolicyShaderSync) {
      _syncActiveCliFullPaneShaders();
    }
    _notifyChromeChanged();
  }

  void _handlePaneCliShaderQuarantined(
    String paneId,
    String shaderId,
    String reason,
  ) {
    if (_disposed) return;
    if (_isUserOrDraftShaderId(paneId, shaderId)) {
      triggerShaderEmergencyStop(
        reason: 'Shader "$shaderId" quarantined: $reason',
        autoRecoverable: true,
      );
      return;
    }
    _setStatusBanner('Quarantined CLI shader "$shaderId": $reason');
  }

  bool _isUserOrDraftShaderId(String paneId, String shaderId) {
    final pane = _panes[paneId];
    if (pane != null && pane.cliShaderState.hasCustomShader(shaderId)) {
      return false;
    }
    return _activeShaderConfig.backgroundPasses.any((p) => p.id == shaderId) ||
        _activeShaderConfig.foregroundPasses.any((p) => p.id == shaderId) ||
        _editorPanes.values.any((e) => e.previewPassId == shaderId) ||
        _hasOpenTabOrPaneUserPassId(shaderId);
  }

  bool _hasOpenTabOrPaneUserPassId(String shaderId) {
    for (final tab in _tabs) {
      if (tab.pinnedShader case final pinned?) {
        if (_specContainsPassId(pinned, shaderId)) return true;
        continue;
      }
      if (tab.shaderExplicitlyCleared) continue;
      if (_tabHasAutoUserPassId(tab, shaderId)) return true;
    }
    return false;
  }

  bool _tabHasAutoUserPassId(FtermTabState tab, String shaderId) {
    if (_preferences.tabAutoShaderMode == .off ||
        _preferences.tabAutoShaderRules.isEmpty) {
      return false;
    }
    for (final paneId in tab.splitTree.paneIds) {
      final pane = _panes[paneId];
      final spec = pane != null
          ? resolvePaneShaderState(tab, pane).spec
          : _resolveNonTerminalPaneAutoShader(tab, paneId)?.spec;
      if (spec != null && _specContainsPassId(spec, shaderId)) return true;
    }
    return false;
  }

  static bool _specContainsPassId(TabShaderSpec spec, String shaderId) {
    for (final entry in spec.backgroundChain) {
      if (_passIdForEntry(entry, TerminalShaderStage.background) == shaderId) {
        return true;
      }
    }
    for (final entry in spec.foregroundChain) {
      if (_passIdForEntry(entry, TerminalShaderStage.foreground) == shaderId) {
        return true;
      }
    }
    return false;
  }

  /// Cancels throttled timers and flushes settings immediately (e.g., on pause).
  void flushPendingSettings() {
    if (_disposed) return;
    _settingsSaver.flush();
  }

  FtermPaneController _createPaneController({
    required String paneId,
    required TerminalPort port,
    LocalPaneHost? localHost,
    RemoteSessionRef? remoteSessionRef,
  }) {
    if (port is RemoteTerminalPort) {
      port.clipboardPolicy = _workspaceSettings.osc52Policy;
    }
    if (localHost case final ClipboardConfigurablePaneHost clipHost) {
      clipHost
        ..setClipboardPolicy(
          allowWrite: _preferences.localClipboardWrite,
          allowRead: _preferences.localClipboardRead,
        )
        ..setClipboardReadHandler(
          onRead: (selection) => (selection.contains('c') || selection.isEmpty)
              ? _clipboardReader()
              : null,
          canRead: () => _canPaneReadClipboard(paneId),
        );
    }
    if (localHost case final ScrollbackConfigurablePaneHost scrollHost) {
      scrollHost.setMaxScrollbackLines(effectiveScrollbackLines);
    }
    final isLocalPane = localHost != null;
    final pane = FtermPaneController(
      paneId: paneId,
      port: port,
      colorResolver: _colorResolver,
      localHost: localHost,
      remoteSessionRef: remoteSessionRef,
      resizeDebounce: _resizeDebounce,
      onBell: _handlePaneBell,
      onAudio: _handlePaneAudio,
      onTitleChanged: _handlePaneTitleChanged,
      onClipboard: _handlePaneClipboard,
      onExited: _handlePaneExited,
      onShareChanged: _handlePaneShareChanged,
      onFrameRedrawn: _onFrameRedrawn,
      cliShaderPolicy: isLocalPane
          ? _preferences.localCliShaderPolicy
          : _preferences.remoteCliShaderPolicy,
      cliFullPaneShaderMode: _preferences.cliFullPaneShaderMode,
      trustedCliShaderHashes: _preferences.trustedCliShaderHashes,
      shaderBackend: _shaderController.backend,
      onCliShaderUiChanged: _handlePaneCliShaderUiChanged,
      onCliShaderQuarantined: _handlePaneCliShaderQuarantined,
    );
    pane.syncCliShaderPolicy(
      policy: isLocalPane
          ? _preferences.localCliShaderPolicy
          : _preferences.remoteCliShaderPolicy,
      fullPaneMode: _preferences.cliFullPaneShaderMode,
      trustedHashes: _preferences.trustedCliShaderHashes,
      userHasFullPaneShaders:
          backgroundShaderChain.isNotEmpty || foregroundShaderChain.isNotEmpty,
      backendKind: _shaderController.backendKind,
    );
    if (!_workspaceVisible) {
      pane.gpuFrameWatchdog.setSuspended(
        true,
        source: _visibilityWatchdogSource,
      );
    }
    if (_windowSizeMoveActive) {
      pane.gpuFrameWatchdog.setSuspended(true, source: _sizeMoveWatchdogSource);
    }
    return pane;
  }

  bool _isCanonicalEventPane(String paneId) {
    final pane = _panes[paneId];
    if (pane == null) return false;
    final remoteRef = pane.remoteSessionRef;
    if (remoteRef == null) return true;
    final focused = focusedPane;
    if (focused != null && focused.remoteSessionRef == remoteRef) {
      return focused.paneId == paneId;
    }
    for (final candidate in _panes.values) {
      if (candidate.remoteSessionRef == remoteRef) {
        return candidate.paneId == paneId;
      }
    }
    return false;
  }

  void _handlePaneBell(String paneId) {
    if (_disposed || !_isCanonicalEventPane(paneId)) return;
    _bellEventsCount += 1;
    final tabIdx = _findTabIndexContainingPane(paneId);
    final pan = _computePaneStereoPan(tabIdx, paneId);
    unawaited(audioController.playBell(pan: pan));

    final isForegroundFocused =
        _workspaceVisible &&
        tabIdx >= 0 &&
        tabIdx == activeTabIndex &&
        _tabs[tabIdx].splitTree.focusedPaneId == paneId;
    if (!isForegroundFocused && tabIdx >= 0 && tabIdx < _tabs.length) {
      _tabs[tabIdx].unreadBellCount += 1;
      _notifyChromeChanged();
    }
  }

  void _handlePaneAudio(String paneId, TerminalAudioEvent event) {
    if (_disposed || !_isCanonicalEventPane(paneId)) return;
    final pane = _panes[paneId];
    if (pane == null) return;
    _audioEventsCount += 1;
    if (event case TerminalWaveformQueryAudioEvent(:final requestId)) {
      _handleWaveformQuery(pane, requestId);
      return;
    }
    final tabIdx = _findTabIndexContainingPane(paneId);
    final pan = _computePaneStereoPan(tabIdx, paneId);
    unawaited(
      audioController.handleAudioEvent(
        event,
        scopeKey: _scopeKeyForPane(pane),
        fallbackPan: pan,
      ),
    );
  }

  void _handleWaveformQuery(FtermPaneController pane, int requestId) {
    final isForegroundFocused =
        _workspaceVisible &&
        _windowFocused &&
        focusedPane?.paneId == pane.paneId;
    final remotePort = pane.remotePort;
    if (remotePort != null) {
      final samples = isForegroundFocused
          ? audioController.captureActiveWaveform()
          : null;
      remotePort.sendWaveformReply(requestId, samples ?? Float32List(256));
      return;
    }
    if (!isForegroundFocused || pane.hasExited) return;
    final samples = audioController.captureActiveWaveform();
    if (samples == null) return;
    final encoded = ApcAudioEncoder.encodeWaveformReply(requestId, samples);
    pane.port.sendInput(Uint8List.fromList(utf8.encode(encoded)));
  }

  void _handlePaneTitleChanged(String paneId, String _) {
    if (_disposed) return;
    _titleEventsCount += 1;
    final tabIdx = _findTabIndexContainingPane(paneId);
    if (tabIdx >= 0) {
      final tab = _tabs[tabIdx];
      _latchAutoColorIfNeeded(tab);
      if (_panes[paneId] case final pane?) {
        _reconcilePaneShaderAfterTitleChanged(tab, pane);
      }
    }
    _notifyChromeChanged();
  }

  double _computePaneStereoPan(int tabIdx, String paneId) {
    if (tabIdx != activeTabIndex || tabIdx < 0 || tabIdx >= _tabs.length) {
      return 0.0;
    }
    return _tabs[tabIdx].splitTree.panOf(paneId);
  }

  static Future<String?> _defaultReadHostClipboard() async {
    try {
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      return data?.text;
    } on Object {
      return null;
    }
  }

  static Future<void> _defaultWriteHostClipboard(String text) =>
      Clipboard.setData(ClipboardData(text: text));

  Future<void> _writeHostClipboard(String text) {
    if (_disposed || text.isEmpty) return Future<void>.value();
    return _clipboardWriter(text);
  }

  bool _canPaneReadClipboard(String paneId) {
    if (_disposed || !_preferences.localClipboardRead) return false;
    if (!_workspaceVisible || !_windowFocused) return false;
    return focusedPane?.paneId == paneId;
  }

  void _handlePaneClipboard(String paneId, String selection, String text) {
    if (_disposed || text.isEmpty) return;
    final pane = _panes[paneId];
    if (pane == null) return;
    final allowed = pane.isLocal
        ? _preferences.localClipboardWrite
        : _workspaceSettings.osc52Policy != Osc52ClipboardPolicy.deny;
    if (!allowed) return;
    if (!_workspaceVisible || !_windowFocused) return;
    if (focusedPane?.paneId != paneId) return;
    const maxBytes = CastWorkspaceSettings.defaultMaxOsc52ClipboardBytes;
    if (text.length > maxBytes) return;
    if (text.length * 3 > maxBytes && utf8.encode(text).length > maxBytes) {
      return;
    }
    if (selection.contains('c') || selection.isEmpty) {
      unawaited(
        Clipboard.setData(ClipboardData(text: text)).catchError((_) {}),
      );
    }
  }

  void _handlePaneExited(String paneId, int exitCode) {
    if (_disposed) return;
    final pane = _panes[paneId];
    if (pane != null) {
      if (pane.shareConnectionId != null) {
        pane.shareConnectionId = null;
        _syncOwnedShareSessions();
      }
      _disposeScopeIfUnused(pane, excludingPaneId: paneId, requireLive: true);
    }
    if (_quitOnExitPaneIds.remove(paneId)) {
      late final Future<void> closeFuture;
      closeFuture = _closeQuitOnExitPane(paneId).whenComplete(() {
        if (identical(_activeQuitOnExit, closeFuture)) {
          _activeQuitOnExit = null;
        }
      });
      _activeQuitOnExit = closeFuture;
      unawaited(closeFuture);
      return;
    }
    _notifyChromeChanged();
  }

  bool _isSoleRemainingPane(String paneId) =>
      _tabs.length == 1 &&
      _tabs.single.splitTree.paneIds.length == 1 &&
      _tabs.single.splitTree.paneIds.single == paneId;

  Future<bool> _requestQuitOnExit() async {
    if (_onRequestExit == _defaultRequestExit) {
      final response = await ServicesBinding.instance.exitApplication(
        ui.AppExitType.cancelable,
      );
      return response != ui.AppExitResponse.cancel;
    }
    await _onRequestExit();
    return true;
  }

  Future<void> _closeQuitOnExitPane(String paneId) async {
    final swapGen = _updateSwapGeneration;
    var exitRequested = false;
    if (_isSoleRemainingPane(paneId)) {
      _quitOnExitPending = true;
    }
    try {
      await _runBestEffortQuitStep(
        () => _closePaneInternal(paneId, force: true),
      );
      if (_disposed || _tabs.isNotEmpty || _updateSwapGeneration != swapGen) {
        return;
      }
      _quitOnExitPending = true;
      await _runBestEffortQuitStep(_settingsSaver.flushAsync);
      if (_disposed || _tabs.isNotEmpty || _updateSwapGeneration != swapGen) {
        return;
      }
      try {
        exitRequested = await _requestQuitOnExit();
      } on Object catch (_) {}
    } finally {
      if (!exitRequested) {
        _quitOnExitPending = false;
      }
    }
  }

  Future<void> _runBestEffortQuitStep(Future<void> Function() step) async {
    try {
      await step();
    } on Object catch (_) {}
  }

  void _handlePaneShareChanged() {
    if (_disposed) return;
    final latestError = _syncPaneShareOwnershipAndErrors();
    _applyShareStatusBanner(latestError);
    _notifyChromeChanged();
  }

  String? _syncPaneShareOwnershipAndErrors() {
    _syncOwnedShareSessions();
    String? latestError;
    for (final pane in _panes.values) {
      final snap = pane.localHost?.shareSnapshot;
      if (snap == null) continue;
      final error = snap.errorMessage;
      if (snap.state != LocalShareState.live &&
          error != null &&
          error.isNotEmpty) {
        latestError = error;
      }
    }
    return latestError;
  }

  void _syncOwnedShareSessions() {
    final byConnection = <RelayConnectionId, Set<SessionId>>{};
    for (final pane in _panes.values) {
      final snap = pane.localHost?.shareSnapshot;
      if (snap == null || snap.state == .unshared) continue;
      final sessionId = snap.sessionId;
      final connId = pane.shareConnectionId ?? relayManager.primaryConnectionId;
      if (sessionId == null || connId == null) continue;
      (byConnection[connId] ??= <SessionId>{}).add(sessionId);
    }
    for (final conn in relayManager.connections) {
      relayManager.setOwnedShareSessions(
        conn.id,
        byConnection[conn.id] ?? const <SessionId>{},
      );
    }
  }

  void _applyShareStatusBanner(String? latestError) {
    if (latestError == null) {
      _lastLoggedShareError = null;
      if (_statusBanner?.startsWith('Share failed: ') ?? false) {
        _statusBanner = null;
      }
      return;
    }
    _statusBanner = 'Share failed: $latestError';
    if (latestError != _lastLoggedShareError) {
      _lastLoggedShareError = latestError;
      diagnosticLog.record(DiagnosticEventKind.localShareFailed);
    }
  }

  void _onUpdateCoarseStateChanged() {
    if (_disposed) return;
    final isError = updateViewModel.status == UpdateStatus.error;
    if (isError && !_lastUpdateWasError) {
      diagnosticLog.record(DiagnosticEventKind.updateError);
    }
    _lastUpdateWasError = isError;
    _notifyChromeChanged();
  }

  void _onRelayManagerChanged() {
    if (_disposed) return;
    final current = relayManager.aggregateConnectionState;
    final becameAuthenticated =
        current == .authenticated && _lastAggregateRelayState != .authenticated;
    _lastAggregateRelayState = current;
    if (becameAuthenticated) {
      _lastConnectError = null;
      _statusBanner = null;
      if (!localHostDriver.isSupported && activeOverlay == .connect) {
        dismissOverlay();
      }
    }
    _notifyChromeChanged();
  }

  void _onRelayDisconnected(RelayConnectionId connectionId) {
    if (_disposed) return;
    _cancelPendingSpawnsForConnection(connectionId);
    diagnosticLog.record(DiagnosticEventKind.relayDisconnected);
  }

  void _onRelayAuthFailed(RelayConnectionId connectionId, String message) {
    if (_disposed) return;
    diagnosticLog.record(DiagnosticEventKind.relayAuthFailed);
    _cancelPendingSpawnsForConnection(connectionId);
    _lastConnectError = null;
    _statusBanner = message;
    if (!localHostDriver.isSupported) {
      setOverlay(.connect);
    }
    _notifyChromeChanged();
  }

  void _onRelayProtocolError(
    RelayConnectionId connectionId,
    String code,
    String message,
  ) {
    if (_disposed) return;
    if (code == 'spawn_rejected') {
      final idx = _pendingRemoteSpawns.indexWhere(
        (p) => p.connectionId == connectionId,
      );
      if (idx >= 0) {
        _pendingRemoteSpawns.removeAt(idx).timeoutTimer.cancel();
      }
    }
    diagnosticLog.record(DiagnosticEventKind.relayProtocolError);
  }

  void _onRelayManagerError(RelayConnectionId connectionId, String message) {
    if (_disposed) return;
    _setStatusBanner(message);
  }

  void _onRelayUploadError(RelayConnectionId connectionId, String message) {
    if (_disposed) return;
    diagnosticLog.record(DiagnosticEventKind.fileUploadFailed);
    _setStatusBanner(message);
  }

  void _onRelayDirectoryUpdated(
    RelayConnectionId connectionId,
    List<SessionSummary> sessions,
  ) {
    if (_disposed) return;
    _lastConnectError = null;
    if (!localHostDriver.isSupported && !_webResumeReconciled) {
      _reconcileWebWorkspaceResume(connectionId);
    }
    _fulfillPendingRemoteSpawns(connectionId);
    if (!localHostDriver.isSupported) {
      _syncAutoRemoteTabs();
      _persistWebWorkspaceResumeSnapshot();
    }
    _notifyChromeChanged();
  }

  void _fulfillPendingRemoteSpawns(RelayConnectionId connectionId) {
    if (_pendingRemoteSpawns.isEmpty) return;
    for (final entry in availableRemoteSessions) {
      if (entry.connectionId != connectionId) continue;
      final ref = (
        connectionId: entry.connectionId,
        sessionId: entry.session.id,
      );
      if (_findTabIndexForSession(ref) >= 0) continue;
      final matchIndex = _pendingRemoteSpawns.indexWhere(
        (pending) =>
            pending.connectionId == connectionId &&
            !pending.baselineSessionIds.contains(entry.session.id),
      );
      if (matchIndex < 0) continue;
      final pending = _pendingRemoteSpawns.removeAt(matchIndex);
      pending.timeoutTimer.cancel();
      _attachSpawnedRemoteSession(ref, pending);
      if (_pendingRemoteSpawns.isEmpty) break;
    }
  }

  void _attachSpawnedRemoteSession(
    RemoteSessionRef ref,
    _PendingRemoteSpawn pending,
  ) {
    _dismissedRemoteSessions.remove(ref);
    final targetPaneId = pending.targetPaneId;
    final splitAxis = pending.splitAxis;
    if (targetPaneId != null && splitAxis != null) {
      final tabIdx = _findTabIndexContainingPane(targetPaneId);
      if (tabIdx >= 0) {
        final tab = _tabs[tabIdx];
        final newPaneId = _allocatePaneId();
        final newPane = _createPaneController(
          paneId: newPaneId,
          port: relayManager.openTerminalPort(ref),
          remoteSessionRef: ref,
        );
        _panes[newPaneId] = newPane;
        tab.splitTree = tab.splitTree.splitPane(
          targetPaneId: targetPaneId,
          newPaneId: newPaneId,
          axis: splitAxis,
        );
        _attachNewPaneAutoShader(tab, newPane);
        _activeTabIndex = tabIdx;
        _syncFocusedPaneStates();
        _persistWebWorkspaceResumeSnapshot();
        return;
      }
    }
    openRemoteSessionTab(ref);
  }

  void _cancelPendingSpawnsForPane(String paneId) {
    _pendingRemoteSpawns.removeWhere((pending) {
      if (pending.targetPaneId != paneId) return false;
      pending.timeoutTimer.cancel();
      return true;
    });
  }

  void _cancelPendingSpawnsForConnection(RelayConnectionId connectionId) {
    _pendingRemoteSpawns.removeWhere((pending) {
      if (pending.connectionId != connectionId) return false;
      pending.timeoutTimer.cancel();
      return true;
    });
  }

  void _cancelAllPendingRemoteSpawns() {
    for (final pending in _pendingRemoteSpawns) {
      pending.timeoutTimer.cancel();
    }
    _pendingRemoteSpawns.clear();
  }

  Set<String> _collectLiveSessionIds(RelayConnectionId connectionId) => {
    for (final entry in availableRemoteSessions)
      if (entry.connectionId == connectionId) entry.session.id.value,
  };

  void _reconcileWebWorkspaceResume(RelayConnectionId connectionId) {
    _webResumeReconciled = true;
    final snapshot = _pendingWebResumeSnapshot;
    _pendingWebResumeSnapshot = WebWorkspaceResumeSnapshot.empty;
    if (snapshot.isEmpty) return;
    if (snapshot.serverUrl.isNotEmpty &&
        snapshot.serverUrl != '$activeRelayUri') {
      return;
    }

    final liveIds = _collectLiveSessionIds(connectionId);
    for (final dismissed in snapshot.dismissedSessionIds) {
      if (liveIds.contains(dismissed)) {
        _dismissedRemoteSessions.add((
          connectionId: connectionId,
          sessionId: SessionId(dismissed),
        ));
      }
    }
    if (_tabs.isNotEmpty || snapshot.tabs.isEmpty) return;

    int? restoredActiveIndex;
    for (var i = 0; i < snapshot.tabs.length; i++) {
      final tab = _materializeResumeTab(
        connectionId,
        snapshot.tabs[i],
        liveIds,
      );
      if (tab == null) continue;
      if (i == snapshot.activeTabIndex) {
        restoredActiveIndex = _tabs.length;
      }
      _tabs.add(tab);
    }
    if (_tabs.isNotEmpty) {
      _activeTabIndex = (restoredActiveIndex ?? snapshot.activeTabIndex).clamp(
        0,
        _tabs.length - 1,
      );
      _syncAllCliShaderPoliciesIfNeeded();
      _syncActiveShadersIfPassSetChanged();
      _syncFocusedPaneStates();
    }
  }

  FtermTabState? _materializeResumeTab(
    RelayConnectionId connectionId,
    WebTabResumeState savedTab,
    Set<String> liveIds,
  ) {
    final pruned = _pruneResumeNode(savedTab.root, liveIds);
    if (pruned == null) return null;
    final leafPaneIds = <String>[];
    final rootNode = _buildSplitTreeNodeFromResume(
      connectionId,
      pruned,
      leafPaneIds,
    );
    final focusIdx = _remapFocusedLeafIndex(
      savedTab.sessionIds,
      savedTab.focusedLeafIndex,
      liveIds,
      leafPaneIds.length,
    );
    final tab = FtermTabState(
      tabId: _allocateTabId(),
      splitTree: SplitTreeModel(
        root: rootNode,
        focusedPaneId: leafPaneIds[focusIdx],
      ),
      pinnedTitle: savedTab.pinnedTitle,
      colorName: savedTab.colorName,
      customColorArgb: savedTab.customColorArgb,
      colorExplicitlyCleared: savedTab.colorExplicitlyCleared,
      pinnedShader: savedTab.pinnedShader,
      shaderExplicitlyCleared: savedTab.shaderExplicitlyCleared,
    );
    _latchAutoColorIfNeeded(tab);
    _latchTabPaneAutoShaders(tab);
    return tab;
  }

  static int _remapFocusedLeafIndex(
    List<String> originalSessionIds,
    int savedFocusIndex,
    Set<String> liveIds,
    int survivingCount,
  ) {
    final targetIndex = savedFocusIndex.clamp(0, originalSessionIds.length - 1);
    var survivingBefore = 0;
    for (var i = 0; i < targetIndex; i++) {
      if (liveIds.contains(originalSessionIds[i])) {
        survivingBefore += 1;
      }
    }
    return survivingBefore.clamp(0, survivingCount - 1);
  }

  SplitTreeNode _buildSplitTreeNodeFromResume(
    RelayConnectionId connectionId,
    WebResumeSplitNode node,
    List<String> leafPaneIds,
  ) => switch (node) {
    WebResumePaneLeaf(:final sessionId) => _materializeResumeLeaf((
      connectionId: connectionId,
      sessionId: SessionId(sessionId),
    ), leafPaneIds),
    WebResumeSplitBranch(
      :final axis,
      :final ratio,
      :final first,
      :final second,
    ) =>
      SplitNode(
        splitId: _allocateResumeSplitId(),
        axis: axis,
        ratio: ratio,
        first: _buildSplitTreeNodeFromResume(connectionId, first, leafPaneIds),
        second: _buildSplitTreeNodeFromResume(
          connectionId,
          second,
          leafPaneIds,
        ),
      ),
  };

  PaneLeaf _materializeResumeLeaf(
    RemoteSessionRef ref,
    List<String> leafPaneIds,
  ) {
    _dismissedRemoteSessions.remove(ref);
    final paneId = _allocatePaneId();
    _panes[paneId] = _createPaneController(
      paneId: paneId,
      port: relayManager.openTerminalPort(ref),
      remoteSessionRef: ref,
    );
    leafPaneIds.add(paneId);
    return PaneLeaf(paneId);
  }

  WebResumeSplitNode? _pruneResumeNode(
    WebResumeSplitNode node,
    Set<String> liveIds,
  ) => switch (node) {
    WebResumePaneLeaf(:final sessionId) =>
      liveIds.contains(sessionId) ? node : null,
    WebResumeSplitBranch(
      :final axis,
      :final ratio,
      :final first,
      :final second,
    ) =>
      _combineResumeBranches(
        axis: axis,
        ratio: ratio,
        first: _pruneResumeNode(first, liveIds),
        second: _pruneResumeNode(second, liveIds),
      ),
  };

  static WebResumeSplitNode? _combineResumeBranches({
    required SplitAxis axis,
    required double ratio,
    required WebResumeSplitNode? first,
    required WebResumeSplitNode? second,
  }) {
    if (first == null) return second;
    if (second == null) return first;
    return WebResumeSplitBranch(
      axis: axis,
      ratio: ratio,
      first: first,
      second: second,
    );
  }

  void _persistWebWorkspaceResumeSnapshot() {
    if (_disposed || localHostDriver.isSupported || !_webResumeReconciled) {
      return;
    }
    saveWebWorkspaceResumeSnapshot(
      _storage,
      _buildWebWorkspaceResumeSnapshot(),
    );
  }

  WebWorkspaceResumeSnapshot _buildWebWorkspaceResumeSnapshot() {
    final savedTabs = <WebTabResumeState>[];
    var mappedActiveIndex = 0;
    for (var i = 0; i < _tabs.length; i++) {
      final saved = _captureResumeTab(_tabs[i]);
      if (saved == null) continue;
      if (i == _activeTabIndex) {
        mappedActiveIndex = savedTabs.length;
      }
      savedTabs.add(saved);
    }
    return WebWorkspaceResumeSnapshot(
      serverUrl: '$activeRelayUri',
      tabs: savedTabs,
      activeTabIndex: savedTabs.isEmpty
          ? 0
          : mappedActiveIndex.clamp(0, savedTabs.length - 1),
      dismissedSessionIds: <String>{
        for (final ref in _dismissedRemoteSessions) ref.sessionId.value,
      },
    );
  }

  WebTabResumeState? _captureResumeTab(FtermTabState tab) {
    final captured = _captureResumeNode(tab.splitTree.root);
    if (captured == null) return null;
    final leafPaneIds = <String>[
      for (final paneId in tab.splitTree.paneIds)
        if (_panes[paneId]?.remoteSessionRef != null) paneId,
    ];
    final focusIdx = leafPaneIds.indexOf(tab.splitTree.focusedPaneId);
    return WebTabResumeState(
      root: captured,
      focusedLeafIndex: focusIdx < 0 ? 0 : focusIdx,
      pinnedTitle: tab.pinnedTitle,
      colorName: tab.colorName,
      customColorArgb: tab.customColorArgb,
      colorExplicitlyCleared: tab.colorExplicitlyCleared,
      pinnedShader: tab.pinnedShader,
      shaderExplicitlyCleared: tab.shaderExplicitlyCleared,
    );
  }

  WebResumeSplitNode? _captureResumeNode(SplitTreeNode node) => switch (node) {
    PaneLeaf(:final paneId) => switch (_panes[paneId]?.remoteSessionRef) {
      final ref? => WebResumePaneLeaf(ref.sessionId.value),
      null => null,
    },
    SplitNode(:final axis, :final ratio, :final first, :final second) =>
      _combineResumeBranches(
        axis: axis,
        ratio: ratio,
        first: _captureResumeNode(first),
        second: _captureResumeNode(second),
      ),
  };

  void _syncAutoRemoteTabs() {
    final entries = availableRemoteSessions;
    for (final entry in entries) {
      final ref = (
        connectionId: entry.connectionId,
        sessionId: entry.session.id,
      );
      if (_dismissedRemoteSessions.contains(ref)) continue;
      if (_findTabIndexForSession(ref) >= 0) continue;
      final port = relayManager.openTerminalPort(ref);
      final paneId = _allocatePaneId();
      final pane = _createPaneController(
        paneId: paneId,
        port: port,
        remoteSessionRef: ref,
      );
      _panes[paneId] = pane;
      final tab = FtermTabState(
        tabId: _allocateTabId(),
        splitTree: SplitTreeModel.single(paneId),
      );
      _tabs.add(tab);
      _latchAutoColorIfNeeded(tab);
      _attachNewPaneAutoShader(tab, pane);
    }
    if (_tabs.isNotEmpty) {
      _activeTabIndex = _activeTabIndex.clamp(0, _tabs.length - 1);
      _syncFocusedPaneStates();
    }
  }

  void _syncFocusedPaneStates() {
    final currentTab = activeTab;
    final activePaneId = currentTab?.splitTree.focusedPaneId;
    for (final MapEntry(key: id, value: pane) in _panes.entries) {
      pane.setFocused(id == activePaneId && _workspaceVisible);
    }
    for (final MapEntry(key: id, value: editor) in _editorPanes.entries) {
      editor.setFocused(id == activePaneId && _workspaceVisible);
    }
  }

  void _onThemeCatalogChanged() {
    if (_disposed) return;
    _syncCachedThemeSnapshots(persist: true);
    if (!_hasThemePreview) {
      final settings = _workspaceSettings.themeSettings;
      final nextTheme = settings.resolveActiveTheme(
        _platformBrightness,
        themeLookup: (id) => _resolveThemeById(
          id,
          preferences: _preferences,
          catalog: themeCatalog,
        ),
      );
      if (nextTheme != _colorResolver.theme ||
          settings != _colorResolver.settings) {
        _applyColorResolverInstance(
          TerminalColorResolver(theme: nextTheme, settings: settings),
          notifyHostColorScheme:
              nextTheme.brightness != _colorResolver.theme.brightness,
        );
      }
    }
    _notifyChromeChanged();
  }

  void _scheduleThemeCatalogLoadIfNeeded() {
    if (_disposed || themeCatalog.isLoaded || themeCatalog.isLoading) return;
    final settings = _workspaceSettings.themeSettings;
    if (_slotNeedsCatalogLoad(
          settings.darkThemeId,
          _preferences.cachedDarkTheme,
        ) ||
        _slotNeedsCatalogLoad(
          settings.lightThemeId,
          _preferences.cachedLightTheme,
        )) {
      unawaited(themeCatalog.ensureLoaded());
    }
  }

  static bool _slotNeedsCatalogLoad(
    String rawId,
    tui.TerminalColorTheme? cached,
  ) {
    final canonicalId = canonicalizeThemeId(rawId);
    if (ThemeCatalogController.isCoreBuiltInId(canonicalId)) return false;
    if (canonicalId.startsWith('user:')) return true;
    return cached == null || cached.id != canonicalId;
  }

  bool _syncCachedThemeSnapshots({required bool persist}) {
    final settings = _workspaceSettings.themeSettings;
    final nextDark = _reconcileCachedSlot(
      settings.darkThemeId,
      _preferences.cachedDarkTheme,
    );
    final nextLight = _reconcileCachedSlot(
      settings.lightThemeId,
      _preferences.cachedLightTheme,
    );
    if (nextDark == _preferences.cachedDarkTheme &&
        nextLight == _preferences.cachedLightTheme) {
      return false;
    }
    _preferences = _preferences.copyWith(
      cachedDarkTheme: nextDark,
      clearCachedDarkTheme: nextDark == null,
      cachedLightTheme: nextLight,
      clearCachedLightTheme: nextLight == null,
    );
    if (persist) {
      _settingsSaver.savePreferences(_preferences);
    }
    return true;
  }

  tui.TerminalColorTheme? _reconcileCachedSlot(
    String rawId,
    tui.TerminalColorTheme? currentCached,
  ) {
    final canonicalId = canonicalizeThemeId(rawId);
    if (ThemeCatalogController.isCoreBuiltInId(canonicalId)) return null;
    if (themeCatalog.byId(canonicalId) case final entry?) {
      return entry.theme;
    }
    if (!themeCatalog.isSourceLoadedFor(canonicalId)) {
      return currentCached != null && currentCached.id == canonicalId
          ? currentCached
          : null;
    }
    return null;
  }

  void _applyColorResolver() {
    _applyColorResolverInstance(
      _buildColorResolver(
        _workspaceSettings.themeSettings,
        _platformBrightness,
        preferences: _preferences,
        catalog: themeCatalog,
      ),
      notifyHostColorScheme: true,
    );
  }

  void _applyColorResolverInstance(
    TerminalColorResolver nextResolver, {
    required bool notifyHostColorScheme,
  }) {
    _colorResolver = nextResolver;
    for (final pane in _panes.values) {
      pane.setColorResolver(
        nextResolver,
        notifyHostColorScheme: notifyHostColorScheme,
      );
    }
    for (final editor in _editorPanes.values) {
      editor.setTheme(nextResolver.theme);
    }
  }

  int _findTabIndexForSession(RemoteSessionRef ref) {
    for (var i = 0; i < _tabs.length; i++) {
      for (final paneId in _tabs[i].splitTree.paneIds) {
        if (_panes[paneId]?.remoteSessionRef == ref) {
          return i;
        }
      }
    }
    return -1;
  }

  int _findTabIndexContainingPane(String paneId) {
    for (var i = 0; i < _tabs.length; i++) {
      if (_tabs[i].splitTree.containsPane(paneId)) return i;
    }
    return -1;
  }

  void _setStatusBanner(String message) {
    _statusBanner = message;
    _notifyChromeChanged();
  }

  void _notifyChromeChanged() {
    if (_disposed) return;
    _chromeNotifier.emitChange();
    notifyListeners();
  }

  static String _allocatePaneId() => 'pane-${++_idCounter}';
  static String _allocateTabId() => 'tab-${++_idCounter}';
  static String _allocateResumeSplitId() => 'resume-split-${++_idCounter}';

  void _disposeStateMachines() {
    _overlayMachine.dispose();
    _shaderGuard.dispose();
  }

  @override
  Future<void> dispose() async {
    if (!_lifecycle.tryDispose()) return;
    _folderNoticeTimer?.cancel();
    _folderNoticeTimer = null;
    _inFlightFolderOpens.clear();
    _cancelAllPendingRemoteSpawns();
    relayManager.cancelAllUploads();
    updateViewModel.dispose();
    aboutViewModel.dispose();
    fontCatalog.dispose();
    _automationPointerDispatcher = null;
    _automationDriver.removeListener(_onAutomationDriverChanged);
    await _automationDriver.setEnabled(false);
    _automationDriver.dispose();
    themeCatalog.removeListener(_onThemeCatalogChanged);
    themeCatalog.dispose();
    final shaderWatchSubscription = _shaderWatchSubscription;
    _shaderWatchSubscription = null;
    _shaderController.removeListener(_onShaderControllerChanged);
    _disposeOwnedSubsystems();
    _settingsSaver.dispose();
    if (shaderWatchSubscription != null) {
      unawaited(shaderWatchSubscription.cancel());
    }
    await _settingsSaver.flushAsync();
    final activePanes = [..._panes.values];
    final activeEditors = [..._editorPanes.values];
    _panes.clear();
    _editorPanes.clear();
    _pendingEditorShaderNames.clear();
    _latchedPaneAutoShaders.clear();
    _latchedPaneAutoShaderPatterns.clear();
    _tabs.clear();
    _quitOnExitPaneIds.clear();
    for (final editor in activeEditors) {
      _disposeEditorPane(editor);
    }
    await [
      _disposePanesAndHost(activePanes),
      audioController.dispose(),
      relayManager.dispose(),
      if (_injectedRepository case final repo?
          when !_consumedInjectedRepository)
        repo.dispose(),
    ].wait;
    _chromeNotifier.dispose();
    super.dispose();
  }

  void _disposeOwnedSubsystems() {
    if (_ownsShaderProfileStore) {
      _shaderProfileStore.dispose();
    }
    if (_ownsShaderController) {
      _shaderController.dispose();
    }
    if (_ownsTraceRecorder) {
      traceRecorder.dispose();
    }
    if (_ownsDiagnosticLog) {
      diagnosticLog.dispose();
    }
  }

  Future<void> _disposePanesAndHost(
    List<FtermPaneController> activePanes,
  ) async {
    try {
      await Future.wait([
        for (final pane in activePanes) pane.dispose(disposePort: true),
      ]);
    } finally {
      await localHostDriver.dispose();
    }
  }
}
