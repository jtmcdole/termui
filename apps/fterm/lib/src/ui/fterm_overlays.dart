import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_selector/file_selector.dart' show XTypeGroup, openFile;
import 'package:flutter/foundation.dart' show TargetPlatform, listEquals;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as path;
import 'package:termui/termui.dart' as tui;
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../commands/shortcut_catalog.dart';
import '../file_drop_bridge.dart';
import '../font_loader.dart';
import '../launch_config.dart';
import '../workspace/fterm_workspace_controller.dart';
import '../workspace/split_tree_model.dart';
import 'fterm_about_overlay.dart';
import 'fterm_feedback_overlay.dart';
import 'fterm_thanks_overlay.dart';
import 'palette/fterm_command_palette_overlay.dart';
import 'settings/fterm_settings_overlay.dart';
import 'settings/settings_primitives.dart';
import 'whats_new_catalog.dart';

/// Async file picker callback returning a selected PEM/CRT/CER CA bundle path
/// or `null` when the user cancels.
typedef TlsCaFilePicker = Future<String?> Function({String? initialDirectory});

/// Opens the native OS file picker filtered for TLS CA certificate files.
Future<String?> pickTlsCaCertificatePath({String? initialDirectory}) async {
  const certGroup = XTypeGroup(
    label: 'TLS CA Certificates',
    extensions: <String>['pem', 'crt', 'cer'],
  );
  const allFilesGroup = XTypeGroup(label: 'All files');
  final picked = await openFile(
    acceptedTypeGroups: const <XTypeGroup>[certGroup, allFilesGroup],
    initialDirectory: initialDirectory,
    confirmButtonText: 'Select CA',
  );
  return picked?.path;
}

/// Modal overlays rendered over the terminal workspace when [FtermOverlay] !=
/// [FtermOverlay.none].
final class FtermOverlayHost extends StatelessWidget {
  /// Backing workspace coordinator.
  final FtermWorkspaceController workspace;

  /// External URL launcher invoked for release links.
  final UrlOpener onOpenUrl;

  /// Native file picker invoked from the Connect overlay for custom TLS CA certs.
  final TlsCaFilePicker onPickTlsCaFile;

  /// Whether this host renders in Web mode (hides native desktop update UI).
  final bool isWeb;

  /// Optional platform override forwarded to platform-aware modal tabs.
  final TargetPlatform? platformOverride;

  /// Optional callback capturing the active terminal pane as a [ui.Image]
  /// (ownership transfers to the caller for annotation and disposal).
  final Future<ui.Image?> Function()? onCaptureScreenshot;

  /// Creates the active modal overlay layer, or `SizedBox.shrink()` when idle.
  const FtermOverlayHost({
    super.key,
    required this.workspace,
    this.onOpenUrl = openExternalUrl,
    this.onPickTlsCaFile = pickTlsCaCertificatePath,
    this.isWeb = false,
    this.platformOverride,
    this.onCaptureScreenshot,
  });

  @override
  Widget build(BuildContext context) {
    final overlay = workspace.activeOverlay;
    if (overlay == FtermOverlay.none) {
      return const SizedBox.shrink();
    }
    final theme = workspace.activeTerminalTheme;
    final palette = FtermOverlayPalette.fromTerminalTheme(theme);
    final (maxWidth, maxHeight) = switch (overlay) {
      FtermOverlay.settings => (820.0, 620.0),
      FtermOverlay.licenses => (680.0, 560.0),
      FtermOverlay.about => (540.0, 560.0),
      FtermOverlay.thanks => (540.0, 520.0),
      FtermOverlay.feedback => (560.0, 620.0),
      FtermOverlay.whatsNew => (580.0, 580.0),
      FtermOverlay.help => (560.0, 620.0),
      FtermOverlay.connect => (540.0, 620.0),
      FtermOverlay.commandPalette => (620.0, 420.0),
      _ => (520.0, 540.0),
    };
    final isCommandPalette = overlay == FtermOverlay.commandPalette;
    final dismissOnScrimTap =
        overlay == FtermOverlay.about ||
        overlay == FtermOverlay.thanks ||
        overlay == FtermOverlay.whatsNew ||
        isCommandPalette;
    final scrimColor = switch (overlay) {
      FtermOverlay.commandPalette => Colors.transparent,
      FtermOverlay.whatsNew => const Color(0x4D000000),
      _ => const Color(0x99000000),
    };

    return _ModalFocusGuard(
      overlay: overlay,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(
            child: GestureDetector(
              key: const ValueKey('fterm-overlay-scrim'),
              behavior: HitTestBehavior.opaque,
              onTap: dismissOnScrimTap ? workspace.dismissOverlay : null,
              child: ColoredBox(color: scrimColor),
            ),
          ),
          Align(
            alignment: isCommandPalette
                ? Alignment.topCenter
                : Alignment.center,
            child: Padding(
              padding: isCommandPalette
                  ? const EdgeInsets.fromLTRB(16, 36, 16, 16)
                  : const EdgeInsets.all(16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: maxWidth,
                  maxHeight: maxHeight,
                ),
                child: Material(
                  key: ValueKey('fterm-overlay-${overlay.name}'),
                  color: palette.surface,
                  elevation: 16,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8),
                    side: BorderSide(color: palette.border),
                  ),
                  child: DefaultTextStyle(
                    style: TextStyle(
                      color: palette.foreground,
                      fontFamily: castPrimaryFontFamily,
                      fontSize: 12,
                    ),
                    child: switch (overlay) {
                      FtermOverlay.none => const SizedBox.shrink(),
                      FtermOverlay.connect => _ConnectOverlay(
                        workspace: workspace,
                        palette: palette,
                        onPickTlsCaFile: onPickTlsCaFile,
                      ),
                      FtermOverlay.sessionPicker => _SessionPickerOverlay(
                        workspace: workspace,
                        palette: palette,
                      ),
                      FtermOverlay.settings => FtermSettingsOverlay(
                        workspace: workspace,
                        palette: palette,
                        onOpenUrl: onOpenUrl,
                        isWeb: isWeb,
                        platformOverride: platformOverride,
                      ),
                      FtermOverlay.stats => _StatsOverlay(
                        workspace: workspace,
                        palette: palette,
                      ),
                      FtermOverlay.rename => _RenameOverlay(
                        workspace: workspace,
                        palette: palette,
                      ),
                      FtermOverlay.help => _HelpOverlay(
                        workspace: workspace,
                        palette: palette,
                      ),
                      FtermOverlay.about => FtermAboutOverlay(
                        workspace: workspace,
                        palette: palette,
                        onOpenUrl: onOpenUrl,
                      ),
                      FtermOverlay.licenses => FtermLicensesOverlay(
                        workspace: workspace,
                        palette: palette,
                      ),
                      FtermOverlay.thanks => FtermThanksOverlay(
                        workspace: workspace,
                        palette: palette,
                        onOpenUrl: onOpenUrl,
                      ),
                      FtermOverlay.feedback => FtermFeedbackOverlay(
                        workspace: workspace,
                        palette: palette,
                        onOpenUrl: onOpenUrl,
                        isWeb: isWeb,
                        onCaptureScreenshot: onCaptureScreenshot,
                      ),
                      FtermOverlay.fileUpload => _FileUploadOverlay(
                        workspace: workspace,
                        palette: palette,
                      ),
                      FtermOverlay.whatsNew => _WhatsNewOverlay(
                        workspace: workspace,
                        palette: palette,
                        isWeb: isWeb,
                      ),
                      FtermOverlay.commandPalette => FtermCommandPaletteOverlay(
                        workspace: workspace,
                        palette: palette,
                        isWeb: isWeb,
                        platformOverride: platformOverride,
                      ),
                    },
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

final class _ModalFocusGuard extends StatefulWidget {
  final FtermOverlay overlay;
  final Widget child;

  const _ModalFocusGuard({required this.overlay, required this.child});

  @override
  State<_ModalFocusGuard> createState() => _ModalFocusGuardState();
}

final class _ModalFocusGuardState extends State<_ModalFocusGuard> {
  final FocusScopeNode _scopeNode = FocusScopeNode(
    debugLabel: 'fterm-modal-scope',
  );

  @override
  void initState() {
    super.initState();
    _scheduleFocusRequest();
  }

  @override
  void didUpdateWidget(_ModalFocusGuard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overlay != widget.overlay) {
      _scheduleFocusRequest();
    }
  }

  void _scheduleFocusRequest() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _scopeNode.hasFocus) return;
      _scopeNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _scopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) =>
      FocusScope(node: _scopeNode, autofocus: true, child: widget.child);
}

/// Overlay surface colors derived from the active [tui.TerminalColorTheme].
final class FtermOverlayPalette {
  /// Primary modal surface background color.
  final Color surface;

  /// Elevated secondary panel background color.
  final Color surfaceAlt;

  /// Primary text and icon color.
  final Color foreground;

  /// Secondary muted caption and label color.
  final Color muted;

  /// Accent color for links, selections, and active badges.
  final Color accent;

  /// Subtle 1px modal and card outline color.
  final Color border;

  /// Destructive/error foreground color.
  final Color danger;

  /// Warning/caution foreground and border color.
  final Color warning;

  /// Creates an immutable [FtermOverlayPalette].
  const FtermOverlayPalette({
    required this.surface,
    required this.surfaceAlt,
    required this.foreground,
    required this.muted,
    required this.accent,
    required this.border,
    required this.danger,
    this.warning = const Color(0xFFE0AF68),
  });

  /// Derives overlay colors from [theme], clamping [foreground], [accent],
  /// [danger], and [warning] to WCAG AA (`>= 4.5:1`) and opaque [muted] to
  /// `>= 3.0:1` against both [surface] and [surfaceAlt].
  factory FtermOverlayPalette.fromTerminalTheme(tui.TerminalColorTheme theme) {
    final bg = Color(theme.background.argb);
    final rawFg = Color(theme.foreground.argb);
    final rawAccent = Color(theme.resolveAnsi256(4).argb);
    final rawDanger = Color(theme.resolveAnsi256(1).argb);
    final rawWarning = Color(theme.resolveAnsi256(3).argb);
    final isDark = theme.brightness == tui.TerminalBrightness.dark;
    final surface = isDark
        ? Color.lerp(bg, const Color(0xFFFFFFFF), 0.06)!
        : Color.lerp(bg, const Color(0xFF000000), 0.03)!;
    final surfaceAlt = isDark
        ? Color.lerp(bg, const Color(0xFFFFFFFF), 0.11)!
        : Color.lerp(bg, const Color(0xFF000000), 0.07)!;
    final fg = _clampOverlayContrast(rawFg, surface, surfaceAlt, minRatio: 4.5);
    final mutedBase = Color.lerp(surfaceAlt, fg, 0.65)!;
    final muted = _clampOverlayContrast(
      mutedBase,
      surface,
      surfaceAlt,
      minRatio: 3.0,
    );
    return FtermOverlayPalette(
      surface: surface,
      surfaceAlt: surfaceAlt,
      foreground: fg,
      muted: muted,
      accent: _clampOverlayContrast(
        rawAccent,
        surface,
        surfaceAlt,
        minRatio: 4.5,
      ),
      border: fg.withValues(alpha: 0.2),
      danger: _clampOverlayContrast(
        rawDanger,
        surface,
        surfaceAlt,
        minRatio: 4.5,
      ),
      warning: _clampOverlayContrast(
        rawWarning,
        surface,
        surfaceAlt,
        minRatio: 4.5,
      ),
    );
  }

  static Color _clampOverlayContrast(
    Color color,
    Color surface,
    Color surfaceAlt, {
    required double minRatio,
  }) {
    final tuiColor = tui.Color.argb(color.toARGB32());
    final tuiSurface = tui.Color.argb(surface.toARGB32());
    final tuiSurfaceAlt = tui.Color.argb(surfaceAlt.toARGB32());
    if (tui.TerminalContrast.contrastRatio(tuiColor, tuiSurface) >= minRatio &&
        tui.TerminalContrast.contrastRatio(tuiColor, tuiSurfaceAlt) >=
            minRatio) {
      return color;
    }
    var adjusted = tui.TerminalContrast.enforceMinimumContrast(
      tuiColor,
      tuiSurfaceAlt,
      minRatio: minRatio,
    );
    if (tui.TerminalContrast.contrastRatio(adjusted, tuiSurface) < minRatio) {
      adjusted = tui.TerminalContrast.enforceMinimumContrast(
        adjusted,
        tuiSurface,
        minRatio: minRatio,
      );
    }
    if (tui.TerminalContrast.contrastRatio(adjusted, tuiSurfaceAlt) <
        minRatio) {
      final whiteMin = math.min(
        tui.TerminalContrast.contrastRatio(tui.Colors.white, tuiSurface),
        tui.TerminalContrast.contrastRatio(tui.Colors.white, tuiSurfaceAlt),
      );
      final blackMin = math.min(
        tui.TerminalContrast.contrastRatio(tui.Colors.black, tuiSurface),
        tui.TerminalContrast.contrastRatio(tui.Colors.black, tuiSurfaceAlt),
      );
      adjusted = whiteMin >= blackMin ? tui.Colors.white : tui.Colors.black;
    }
    return Color(adjusted.argb);
  }
}

/// Builds the standard title + close button row shared by modal overlays.
Widget buildFtermOverlayHeader({
  required String title,
  required FtermOverlayPalette palette,
  required VoidCallback? onClose,
  Key? closeButtonKey,
}) {
  return Row(
    children: [
      Expanded(
        child: Text(
          title,
          style: TextStyle(
            color: palette.foreground,
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
      ),
      BlenderIconButton(
        buttonKey: closeButtonKey,
        onPressed: onClose,
        icon: Icons.close,
        iconSize: 16,
        iconColor: palette.muted,
        variant: .ghost,
        palette: palette,
        tooltip: 'Close (Esc)',
      ),
    ],
  );
}

enum _ConnectIapMode { none, serviceAccount, keyFile }

final class _ConnectTlsCaRow extends StatelessWidget {
  final FtermOverlayPalette palette;
  final TextEditingController controller;
  final bool enabled;
  final VoidCallback onBrowse;
  final VoidCallback onSubmit;

  const _ConnectTlsCaRow({
    required this.palette,
    required this.controller,
    required this.enabled,
    required this.onBrowse,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Row(
      children: [
        Expanded(
          child: ValueListenableBuilder<TextEditingValue>(
            valueListenable: controller,
            builder: (_, value, _) => TextField(
              key: const ValueKey('connect-tls-ca-field'),
              controller: controller,
              decoration: _ConnectOverlayState._inputDeco(
                'Custom TLS CA Certificate (optional, wss://)',
                p,
                hint: 'Select ca.pem...',
                suffixIcon: value.text.isEmpty
                    ? null
                    : Center(
                        widthFactor: 1,
                        heightFactor: 1,
                        child: BlenderIconButton(
                          buttonKey: const ValueKey('connect-tls-ca-clear'),
                          tooltip: 'Clear CA certificate path',
                          size: 24,
                          iconSize: 14,
                          icon: Icons.close,
                          iconColor: p.muted,
                          variant: .ghost,
                          palette: p,
                          onPressed: enabled ? controller.clear : null,
                        ),
                      ),
              ),
              onSubmitted: (_) => onSubmit(),
            ),
          ),
        ),
        const SizedBox(width: 8),
        BlenderButton(
          buttonKey: const ValueKey('connect-tls-ca-browse'),
          label: 'Browse',
          icon: Icons.folder_open,
          palette: p,
          onPressed: enabled ? onBrowse : null,
        ),
      ],
    );
  }
}

final class _ConnectOverlay extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final TlsCaFilePicker onPickTlsCaFile;

  const _ConnectOverlay({
    required this.workspace,
    required this.palette,
    required this.onPickTlsCaFile,
  });

  @override
  State<_ConnectOverlay> createState() => _ConnectOverlayState();
}

final class _ConnectOverlayState extends State<_ConnectOverlay> {
  late final TextEditingController _urlCtrl;
  late final TextEditingController _clientTokenCtrl;
  late final TextEditingController _casterTokenCtrl;
  late final TextEditingController _tlsCaCtrl;
  late final TextEditingController _iapSaCtrl;
  late final TextEditingController _iapKeyCtrl;
  late final TextEditingController _gcloudPathCtrl;
  late final TextEditingController _gcloudEnvCtrl;
  late _ConnectIapMode _iapMode;
  String? _probedGcloudPath;
  String? _validationError;
  bool _submitting = false;
  bool _disabling = false;
  bool _pickingCaFile = false;

  @override
  void initState() {
    super.initState();
    final ws = widget.workspace;
    _urlCtrl = TextEditingController(text: ws.activeRelayUri.toString());
    _clientTokenCtrl = TextEditingController(text: ws.activeClientToken);
    _casterTokenCtrl = TextEditingController(text: ws.activeCasterToken);
    _tlsCaCtrl = TextEditingController(text: ws.activeTlsCaPath);
    _iapSaCtrl = TextEditingController(text: ws.activeIapServiceAccount);
    _iapKeyCtrl = TextEditingController(text: ws.activeIapKeyFilePath);
    _gcloudPathCtrl = TextEditingController(text: ws.activeGcloudPath);
    _gcloudEnvCtrl = TextEditingController(
      text: EnvironmentOverrides.formatText(ws.activeGcloudEnvironment),
    );
    if (ws.activeIapKeyFilePath.isNotEmpty) {
      _iapMode = _ConnectIapMode.keyFile;
    } else if (ws.activeIapServiceAccount.isNotEmpty) {
      _iapMode = _ConnectIapMode.serviceAccount;
    } else {
      _iapMode = _ConnectIapMode.none;
    }
    if (ws.isDesktopHost) {
      _probedGcloudPath = ws.probeGcloudExecutable();
    }
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _clientTokenCtrl.dispose();
    _casterTokenCtrl.dispose();
    _tlsCaCtrl.dispose();
    _iapSaCtrl.dispose();
    _iapKeyCtrl.dispose();
    _gcloudPathCtrl.dispose();
    _gcloudEnvCtrl.dispose();
    super.dispose();
  }

  ({
    String? serviceAccount,
    String? keyFilePath,
    String? gcloudPath,
    Map<String, String>? gcloudEnvironment,
  })
  _resolveSubmitIapFields() {
    if (!widget.workspace.isDesktopHost) {
      return (
        serviceAccount: null,
        keyFilePath: null,
        gcloudPath: null,
        gcloudEnvironment: null,
      );
    }
    final gcloudOverride = _gcloudPathCtrl.text.trim();
    switch (_iapMode) {
      case _ConnectIapMode.none:
        return (
          serviceAccount: '',
          keyFilePath: '',
          gcloudPath: gcloudOverride,
          gcloudEnvironment: null,
        );
      case _ConnectIapMode.serviceAccount:
        final sa = _iapSaCtrl.text.trim();
        if (sa.isEmpty) {
          throw const FormatException(
            'Enter a GCP service account email or select None.',
          );
        }
        final gcloudEnvironment = EnvironmentOverrides.parseText(
          _gcloudEnvCtrl.text,
        );
        return (
          serviceAccount: sa,
          keyFilePath: '',
          gcloudPath: gcloudOverride,
          gcloudEnvironment: gcloudEnvironment,
        );
      case _ConnectIapMode.keyFile:
        final keyPath = _iapKeyCtrl.text.trim();
        if (keyPath.isEmpty) {
          throw const FormatException(
            'Enter a service account JSON key file path or select None.',
          );
        }
        return (
          serviceAccount: '',
          keyFilePath: keyPath,
          gcloudPath: gcloudOverride,
          gcloudEnvironment: null,
        );
    }
  }

  static String? _initialTlsCaPickerDirectory(String rawPath) {
    final trimmed = rawPath.trim();
    if (trimmed.isEmpty ||
        trimmed == '~' ||
        trimmed.startsWith('~/') ||
        trimmed.startsWith(r'~\')) {
      return null;
    }
    final isWindowsPath =
        trimmed.contains(r'\') || (trimmed.length >= 2 && trimmed[1] == ':');
    final ctx = isWindowsPath ? path.windows : path.posix;
    final dir = ctx.dirname(trimmed);
    if (dir.isEmpty || dir == '.' || dir == trimmed) return null;
    return dir;
  }

  Future<void> _browseTlsCaFile() async {
    if (_pickingCaFile || _submitting || _disabling) return;
    setState(() {
      _pickingCaFile = true;
      _validationError = null;
    });
    try {
      final picked = await widget.onPickTlsCaFile(
        initialDirectory: _initialTlsCaPickerDirectory(_tlsCaCtrl.text),
      );
      if (!mounted) return;
      final trimmed = picked?.trim();
      if (trimmed != null && trimmed.isNotEmpty) {
        _tlsCaCtrl.value = TextEditingValue(
          text: trimmed,
          selection: TextSelection.collapsed(offset: trimmed.length),
        );
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _validationError = 'Failed to select CA file: $e');
      }
    } finally {
      if (mounted) {
        setState(() => _pickingCaFile = false);
      }
    }
  }

  Future<void> _submit() async {
    if (_submitting || _disabling || _pickingCaFile) return;
    final Uri parsed;
    final ({
      String? serviceAccount,
      String? keyFilePath,
      String? gcloudPath,
      Map<String, String>? gcloudEnvironment,
    })
    iapFields;
    try {
      parsed = CastLaunchConfig.parseRelayUri(_urlCtrl.text);
      iapFields = _resolveSubmitIapFields();
    } on FormatException catch (e) {
      setState(() => _validationError = e.message);
      return;
    }
    setState(() {
      _validationError = null;
      _submitting = true;
    });
    try {
      await widget.workspace.connectRelay(
        serverUri: parsed,
        clientToken: _clientTokenCtrl.text,
        casterToken: _casterTokenCtrl.text,
        iapServiceAccount: iapFields.serviceAccount,
        iapKeyFilePath: iapFields.keyFilePath,
        gcloudPath: iapFields.gcloudPath,
        gcloudEnvironment: iapFields.gcloudEnvironment,
        tlsCaPath: widget.workspace.isDesktopHost ? _tlsCaCtrl.text : null,
      );
    } on FormatException catch (e) {
      if (mounted) {
        setState(() => _validationError = e.message);
      }
    } on Object catch (e) {
      if (mounted) {
        setState(() => _validationError = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  Future<void> _disableRelay() async {
    if (_disabling || _pickingCaFile) return;
    _disabling = true;
    setState(() => _validationError = null);
    try {
      await widget.workspace.disableRelay();
    } on Object catch (e) {
      if (mounted) {
        setState(() => _validationError = '$e');
      }
    } finally {
      if (mounted) {
        setState(() => _disabling = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final ws = widget.workspace;
    final statusMsg =
        _validationError ?? ws.statusBanner ?? ws.lastConnectError;
    return SingleChildScrollView(
      padding: const EdgeInsets.all(14),
      child: FocusTraversalGroup(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            buildFtermOverlayHeader(
              title: 'Connect to Relay',
              palette: p,
              onClose: _disabling ? null : ws.dismissOverlay,
            ),
            if (statusMsg != null) ...[
              const SizedBox(height: 6),
              Text(statusMsg, style: TextStyle(color: p.danger, fontSize: 11)),
            ] else if (ws.isRelayDisabled) ...[
              const SizedBox(height: 6),
              Text(
                'Relay is disabled — connect to re-enable.',
                key: const ValueKey('connect-relay-disabled-note'),
                style: TextStyle(color: p.muted, fontSize: 11),
              ),
            ],
            const SizedBox(height: 10),
            TextField(
              key: const ValueKey('connect-url-field'),
              controller: _urlCtrl,
              autofocus: true,
              decoration: _inputDeco(
                'Relay Host or URL (host, https://, ws://, wss://)',
                p,
              ),
              onSubmitted: (_) => unawaited(_submit()),
            ),
            const SizedBox(height: 8),
            TextField(
              key: const ValueKey('connect-token-field'),
              controller: _clientTokenCtrl,
              obscureText: true,
              decoration: _inputDeco('Viewer Bearer Token', p),
              onSubmitted: (_) => unawaited(_submit()),
            ),
            if (ws.isDesktopHost) ...[
              const SizedBox(height: 8),
              TextField(
                key: const ValueKey('connect-caster-token-field'),
                controller: _casterTokenCtrl,
                obscureText: true,
                decoration: _inputDeco(
                  'Caster Token (optional, for local pane sharing)',
                  p,
                ),
                onSubmitted: (_) => unawaited(_submit()),
              ),
              const SizedBox(height: 8),
              _ConnectTlsCaRow(
                palette: p,
                controller: _tlsCaCtrl,
                enabled: !_submitting && !_disabling && !_pickingCaFile,
                onBrowse: () => unawaited(_browseTlsCaFile()),
                onSubmit: () => unawaited(_submit()),
              ),
              const SizedBox(height: 10),
              _ConnectIapSection(
                palette: p,
                mode: _iapMode,
                saController: _iapSaCtrl,
                keyController: _iapKeyCtrl,
                gcloudPathController: _gcloudPathCtrl,
                gcloudEnvController: _gcloudEnvCtrl,
                probedGcloudPath: _probedGcloudPath,
                onModeChanged: (next) => setState(() {
                  _iapMode = next;
                  _validationError = null;
                }),
                onGcloudPathChanged: (_) => setState(() {}),
                onSubmit: () => unawaited(_submit()),
              ),
            ],
            const SizedBox(height: 10),
            _ConnectActionButtons(
              workspace: ws,
              palette: p,
              submitting: _submitting,
              disabling: _disabling,
              pickingCaFile: _pickingCaFile,
              onDisableRelay: () => unawaited(_disableRelay()),
              onSubmit: () => unawaited(_submit()),
            ),
          ],
        ),
      ),
    );
  }

  static InputDecoration _inputDeco(
    String label,
    FtermOverlayPalette p, {
    String? hint,
    Widget? suffixIcon,
  }) => InputDecoration(
    labelText: label,
    hintText: hint,
    suffixIcon: suffixIcon,
    suffixIconConstraints: const BoxConstraints.tightFor(width: 32, height: 32),
    labelStyle: TextStyle(color: p.muted, fontSize: 11),
    hintStyle: TextStyle(color: p.muted.withValues(alpha: 0.6), fontSize: 11),
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    border: OutlineInputBorder(borderSide: BorderSide(color: p.border)),
    enabledBorder: OutlineInputBorder(borderSide: BorderSide(color: p.border)),
  );
}

final class _ConnectActionButtons extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool submitting;
  final bool disabling;
  final bool pickingCaFile;
  final VoidCallback onDisableRelay;
  final VoidCallback onSubmit;

  const _ConnectActionButtons({
    required this.workspace,
    required this.palette,
    required this.submitting,
    required this.disabling,
    required this.pickingCaFile,
    required this.onDisableRelay,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final remoteCount = workspace.availableRemoteSessions.length;
    final showSessionsButton =
        workspace.connectionState == .authenticated || remoteCount > 0;
    final showDisableButton = workspace.canDisableRelay || disabling;
    final disableActionBlocked = disabling || pickingCaFile;
    final busy = submitting || disableActionBlocked;
    return Wrap(
      alignment: WrapAlignment.end,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (showSessionsButton)
          BlenderButton(
            buttonKey: const ValueKey('connect-open-sessions'),
            label: 'Remote Sessions ($remoteCount)',
            icon: Icons.dns_outlined,
            palette: palette,
            onPressed: busy ? null : () => workspace.setOverlay(.sessionPicker),
          ),
        if (showDisableButton)
          BlenderButton(
            buttonKey: const ValueKey('connect-disable-button'),
            label: disabling ? 'Disabling...' : 'Disable Relay',
            icon: Icons.cloud_off_outlined,
            palette: palette,
            onPressed: disableActionBlocked ? null : onDisableRelay,
          ),
        BlenderButton(
          label: 'Cancel',
          variant: .ghost,
          palette: palette,
          onPressed: disabling ? null : workspace.dismissOverlay,
        ),
        BlenderButton(
          buttonKey: const ValueKey('connect-submit-button'),
          label: submitting ? 'Connecting...' : 'Connect',
          variant: .primary,
          palette: palette,
          onPressed: busy ? null : onSubmit,
        ),
      ],
    );
  }
}

final class _ConnectIapSection extends StatelessWidget {
  final FtermOverlayPalette palette;
  final _ConnectIapMode mode;
  final TextEditingController saController;
  final TextEditingController keyController;
  final TextEditingController gcloudPathController;
  final TextEditingController gcloudEnvController;
  final String? probedGcloudPath;
  final ValueChanged<_ConnectIapMode> onModeChanged;
  final ValueChanged<String> onGcloudPathChanged;
  final VoidCallback onSubmit;

  const _ConnectIapSection({
    required this.palette,
    required this.mode,
    required this.saController,
    required this.keyController,
    required this.gcloudPathController,
    required this.gcloudEnvController,
    required this.probedGcloudPath,
    required this.onModeChanged,
    required this.onGcloudPathChanged,
    required this.onSubmit,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final hasCustomGcloud = gcloudPathController.text.trim().isNotEmpty;
    final (helperText, helperColor) = _gcloudHelperTextAndColor(
      hasCustomGcloud: hasCustomGcloud,
      probedGcloudPath: probedGcloudPath,
      palette: p,
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('Cloud Run IAP', style: TextStyle(color: p.muted, fontSize: 11)),
        const SizedBox(height: 6),
        BlenderSegmentedControl<_ConnectIapMode>(
          palette: p,
          value: mode,
          onChanged: onModeChanged,
          options: const [
            BlenderSegmentedOption(
              value: .none,
              label: 'None',
              key: ValueKey('connect-iap-mode-none'),
            ),
            BlenderSegmentedOption(
              value: .serviceAccount,
              label: 'Service Account',
              key: ValueKey('connect-iap-mode-sa'),
            ),
            BlenderSegmentedOption(
              value: .keyFile,
              label: 'JSON Key File',
              key: ValueKey('connect-iap-mode-key'),
            ),
          ],
        ),
        if (mode == _ConnectIapMode.serviceAccount) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('connect-iap-sa-field'),
            controller: saController,
            decoration: _ConnectOverlayState._inputDeco(
              'IAP Service Account Email',
              p,
              hint: 'name@project.iam.gserviceaccount.com',
            ),
            onSubmitted: (_) => onSubmit(),
          ),
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('connect-gcloud-path-field'),
            controller: gcloudPathController,
            decoration: _ConnectOverlayState._inputDeco(
              'gcloud Path Override (optional)',
              p,
              hint: '/path/to/google-cloud-sdk/bin/gcloud',
            ),
            onChanged: onGcloudPathChanged,
            onSubmitted: (_) => onSubmit(),
          ),
          if (helperText != null) ...[
            const SizedBox(height: 4),
            Text(
              helperText,
              key: const ValueKey('connect-gcloud-probe-hint'),
              style: TextStyle(color: helperColor, fontSize: 10),
            ),
          ],
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('connect-gcloud-env-field'),
            controller: gcloudEnvController,
            minLines: 2,
            maxLines: 5,
            keyboardType: TextInputType.multiline,
            decoration: _ConnectOverlayState._inputDeco(
              'gcloud Environment (optional, KEY=VALUE per line)',
              p,
              hint:
                  'CLOUDSDK_CONTEXT_AWARE_USE_CLIENT_CERTIFICATE=true\n'
                  'CLOUDSDK_CONTEXT_AWARE_CERTIFICATE_CONFIG_FILE_PATH=/etc/certificate_config.json',
            ),
          ),
        ],
        if (mode == _ConnectIapMode.keyFile) ...[
          const SizedBox(height: 8),
          TextField(
            key: const ValueKey('connect-iap-key-field'),
            controller: keyController,
            decoration: _ConnectOverlayState._inputDeco(
              'IAP Key File Path',
              p,
              hint: '/path/to/service-account.json',
            ),
            onSubmitted: (_) => onSubmit(),
          ),
        ],
      ],
    );
  }

  static (String?, Color) _gcloudHelperTextAndColor({
    required bool hasCustomGcloud,
    required String? probedGcloudPath,
    required FtermOverlayPalette palette,
  }) {
    if (hasCustomGcloud) {
      return ('Using custom gcloud path', palette.muted);
    }
    if (probedGcloudPath != null) {
      return ('Auto-detected: $probedGcloudPath', palette.muted);
    }
    return (
      'gcloud not found on PATH — enter full path '
          '(e.g. /Users/.../google-cloud-sdk/bin/gcloud)',
      palette.warning,
    );
  }
}

final class _SessionPickerOverlay extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _SessionPickerOverlay({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final remoteSessions = workspace.availableRemoteSessions;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildFtermOverlayHeader(
            title: 'Sessions & Shells',
            palette: p,
            onClose: workspace.dismissOverlay,
          ),
          const SizedBox(height: 12),
          _SessionPickerActions(workspace: workspace, palette: p),
          const SizedBox(height: 12),
          Text(
            'Remote Relay Sessions (${remoteSessions.length})',
            style: TextStyle(color: p.muted, fontSize: 11),
          ),
          const SizedBox(height: 6),
          if (remoteSessions.isEmpty)
            _SessionPickerEmptyState(workspace: workspace, palette: p)
          else
            Flexible(
              child: ListView.builder(
                shrinkWrap: true,
                itemCount: remoteSessions.length,
                itemBuilder: (_, index) {
                  final entry = remoteSessions[index];
                  return _buildSessionTile(entry, p);
                },
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSessionTile(RemoteSessionEntry entry, FtermOverlayPalette p) {
    final session = entry.session;
    final ref = (connectionId: entry.connectionId, sessionId: session.id);
    final subtitle =
        '${session.cols}x${session.rows} • ${session.subscriberCount} viewers';
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Material(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: ListTile(
          key: ValueKey('picker-session-${session.id.value}'),
          dense: true,
          title: Text(
            session.title,
            style: TextStyle(color: p.foreground, fontSize: 12),
          ),
          subtitle: Text(
            subtitle,
            style: TextStyle(color: p.muted, fontSize: 10),
          ),
          onTap: () => workspace.openRemoteSessionTab(ref),
          trailing: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (session.allowSpawn)
                BlenderIconButton(
                  buttonKey: ValueKey('picker-spawn-${session.id.value}'),
                  tooltip: 'New Shell',
                  icon: Icons.add_box_outlined,
                  iconSize: 15,
                  iconColor: p.accent,
                  variant: .ghost,
                  size: 28,
                  palette: p,
                  onPressed: () {
                    if (workspace.requestRemoteShellSpawn(ref)) {
                      workspace.dismissOverlay();
                    }
                  },
                ),
              BlenderIconButton(
                tooltip: 'Split right',
                icon: Icons.vertical_split,
                iconSize: 15,
                iconColor: p.muted,
                variant: .ghost,
                size: 28,
                palette: p,
                onPressed: () => unawaited(
                  workspace.splitFocusedPane(
                    SplitAxis.horizontal,
                    remoteSessionRef: ref,
                  ),
                ),
              ),
              BlenderIconButton(
                tooltip: 'Split down',
                icon: Icons.horizontal_split,
                iconSize: 15,
                iconColor: p.muted,
                variant: .ghost,
                size: 28,
                palette: p,
                onPressed: () => unawaited(
                  workspace.splitFocusedPane(
                    SplitAxis.vertical,
                    remoteSessionRef: ref,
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

final class _SessionPickerActions extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _SessionPickerActions({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final spawnableSessionRef = workspace.isDesktopHost
        ? null
        : workspace.primarySpawnableRemoteSessionRef;
    final disabling = workspace.isDisablingRelay;
    final disableOnPressed = disabling
        ? null
        : () => unawaited(workspace.disableRelay());
    final disableLabel = disabling ? 'Disabling...' : 'Disable Relay';
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        if (workspace.isDesktopHost)
          BlenderButton(
            buttonKey: const ValueKey('picker-new-shell'),
            label: 'New Local Shell',
            icon: Icons.terminal,
            variant: .primary,
            palette: palette,
            onPressed: () => unawaited(workspace.openLocalShellTab()),
          ),
        if (spawnableSessionRef != null)
          BlenderButton(
            buttonKey: const ValueKey('picker-new-remote-shell'),
            label: 'New Remote Shell',
            icon: Icons.add_box_outlined,
            variant: .primary,
            palette: palette,
            onPressed: () {
              if (workspace.requestRemoteShellSpawn(spawnableSessionRef)) {
                workspace.dismissOverlay();
              }
            },
          ),
        BlenderButton(
          buttonKey: const ValueKey('picker-connect-relay'),
          label: 'Relay Settings',
          icon: Icons.link,
          palette: palette,
          onPressed: () => workspace.setOverlay(.connect),
        ),
        if (workspace.canDisableRelay || disabling)
          BlenderButton(
            buttonKey: const ValueKey('picker-disable-relay'),
            label: disableLabel,
            icon: Icons.cloud_off_outlined,
            palette: palette,
            onPressed: disableOnPressed,
          )
        else if (workspace.canEnableRelay)
          BlenderButton(
            buttonKey: const ValueKey('picker-enable-relay'),
            label: 'Enable Relay',
            icon: Icons.cloud_outlined,
            palette: palette,
            onPressed: () => unawaited(workspace.enableRelay()),
          ),
      ],
    );
  }
}

final class _SessionPickerEmptyState extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _SessionPickerEmptyState({
    required this.workspace,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final message = switch (workspace.connectionState) {
      .authenticated =>
        'Connected to ${workspace.activeRelayUri.host} — no remote sessions active.',
      .connecting || .reconnecting => switch (workspace.lastConnectError) {
        final err? => 'Connecting to ${workspace.activeRelayUri.host}...\n$err',
        null => 'Connecting to ${workspace.activeRelayUri.host}...',
      },
      .authFailed =>
        workspace.authErrorMessage ??
            'Relay authentication failed — open Relay Settings.',
      .unconnected =>
        workspace.isRelayDisabled
            ? 'Relay is disabled — click Enable Relay or open Relay Settings.'
            : 'Not connected to a relay — open Relay Settings to connect.',
    };
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(message, style: TextStyle(color: p.muted)),
    );
  }
}

final class _StatsOverlay extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _StatsOverlay({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final repo = workspace.repository;
    final focused = workspace.focusedPane;
    final rows = <(String, String)>[
      ('Relay', workspace.activeRelayUri.toString()),
      ('Connection', workspace.connectionState.name),
      (
        'Tabs / Panes',
        '${workspace.tabs.length} / ${workspace.activeSplitTree?.paneCount ?? 0}',
      ),
      ('RX / TX bytes', '${repo.totalRxBytes} / ${repo.totalTxBytes}'),
      (
        'Bell / Audio / Titles',
        '${workspace.bellEventsCount} / ${workspace.audioEventsCount} / ${workspace.titleEventsCount}',
      ),
      (
        'Audio Engine',
        workspace.audioController.isInitialized ? 'initialized' : 'standby',
      ),
      if (focused != null) ...[
        ('Focused Kind', focused.isLocal ? 'local shell' : 'remote session'),
        (
          'Active PTY',
          '${focused.activePtySize.$1}x${focused.activePtySize.$2}',
        ),
        ('Shared Viewers', '${focused.shareSnapshot.subscriberCount}'),
      ],
    ];
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildFtermOverlayHeader(
            title: 'Session & Telemetry Stats',
            palette: p,
            onClose: workspace.dismissOverlay,
          ),
          const SizedBox(height: 12),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 3),
              child: Row(
                children: [
                  SizedBox(
                    width: 150,
                    child: Text(label, style: TextStyle(color: p.muted)),
                  ),
                  Expanded(
                    child: Text(
                      value,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.foreground),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

final class _RenameOverlay extends StatefulWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _RenameOverlay({required this.workspace, required this.palette});

  @override
  State<_RenameOverlay> createState() => _RenameOverlayState();
}

final class _RenameOverlayState extends State<_RenameOverlay> {
  late final TextEditingController _ctrl;
  bool _clearPin = false;

  @override
  void initState() {
    super.initState();
    final tab = widget.workspace.activeTab;
    _ctrl = TextEditingController(text: tab?.pinnedTitle ?? '');
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _apply() {
    widget.workspace.renameTab(title: _ctrl.text, clearPin: _clearPin);
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildFtermOverlayHeader(
            title: 'Rename Tab',
            palette: p,
            onClose: widget.workspace.dismissOverlay,
          ),
          const SizedBox(height: 12),
          TextField(
            key: const ValueKey('rename-title-field'),
            controller: _ctrl,
            autofocus: true,
            decoration: InputDecoration(
              labelText: 'Custom pinned tab title',
              labelStyle: TextStyle(color: p.muted, fontSize: 11),
              isDense: true,
              border: const OutlineInputBorder(),
            ),
            onSubmitted: (_) => _apply(),
          ),
          const SizedBox(height: 8),
          BlenderCheckbox(
            key: const ValueKey('rename-clear-pin'),
            value: _clearPin,
            onChanged: (v) => setState(() => _clearPin = v),
            palette: p,
            expandLabel: true,
            label: Text(
              'Clear pin (follow live shell title)',
              style: TextStyle(color: p.foreground, fontSize: 12),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              BlenderButton(
                label: 'Cancel',
                variant: .ghost,
                palette: p,
                onPressed: widget.workspace.dismissOverlay,
              ),
              const SizedBox(width: 8),
              BlenderButton(
                buttonKey: const ValueKey('rename-submit'),
                label: 'Apply',
                variant: .primary,
                palette: p,
                onPressed: _apply,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

final class _HelpOverlay extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _HelpOverlay({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final entries = buildHelpShortcutEntries();
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildFtermOverlayHeader(
            title: 'fterm Keyboard Shortcuts',
            palette: p,
            onClose: workspace.dismissOverlay,
          ),
          const SizedBox(height: 10),
          Flexible(
            child: ListView.builder(
              shrinkWrap: true,
              itemCount: entries.length,
              itemBuilder: (_, idx) {
                final entry = entries[idx];
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 210,
                        child: Text(
                          entry.keys,
                          style: TextStyle(color: p.accent),
                        ),
                      ),
                      Expanded(child: Text(entry.description)),
                    ],
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerRight,
            child: BlenderButton(
              buttonKey: const ValueKey('help-whats-new-button'),
              label: "What's New in v${workspace.currentWhatsNewVersion}",
              icon: Icons.auto_awesome,
              variant: .ghost,
              foregroundColor: p.accent,
              palette: p,
              onPressed: workspace.openWhatsNew,
            ),
          ),
        ],
      ),
    );
  }
}

final class _WhatsNewOverlay extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool isWeb;

  const _WhatsNewOverlay({
    required this.workspace,
    required this.palette,
    required this.isWeb,
  });

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: workspace.chromeNotifier,
    builder: (_, _) {
      final p = palette;
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            buildFtermOverlayHeader(
              title: "What's New in v${workspace.currentWhatsNewVersion}",
              palette: p,
              onClose: workspace.dismissOverlay,
              closeButtonKey: const ValueKey('whats-new-close-button'),
            ),
            const SizedBox(height: 4),
            Text(
              'Explore recent highlights below, or preview live GPU shader '
              'presets on the terminal behind this modal.',
              style: TextStyle(color: p.muted, fontSize: 11),
            ),
            const SizedBox(height: 12),
            Flexible(
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    for (var i = 0; i < whatsNewHighlights.length; i++) ...[
                      if (i > 0) const SizedBox(height: 10),
                      _WhatsNewCard(
                        palette: p,
                        icon: whatsNewHighlights[i].icon,
                        title: whatsNewHighlights[i].title,
                        description: whatsNewHighlights[i].description,
                        footer: _buildCardFooter(
                          whatsNewHighlights[i].action,
                          p,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
            const SizedBox(height: 14),
            _WhatsNewActionBar(workspace: workspace, palette: p, isWeb: isWeb),
          ],
        ),
      );
    },
  );

  Widget? _buildCardFooter(WhatsNewCardAction action, FtermOverlayPalette p) =>
      switch (action) {
        .none => null,
        .openCommandPalette => Align(
          alignment: .centerLeft,
          child: BlenderButton(
            buttonKey: const ValueKey('whats-new-try-command-palette'),
            label: 'Try Command Palette',
            icon: Icons.terminal,
            palette: p,
            onPressed: () => workspace.openCommandPalette(initialInput: '>'),
          ),
        ),
        .openSettings => Align(
          alignment: .centerLeft,
          child: BlenderButton(
            buttonKey: const ValueKey('whats-new-try-settings'),
            label: 'Open Settings',
            icon: Icons.tune,
            palette: p,
            onPressed: workspace.openSettingsOverlay,
          ),
        ),
        .shaderTryIt => _WhatsNewTryItRow(workspace: workspace, palette: p),
      };
}

final class _WhatsNewCard extends StatelessWidget {
  final FtermOverlayPalette palette;
  final IconData icon;
  final String title;
  final String description;
  final Widget? footer;

  const _WhatsNewCard({
    required this.palette,
    required this.icon,
    required this.title,
    required this.description,
    this.footer,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: p.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: p.accent),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    color: p.foreground,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            description,
            style: TextStyle(color: p.muted, fontSize: 11, height: 1.35),
          ),
          if (footer case final footerWidget?) ...[
            const SizedBox(height: 10),
            footerWidget,
          ],
        ],
      ),
    );
  }
}

final class _WhatsNewTryItRow extends StatelessWidget {
  static const List<String> _waveBg = ['wallpaper_wave'];
  static const List<String> _waveFg = ['cursor_glow'];
  static const List<String> _crtBg = [];
  static const List<String> _crtFg = ['retro_phosphor'];

  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _WhatsNewTryItRow({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final isWaveActive =
        listEquals(workspace.backgroundShaderChain, _waveBg) &&
        listEquals(workspace.foregroundShaderChain, _waveFg);
    final isCrtActive =
        listEquals(workspace.backgroundShaderChain, _crtBg) &&
        listEquals(workspace.foregroundShaderChain, _crtFg);

    return Wrap(
      spacing: 8,
      runSpacing: 6,
      children: [
        _buildTryChip(
          key: const ValueKey('whats-new-try-wave-glow'),
          label: 'Try Wave + Glow',
          active: isWaveActive,
          onPressed: () => unawaited(
            workspace.applyWhatsNewShaderPreview(
              backgroundChain: _waveBg,
              foregroundChain: _waveFg,
            ),
          ),
        ),
        _buildTryChip(
          key: const ValueKey('whats-new-try-retro-crt'),
          label: 'Try Retro Phosphor CRT',
          active: isCrtActive,
          onPressed: () => unawaited(
            workspace.applyWhatsNewShaderPreview(
              backgroundChain: _crtBg,
              foregroundChain: _crtFg,
            ),
          ),
        ),
        if (workspace.hasWhatsNewPreviewChanges)
          BlenderButton(
            buttonKey: const ValueKey('whats-new-revert-preview'),
            label: 'Revert',
            icon: Icons.undo,
            variant: .ghost,
            foregroundColor: palette.warning,
            palette: palette,
            onPressed: () => unawaited(workspace.revertWhatsNewPreview()),
          ),
      ],
    );
  }

  Widget _buildTryChip({
    required Key key,
    required String label,
    required bool active,
    required VoidCallback onPressed,
  }) => BlenderButton(
    buttonKey: key,
    label: label,
    icon: active ? Icons.check : Icons.play_arrow,
    variant: active ? .primary : .secondary,
    palette: palette,
    onPressed: onPressed,
  );
}

final class _WhatsNewActionBar extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final bool isWeb;

  const _WhatsNewActionBar({
    required this.workspace,
    required this.palette,
    required this.isWeb,
  });

  @override
  Widget build(BuildContext context) {
    final hudActive = workspace.showPerfHud;
    final folderNotice = workspace.folderStatusNotice;
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        if (folderNotice != null) ...[
          Text(
            folderNotice,
            key: const ValueKey('whats-new-folder-status-notice'),
            maxLines: 2,
            overflow: .ellipsis,
            style: TextStyle(
              color: workspace.folderStatusNoticeIsError
                  ? palette.danger
                  : palette.accent,
              fontSize: 11,
            ),
          ),
          const SizedBox(height: 6),
        ],
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                BlenderButton(
                  buttonKey: const ValueKey('whats-new-toggle-perf-hud'),
                  label: hudActive ? 'Perf HUD: On' : 'Toggle Perf HUD',
                  icon: Icons.speed,
                  variant: hudActive ? .primary : .secondary,
                  palette: palette,
                  onPressed: workspace.togglePerfHud,
                ),
                BlenderButton(
                  buttonKey: const ValueKey('whats-new-open-settings'),
                  label: 'Shader Settings',
                  icon: Icons.tune,
                  palette: palette,
                  onPressed: () =>
                      workspace.openSettingsOverlay(initialSection: .shaders),
                ),
                if (!isWeb)
                  BlenderButton(
                    buttonKey: const ValueKey('whats-new-open-shaders-folder'),
                    label: 'Shaders Folder',
                    icon: Icons.folder_open,
                    palette: palette,
                    onPressed: () => unawaited(workspace.openShadersFolder()),
                  ),
              ],
            ),
            BlenderButton(
              buttonKey: const ValueKey('whats-new-done'),
              label: 'Done',
              variant: .primary,
              palette: palette,
              onPressed: workspace.dismissOverlay,
            ),
          ],
        ),
      ],
    );
  }
}

final class _FileUploadOverlay extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;

  const _FileUploadOverlay({required this.workspace, required this.palette});

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final files = workspace.pendingUploadFiles;
    final progress = workspace.activeUploadProgress;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildFtermOverlayHeader(
            title: 'Upload Dropped Files (${files.length})',
            palette: p,
            onClose: workspace.cancelFileUpload,
          ),
          const SizedBox(height: 10),
          for (final file in files.take(6))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text('${file.name} (${file.size} bytes)'),
            ),
          if (progress != null) ...[
            const SizedBox(height: 10),
            LinearProgressIndicator(value: progress.fraction),
          ],
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              BlenderButton(
                buttonKey: const ValueKey('upload-cancel'),
                label: 'Cancel',
                variant: .ghost,
                palette: p,
                onPressed: workspace.cancelFileUpload,
              ),
              const SizedBox(width: 8),
              BlenderButton(
                buttonKey: const ValueKey('upload-submit'),
                label: progress != null ? 'Uploading...' : 'Upload',
                variant: .primary,
                palette: p,
                onPressed: progress != null
                    ? null
                    : () => unawaited(workspace.confirmFileUpload()),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
