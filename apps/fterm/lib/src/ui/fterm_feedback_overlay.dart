import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:clock/clock.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../feedback/feedback_models.dart';
import '../feedback/feedback_platform.dart';
import '../feedback/feedback_screenshot.dart';
import '../feedback/screenshot_annotations.dart';
import '../file_drop_bridge.dart';
import '../font_loader.dart';
import '../workspace/fterm_workspace_controller.dart';
import 'fterm_overlays.dart';
import 'fterm_screenshot_editor.dart';
import 'settings/settings_primitives.dart'
    show
        BlenderButton,
        BlenderCheckbox,
        BlenderSegmentedControl,
        BlenderSegmentedOption;

/// Guided GitHub issue & feedback modal pre-populating version and platform
/// metadata with opt-in workspace state, sanitized logs, and annotated
/// pane screenshots.
final class FtermFeedbackOverlay extends StatefulWidget {
  /// Backing workspace coordinator.
  final FtermWorkspaceController workspace;

  /// Resolved overlay colors derived from the active terminal theme.
  final FtermOverlayPalette palette;

  /// External URL launcher opening the pre-filled GitHub new-issue page.
  final UrlOpener onOpenUrl;

  /// Whether running in Web/Wasm mode.
  final bool isWeb;

  /// Optional callback capturing the active terminal pane as a [ui.Image]
  /// (ownership transfers to this overlay for annotation and disposal).
  final Future<ui.Image?> Function()? onCaptureScreenshot;

  /// Optional PNG persistence override (defaults to [saveFeedbackScreenshot]).
  final Future<String?> Function(String basename, Uint8List bytes)?
  onSaveScreenshot;

  /// Optional native file-manager reveal override (defaults to
  /// [revealFeedbackScreenshot]).
  final Future<bool> Function(String filePath)? onRevealScreenshot;

  /// Optional image clipboard writer override (defaults to
  /// [copyFeedbackScreenshotToClipboard]).
  final Future<bool> Function(Uint8List pngBytes)? onCopyScreenshotImage;

  /// Optional clipboard writer override (defaults to `Clipboard.setData`).
  final Future<void> Function(String text)? onCopyToClipboard;

  /// Optional platform label override for deterministic widget tests.
  final String Function()? platformLabelResolver;

  /// Creates the [FtermFeedbackOverlay].
  const FtermFeedbackOverlay({
    super.key,
    required this.workspace,
    required this.palette,
    required this.onOpenUrl,
    required this.isWeb,
    this.onCaptureScreenshot,
    this.onSaveScreenshot,
    this.onRevealScreenshot,
    this.onCopyScreenshotImage,
    this.onCopyToClipboard,
    this.platformLabelResolver,
  });

  @override
  State<FtermFeedbackOverlay> createState() => _FtermFeedbackOverlayState();
}

final class _FtermFeedbackOverlayState extends State<FtermFeedbackOverlay> {
  late final TextEditingController _titleCtrl;
  late final TextEditingController _detailsCtrl;
  late final String _platformLabel;
  late Listenable _mergedListenable;

  FeedbackCategory _category = .bug;
  bool _includeWorkspaceState = false;
  bool _includeDiagnosticLogs = false;
  bool _showPreview = false;
  bool _screenshotBusy = false;
  bool _hasCommittedScreenshot = false;
  ui.Image? _capturedImage;
  List<ScreenshotAnnotation> _screenshotAnnotations = const [];
  List<ScreenshotAnnotation>? _savedScreenshotAnnotations;
  String? _savedScreenshotPath;
  String? _feedbackNotice;
  bool _noticeIsError = false;

  @override
  void initState() {
    super.initState();
    _titleCtrl = TextEditingController();
    _detailsCtrl = TextEditingController();
    _platformLabel =
        (widget.platformLabelResolver ?? resolveFeedbackPlatformLabel)();
    _mergedListenable = _buildMergedListenable(widget.workspace);
  }

  @override
  void didUpdateWidget(FtermFeedbackOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      _mergedListenable = _buildMergedListenable(widget.workspace);
    }
  }

  static Listenable _buildMergedListenable(FtermWorkspaceController ws) =>
      Listenable.merge([ws.aboutViewModel, ws.diagnosticLog]);

  @override
  void dispose() {
    _capturedImage?.dispose();
    _capturedImage = null;
    _titleCtrl.dispose();
    _detailsCtrl.dispose();
    super.dispose();
  }

  String? get _savedScreenshotName => _savedScreenshotPath == null
      ? null
      : _extractScreenshotBasename(_savedScreenshotPath!);

  FtermEnvironmentInfo _buildEnvironment() => FtermEnvironmentInfo(
    metadata: widget.workspace.aboutViewModel.metadata,
    platformLabel: _platformLabel,
  );

  FeedbackDraft _buildDraft() => FeedbackDraft(
    category: _category,
    title: _titleCtrl.text,
    details: _detailsCtrl.text,
    includeWorkspaceState: _includeWorkspaceState,
    includeDiagnosticLogs: _includeDiagnosticLogs,
    savedScreenshotName: _savedScreenshotName,
  );

  GitHubIssuePayload _buildPayload() => buildGitHubIssuePayload(
    draft: _buildDraft(),
    environment: _buildEnvironment(),
    workspaceState: _includeWorkspaceState
        ? widget.workspace.buildDiagnosticSummary(isWeb: widget.isWeb)
        : null,
    diagnosticLogs: _includeDiagnosticLogs
        ? widget.workspace.diagnosticLog.entries
        : const [],
  );

  Future<void> _copyText(String text) async {
    final copyFn = widget.onCopyToClipboard;
    if (copyFn != null) {
      await copyFn(text);
    } else {
      await Clipboard.setData(ClipboardData(text: text));
    }
  }

  Future<ui.Image?> _ensureCapturedImage(
    Future<ui.Image?> Function() capture,
  ) async {
    if (_capturedImage case final existing?) return existing;
    final captured = await capture();
    if (!mounted) {
      captured?.dispose();
      return null;
    }
    _capturedImage = captured;
    return captured;
  }

  Future<void> _saveAnnotatedScreenshot(
    ui.Image image,
    List<ScreenshotAnnotation> annotations,
  ) async {
    final pngBytes = await renderAnnotatedScreenshotPng(image, annotations);
    if (!mounted) return;
    if (pngBytes == null) {
      _setNotice('Unable to encode annotated screenshot.', isError: true);
      return;
    }
    final String? saved;
    try {
      final saver = widget.onSaveScreenshot ?? saveFeedbackScreenshot;
      final filename =
          'fterm_screenshot_${clock.now().millisecondsSinceEpoch}.png';
      saved = await saver(filename, pngBytes);
    } on Object {
      if (!mounted) return;
      _setNotice('Unable to save screenshot file.', isError: true);
      return;
    }
    if (!mounted) return;
    if (saved == null || saved.trim().isEmpty) {
      _setNotice('Unable to save screenshot file.', isError: true);
      return;
    }
    final trimmedPath = saved.trim();
    setState(() {
      _hasCommittedScreenshot = true;
      _screenshotAnnotations = annotations;
      _savedScreenshotAnnotations = annotations;
      _savedScreenshotPath = trimmedPath;
      _feedbackNotice = widget.isWeb
          ? 'Downloaded $trimmedPath — review before attaching to the GitHub issue.'
          : 'Saved screenshot — click the path above to open in your file manager, or copy to clipboard.';
      _noticeIsError = false;
    });
  }

  Future<bool> _dispatchCopyScreenshotImage(
    ui.Image image,
    List<ScreenshotAnnotation> annotations,
  ) {
    final override = widget.onCopyScreenshotImage;
    if (override != null) {
      return renderAnnotatedScreenshotPng(image, annotations).then((png) {
        if (png == null) return false;
        return override(png);
      });
    }
    return copyFeedbackScreenshotToClipboard(
      () => renderAnnotatedScreenshotPng(image, annotations),
    );
  }

  Future<void> _copyAnnotatedScreenshot(
    ui.Image image,
    List<ScreenshotAnnotation> annotations,
  ) async {
    try {
      final copied = await _dispatchCopyScreenshotImage(image, annotations);
      if (!mounted) return;
      if (!copied) {
        _setNotice(
          'Unable to copy screenshot image to clipboard.',
          isError: true,
        );
        return;
      }
      final savedStale =
          _savedScreenshotPath != null &&
          !listEquals(_savedScreenshotAnnotations, annotations);
      setState(() {
        _hasCommittedScreenshot = true;
        _screenshotAnnotations = annotations;
        if (savedStale) {
          _savedScreenshotPath = null;
          _savedScreenshotAnnotations = null;
        }
        _feedbackNotice = 'Copied screenshot image to clipboard — paste directly into the GitHub issue.';
        _noticeIsError = false;
      });
    } on Object {
      if (!mounted) return;
      _setNotice(
        'Unable to copy screenshot image to clipboard.',
        isError: true,
      );
    }
  }

  Future<void> _handleCopyCurrentScreenshot() async {
    final image = _capturedImage;
    if (image == null || _screenshotBusy) return;
    setState(() => _screenshotBusy = true);
    try {
      await _copyAnnotatedScreenshot(image, _screenshotAnnotations);
    } finally {
      if (mounted) {
        setState(() => _screenshotBusy = false);
      }
    }
  }

  Future<void> _handleRevealScreenshot() async {
    final path = _savedScreenshotPath;
    if (path == null || widget.isWeb || _screenshotBusy) return;
    setState(() => _screenshotBusy = true);
    try {
      final revealer = widget.onRevealScreenshot ?? revealFeedbackScreenshot;
      final opened = await revealer(path);
      if (!mounted) return;
      _setNotice(
        opened
            ? 'Opened screenshot location in file manager.'
            : 'Unable to open file manager for this screenshot.',
        isError: !opened,
      );
    } on Object {
      if (!mounted) return;
      _setNotice(
        'Unable to open file manager for this screenshot.',
        isError: true,
      );
    } finally {
      if (mounted) {
        setState(() => _screenshotBusy = false);
      }
    }
  }

  void _setNotice(String message, {required bool isError}) {
    setState(() {
      _feedbackNotice = message;
      _noticeIsError = isError;
    });
  }

  void _discardUncommittedCapture() {
    if (_hasCommittedScreenshot) return;
    _capturedImage?.dispose();
    _capturedImage = null;
    _screenshotAnnotations = const [];
  }

  Future<void> _handleCaptureScreenshot() async {
    final capture = widget.onCaptureScreenshot;
    if (capture == null || _screenshotBusy) return;
    setState(() {
      _screenshotBusy = true;
      _feedbackNotice = null;
      _noticeIsError = false;
    });
    try {
      final image = await _ensureCapturedImage(capture);
      if (!mounted) return;
      if (image == null) {
        _setNotice(
          'Unable to capture screenshot of the active pane.',
          isError: true,
        );
        return;
      }
      final result = await showFtermScreenshotEditorDialog(
        context: context,
        image: image,
        palette: widget.palette,
        initialAnnotations: _screenshotAnnotations,
      );
      if (!mounted) return;
      if (result == null) return;
      switch (result.action) {
        case .savePng:
          await _saveAnnotatedScreenshot(image, result.annotations);
        case .copyToClipboard:
          await _copyAnnotatedScreenshot(image, result.annotations);
      }
    } on Object {
      if (!mounted) return;
      _setNotice(
        'Unable to capture screenshot of the active pane.',
        isError: true,
      );
    } finally {
      _discardUncommittedCapture();
      if (mounted) {
        setState(() => _screenshotBusy = false);
      }
    }
  }

  static String _extractScreenshotBasename(String savedPath) {
    final normalized = savedPath.trim();
    final ctx = normalized.contains('\\') ? p.windows : p.context;
    return ctx.basename(normalized);
  }

  Future<void> _handleCopyReport() async {
    final payload = _buildPayload();
    try {
      await _copyText(payload.fullMarkdown);
      if (!mounted) return;
      _setNotice('Copied issue report markdown to clipboard.', isError: false);
    } on Object {
      if (!mounted) return;
      _setNotice('Unable to copy report to clipboard.', isError: true);
    }
  }

  Future<void> _handleOpenOnGitHub() async {
    final payload = _buildPayload();
    var copied = false;
    if (payload.bodyTruncated) {
      try {
        await _copyText(payload.fullMarkdown);
        copied = true;
      } on Object {
        copied = false;
      }
    }
    widget.onOpenUrl(payload.uri);
    if (!mounted) return;
    if (payload.bodyTruncated && !copied) {
      _setNotice(
        'Opened GitHub issue, but clipboard copy failed — click Copy Report.',
        isError: true,
      );
    } else {
      _setNotice(
        payload.bodyTruncated
            ? 'Opened GitHub issue — full diagnostics copied to clipboard.'
            : 'Opened pre-filled GitHub issue in your browser.',
        isError: false,
      );
    }
  }

  void _onFieldChanged(String _) {
    if (_showPreview) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    return ListenableBuilder(
      listenable: _mergedListenable,
      builder: (_, _) {
        final env = _buildEnvironment();
        final logCount = widget.workspace.diagnosticLog.length;
        final canScreenshot =
            widget.onCaptureScreenshot != null &&
            widget.workspace.focusedPane != null;

        return Padding(
          padding: const EdgeInsets.all(16),
          child: FocusTraversalGroup(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: [
                buildFtermOverlayHeader(
                  title: 'Send Feedback & Report Issue',
                  palette: p,
                  onClose: widget.workspace.dismissOverlay,
                ),
                const SizedBox(height: 6),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: .min,
                      crossAxisAlignment: .stretch,
                      children: [
                        Text(
                          'Opens a pre-filled GitHub issue in your browser. '
                          'Nothing is sent automatically; relay URLs, tokens, '
                          'and terminal contents are never included unless '
                          'you attach a screenshot.',
                          style: TextStyle(color: p.muted, fontSize: 11),
                        ),
                        const SizedBox(height: 10),
                        _EnvironmentSummaryChip(
                          summary: env.compactSummary,
                          palette: p,
                        ),
                        const SizedBox(height: 10),
                        _FeedbackCategorySelector(
                          palette: p,
                          selected: _category,
                          onSelected: (c) => setState(() => _category = c),
                        ),
                        const SizedBox(height: 10),
                        TextField(
                          key: const ValueKey('feedback-title-field'),
                          controller: _titleCtrl,
                          decoration: _inputDeco(
                            label: 'Short summary (optional)',
                            hint: 'Brief title for the GitHub issue',
                            palette: p,
                          ),
                          onChanged: _onFieldChanged,
                        ),
                        const SizedBox(height: 8),
                        TextField(
                          key: const ValueKey('feedback-details-field'),
                          controller: _detailsCtrl,
                          minLines: 3,
                          maxLines: 5,
                          decoration: _inputDeco(
                            label: '${_category.detailsHeading} (optional)',
                            hint: _category.detailsHint,
                            palette: p,
                          ),
                          onChanged: _onFieldChanged,
                        ),
                        const SizedBox(height: 6),
                        _FeedbackDiagnosticToggles(
                          palette: p,
                          includeWorkspaceState: _includeWorkspaceState,
                          includeDiagnosticLogs: _includeDiagnosticLogs,
                          logCount: logCount,
                          onWorkspaceStateChanged: (v) =>
                              setState(() => _includeWorkspaceState = v),
                          onDiagnosticLogsChanged: (v) =>
                              setState(() => _includeDiagnosticLogs = v),
                        ),
                        _FeedbackPreviewSection(
                          palette: p,
                          expanded: _showPreview,
                          markdown: _showPreview
                              ? _buildPayload().fullMarkdown
                              : null,
                          onToggle: () =>
                              setState(() => _showPreview = !_showPreview),
                        ),
                      ],
                    ),
                  ),
                ),
                if (_hasCommittedScreenshot && _capturedImage != null) ...[
                  const SizedBox(height: 8),
                  _ScreenshotAttachmentBar(
                    palette: p,
                    isWeb: widget.isWeb,
                    savedPath: _savedScreenshotPath,
                    annotationSummary: formatAnnotationSummary(
                      _screenshotAnnotations,
                    ),
                    busy: _screenshotBusy,
                    onRevealPath: () => unawaited(_handleRevealScreenshot()),
                    onCopyImage: () =>
                        unawaited(_handleCopyCurrentScreenshot()),
                  ),
                ],
                if (_feedbackNotice case final notice?) ...[
                  const SizedBox(height: 8),
                  _FeedbackNoticeBanner(
                    notice: notice,
                    isError: _noticeIsError,
                    palette: p,
                  ),
                ],
                const SizedBox(height: 10),
                _FeedbackActionBar(
                  palette: p,
                  canScreenshot: canScreenshot,
                  capturingScreenshot: _screenshotBusy,
                  hasCapturedScreenshot: _hasCommittedScreenshot,
                  onCaptureScreenshot: () =>
                      unawaited(_handleCaptureScreenshot()),
                  onCopyReport: () => unawaited(_handleCopyReport()),
                  onOpenGitHub: () => unawaited(_handleOpenOnGitHub()),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  static InputDecoration _inputDeco({
    required String label,
    required String hint,
    required FtermOverlayPalette palette,
  }) => InputDecoration(
    labelText: label,
    hintText: hint,
    labelStyle: TextStyle(color: palette.muted, fontSize: 11),
    hintStyle: TextStyle(
      color: palette.muted.withValues(alpha: 0.7),
      fontSize: 11,
    ),
    isDense: true,
    border: OutlineInputBorder(borderSide: BorderSide(color: palette.border)),
    enabledBorder: OutlineInputBorder(
      borderSide: BorderSide(color: palette.border),
    ),
  );
}

final class _ScreenshotAttachmentBar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool isWeb;
  final String? savedPath;
  final String annotationSummary;
  final bool busy;
  final VoidCallback onRevealPath;
  final VoidCallback onCopyImage;

  const _ScreenshotAttachmentBar({
    required this.palette,
    required this.isWeb,
    required this.savedPath,
    required this.annotationSummary,
    required this.busy,
    required this.onRevealPath,
    required this.onCopyImage,
  });

  @override
  Widget build(BuildContext context) {
    final path = savedPath;
    final canReveal = path != null && !isWeb;
    return Material(
      key: const ValueKey('feedback-screenshot-bar'),
      color: palette.surfaceAlt,
      clipBehavior: .antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(6),
        side: BorderSide(color: palette.border),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        child: Row(
          children: [
            Expanded(
              child: canReveal
                  ? Tooltip(
                      message: 'Open in file manager',
                      child: InkWell(
                        key: const ValueKey('feedback-reveal-screenshot'),
                        onTap: busy ? null : onRevealPath,
                        borderRadius: BorderRadius.circular(4),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 2),
                          child: Row(
                            children: [
                              Icon(
                                Icons.folder_open_outlined,
                                size: 14,
                                color: palette.accent,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  path,
                                  overflow: .ellipsis,
                                  style: TextStyle(
                                    color: palette.accent,
                                    fontSize: 11,
                                    decoration: .underline,
                                    decorationColor: palette.accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    )
                  : Row(
                      children: [
                        Icon(
                          Icons.image_outlined,
                          size: 14,
                          color: path != null ? palette.muted : palette.accent,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            path ?? 'Screenshot ready · $annotationSummary',
                            overflow: .ellipsis,
                            style: TextStyle(
                              color: palette.foreground,
                              fontSize: 11,
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
            const SizedBox(width: 8),
            BlenderButton(
              buttonKey: const ValueKey('feedback-copy-screenshot'),
              label: 'Copy Image',
              icon: Icons.copy_outlined,
              variant: .ghost,
              foregroundColor: palette.accent,
              palette: palette,
              onPressed: busy ? null : onCopyImage,
            ),
          ],
        ),
      ),
    );
  }
}

final class _FeedbackCategorySelector extends StatelessWidget {
  final FtermOverlayPalette palette;
  final FeedbackCategory selected;
  final ValueChanged<FeedbackCategory> onSelected;

  const _FeedbackCategorySelector({
    required this.palette,
    required this.selected,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    return BlenderSegmentedControl<FeedbackCategory>(
      palette: palette,
      value: selected,
      onChanged: onSelected,
      options: [
        for (final category in FeedbackCategory.values)
          BlenderSegmentedOption(
            value: category,
            label: category.label,
            key: ValueKey('feedback-category-${category.name}'),
          ),
      ],
    );
  }
}

final class _FeedbackDiagnosticToggles extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool includeWorkspaceState;
  final bool includeDiagnosticLogs;
  final int logCount;
  final ValueChanged<bool> onWorkspaceStateChanged;
  final ValueChanged<bool> onDiagnosticLogsChanged;

  const _FeedbackDiagnosticToggles({
    required this.palette,
    required this.includeWorkspaceState,
    required this.includeDiagnosticLogs,
    required this.logCount,
    required this.onWorkspaceStateChanged,
    required this.onDiagnosticLogsChanged,
  });

  @override
  Widget build(BuildContext context) {
    final hasLogs = logCount > 0;
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        BlenderCheckbox(
          key: const ValueKey('feedback-include-state'),
          value: includeWorkspaceState,
          onChanged: onWorkspaceStateChanged,
          palette: palette,
          expandLabel: true,
          label: Text(
            'Include workspace state (tabs, layout, theme, PTY size)',
            style: TextStyle(fontSize: 11.5, color: palette.foreground),
          ),
        ),
        const SizedBox(height: 2),
        BlenderCheckbox(
          key: const ValueKey('feedback-include-logs'),
          value: hasLogs && includeDiagnosticLogs,
          onChanged: hasLogs ? onDiagnosticLogsChanged : null,
          palette: palette,
          expandLabel: true,
          label: Text(
            hasLogs
                ? 'Include recent event codes ($logCount, no text/URLs)'
                : 'Include recent event codes (none recorded)',
            style: TextStyle(
              fontSize: 11.5,
              color: hasLogs ? palette.foreground : palette.muted,
            ),
          ),
        ),
      ],
    );
  }
}

final class _FeedbackPreviewSection extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool expanded;
  final String? markdown;
  final VoidCallback onToggle;

  const _FeedbackPreviewSection({
    required this.palette,
    required this.expanded,
    required this.markdown,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        Align(
          alignment: .centerLeft,
          child: BlenderButton(
            buttonKey: const ValueKey('feedback-toggle-preview'),
            label: expanded ? 'Hide issue preview' : 'Preview issue body',
            icon: expanded
                ? Icons.keyboard_arrow_up
                : Icons.keyboard_arrow_down,
            variant: .ghost,
            foregroundColor: palette.accent,
            palette: palette,
            onPressed: onToggle,
          ),
        ),
        if (expanded && markdown != null) ...[
          Container(
            key: const ValueKey('feedback-preview-box'),
            constraints: const BoxConstraints(maxHeight: 140),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: palette.surfaceAlt,
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: palette.border),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                markdown!,
                style: TextStyle(
                  color: palette.foreground,
                  fontFamily: castPrimaryFontFamily,
                  fontSize: 10.5,
                  height: 1.35,
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

final class _FeedbackNoticeBanner extends StatelessWidget {
  final String notice;
  final bool isError;
  final FtermOverlayPalette palette;

  const _FeedbackNoticeBanner({
    required this.notice,
    required this.isError,
    required this.palette,
  });

  @override
  Widget build(BuildContext context) {
    final tint = isError ? palette.danger : palette.accent;
    return Container(
      key: const ValueKey('feedback-status-notice'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: tint.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: tint.withValues(alpha: 0.35)),
      ),
      child: Text(
        notice,
        style: TextStyle(
          color: isError ? palette.danger : palette.foreground,
          fontSize: 11,
        ),
      ),
    );
  }
}

final class _FeedbackActionBar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool canScreenshot;
  final bool capturingScreenshot;
  final bool hasCapturedScreenshot;
  final VoidCallback onCaptureScreenshot;
  final VoidCallback onCopyReport;
  final VoidCallback onOpenGitHub;

  const _FeedbackActionBar({
    required this.palette,
    required this.canScreenshot,
    required this.capturingScreenshot,
    required this.hasCapturedScreenshot,
    required this.onCaptureScreenshot,
    required this.onCopyReport,
    required this.onOpenGitHub,
  });

  @override
  Widget build(BuildContext context) {
    final screenshotLabel = capturingScreenshot
        ? 'Working...'
        : hasCapturedScreenshot
        ? 'Edit Screenshot'
        : 'Screenshot...';
    return Wrap(
      alignment: .end,
      spacing: 8,
      runSpacing: 8,
      children: [
        if (canScreenshot)
          BlenderButton(
            buttonKey: const ValueKey('feedback-save-screenshot'),
            label: screenshotLabel,
            icon: hasCapturedScreenshot
                ? Icons.edit_outlined
                : Icons.camera_alt_outlined,
            palette: palette,
            onPressed: capturingScreenshot ? null : onCaptureScreenshot,
          ),
        BlenderButton(
          buttonKey: const ValueKey('feedback-copy-report'),
          label: 'Copy Report',
          icon: Icons.copy_outlined,
          palette: palette,
          onPressed: onCopyReport,
        ),
        BlenderButton(
          buttonKey: const ValueKey('feedback-open-github'),
          label: 'Open GitHub Issue',
          icon: Icons.open_in_new,
          variant: .primary,
          palette: palette,
          onPressed: onOpenGitHub,
        ),
      ],
    );
  }
}

final class _EnvironmentSummaryChip extends StatelessWidget {
  final String summary;
  final FtermOverlayPalette palette;

  const _EnvironmentSummaryChip({required this.summary, required this.palette});

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('feedback-env-summary'),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: palette.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: palette.border),
      ),
      child: Row(
        children: [
          Icon(Icons.verified_outlined, size: 13, color: palette.accent),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              summary,
              overflow: .ellipsis,
              style: TextStyle(color: palette.foreground, fontSize: 11),
            ),
          ),
        ],
      ),
    );
  }
}
