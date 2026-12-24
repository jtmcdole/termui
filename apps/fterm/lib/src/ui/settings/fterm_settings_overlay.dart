import 'dart:async';

import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent;
import 'package:material_ui/material_ui.dart';

import '../../commands/fterm_capability_context.dart';
import '../../file_drop_bridge.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../fterm_overlays.dart';
import 'bundle_file_adapter.dart';
import 'fterm_automation_settings_tab.dart';
import 'fterm_connections_settings_tab.dart';
import 'fterm_keyboard_settings_tab.dart';
import 'settings_catalog.dart';
import 'settings_primitives.dart';
import 'settings_sections.dart';
import 'settings_shader_panels.dart';
import 'settings_transfer_dialog.dart';
import 'settings_transfer_machine.dart';
import 'settings_transfer_view_model.dart';

/// Blender-inspired Settings modal featuring a grouped left category rail,
/// collapsible two-column property panels, live cross-category search, and a
/// bottom-left settings action menu.
final class FtermSettingsOverlay extends StatefulWidget {
  /// Backing workspace coordinator.
  final FtermWorkspaceController workspace;

  /// Overlay color palette derived from the active terminal theme.
  final FtermOverlayPalette palette;

  /// External URL launcher invoked for release links.
  final UrlOpener onOpenUrl;

  /// Native file picker invoked from `Settings -> Connections` for TLS CA certs.
  final TlsCaFilePicker onPickTlsCaFile;

  /// Whether this host renders in Web mode.
  final bool isWeb;

  /// Optional platform override for hermetic cross-platform testing.
  final TargetPlatform? platformOverride;

  /// Optional runtime feature flag override. When omitted, inherits
  /// `workspace.enabledFeatures`.
  final Set<String>? enabledFeatures;

  /// Creates the overhauled Settings modal overlay.
  const FtermSettingsOverlay({
    super.key,
    required this.workspace,
    required this.palette,
    required this.onOpenUrl,
    required this.isWeb,
    this.onPickTlsCaFile = pickTlsCaCertificatePath,
    this.platformOverride,
    this.enabledFeatures,
  });

  @override
  State<FtermSettingsOverlay> createState() => _FtermSettingsOverlayState();
}

final class _FtermSettingsOverlayState extends State<FtermSettingsOverlay> {
  static const Duration _statusFeedbackDuration = Duration(seconds: 3);

  late final TextEditingController _searchCtrl;
  final FocusNode _overlayFocusNode = FocusNode(
    debugLabel: 'fterm-settings-overlay',
  );
  final FocusNode _searchFocusNode = FocusNode(
    debugLabel: 'fterm-settings-search',
  );
  final ScrollController _contentScrollCtrl = ScrollController();

  late FtermSettingsSection _activeSection;
  final Set<String> _collapsedPanels = <String>{
    ...SettingsCatalog.defaultCollapsedPanels,
  };
  final Map<String, GlobalKey> _panelAnchorKeys = <String, GlobalKey>{};
  final FtermConnectionsDraftController _connectionsDraft =
      FtermConnectionsDraftController();
  String? _pendingScrollPanelId;
  String _searchQuery = '';
  bool _confirmingReset = false;
  VoidCallback? _pendingUnsavedAction;
  bool _savingUnsavedDraft = false;
  String? _statusFeedback;
  Timer? _statusTimer;

  bool get _isSearching => _searchQuery.trim().isNotEmpty;

  bool get _supportsUpdates =>
      widget.workspace.updateViewModel.isSupportedDesktop;

  TargetPlatform _effectivePlatform(BuildContext context) =>
      widget.platformOverride ??
      (mounted ? Theme.of(context).platform : defaultTargetPlatform);

  FtermSettingsSection _resolveSection(FtermSettingsSection candidate) =>
      SettingsCatalog.resolveVisibleSection(
        candidate,
        isWeb: widget.isWeb,
        isDesktopHost: widget.workspace.isDesktopHost,
        supportsUpdates: _supportsUpdates,
      );

  @override
  void initState() {
    super.initState();
    _searchCtrl = TextEditingController();
    final initial =
        widget.workspace.consumeRequestedSettingsSection() ??
        widget.workspace.lastSettingsSection;
    _activeSection = _resolveSection(initial);
    widget.workspace.rememberSettingsSection(_activeSection);
    _scheduleScrollToPanel(widget.workspace.consumeRequestedSettingsPanelId());
    _scheduleTransferMode(
      widget.workspace.consumeRequestedSettingsTransferMode(),
    );
    widget.workspace.chromeNotifier.addListener(_onWorkspaceChromeChanged);
    widget.workspace.setOverlayDismissInterceptor(_interceptEscapeDismiss);
    _connectionsDraft.addListener(_onConnectionsDraftChanged);
  }

  @override
  void didUpdateWidget(FtermSettingsOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.workspace, widget.workspace)) {
      oldWidget.workspace.setOverlayDismissInterceptor(null);
      oldWidget.workspace.chromeNotifier.removeListener(
        _onWorkspaceChromeChanged,
      );
      widget.workspace.chromeNotifier.addListener(_onWorkspaceChromeChanged);
      widget.workspace.setOverlayDismissInterceptor(_interceptEscapeDismiss);
    }
    _consumeRequestedSection();
  }

  @override
  void dispose() {
    widget.workspace.setOverlayDismissInterceptor(null);
    widget.workspace.chromeNotifier.removeListener(_onWorkspaceChromeChanged);
    _connectionsDraft
      ..removeListener(_onConnectionsDraftChanged)
      ..dispose();
    _statusTimer?.cancel();
    _transferMachine.forceCloseOnDispose();
    _searchCtrl.dispose();
    _overlayFocusNode.dispose();
    _searchFocusNode.dispose();
    _contentScrollCtrl.dispose();
    super.dispose();
  }

  void _onConnectionsDraftChanged() {
    if (!mounted) return;
    if (!_connectionsDraft.hasUnsavedChanges && _pendingUnsavedAction != null) {
      setState(() => _pendingUnsavedAction = null);
      return;
    }
    setState(() {});
  }

  bool _interceptEscapeDismiss() {
    if (!mounted) return false;
    if (_pendingUnsavedAction != null) {
      setState(() => _pendingUnsavedAction = null);
      return true;
    }
    if (_connectionsDraft.hasUnsavedChanges) {
      setState(() => _pendingUnsavedAction = widget.workspace.dismissOverlay);
      return true;
    }
    return false;
  }

  void _runGuardedNavigation(VoidCallback action) {
    if (_connectionsDraft.hasUnsavedChanges) {
      setState(() => _pendingUnsavedAction = action);
      return;
    }
    action();
  }

  Future<void> _confirmSaveUnsavedAndContinue() async {
    final pending = _pendingUnsavedAction;
    if (pending == null || _savingUnsavedDraft) return;
    setState(() => _savingUnsavedDraft = true);
    final saved = await _connectionsDraft.saveDraft();
    if (!mounted) return;
    setState(() {
      _savingUnsavedDraft = false;
      _pendingUnsavedAction = null;
    });
    if (saved) {
      pending();
    }
  }

  void _discardUnsavedAndContinue() {
    final pending = _pendingUnsavedAction;
    _connectionsDraft.discardDraft();
    setState(() => _pendingUnsavedAction = null);
    pending?.call();
  }

  void _applyRequestedSection(
    FtermSettingsSection resolved,
    String? requestedPanel,
  ) {
    _activeSection = resolved;
    widget.workspace.rememberSettingsSection(_activeSection);
    if (_searchQuery.isNotEmpty) {
      _searchCtrl.clear();
      _searchQuery = '';
    }
    _scheduleScrollToPanel(requestedPanel);
  }

  void _consumeRequestedSection() {
    final requested = widget.workspace.consumeRequestedSettingsSection();
    final requestedPanel = widget.workspace.consumeRequestedSettingsPanelId();
    final requestedTransfer = widget.workspace
        .consumeRequestedSettingsTransferMode();
    if (requested != null) {
      final resolved = _resolveSection(requested);
      if (resolved != _activeSection &&
          _activeSection == .connections &&
          _connectionsDraft.hasUnsavedChanges) {
        _runGuardedNavigation(() {
          if (!mounted) return;
          setState(() => _applyRequestedSection(resolved, requestedPanel));
          _scheduleTransferMode(requestedTransfer);
        });
        return;
      }
      _applyRequestedSection(resolved, requestedPanel);
      _scheduleTransferMode(requestedTransfer);
      return;
    }
    _scheduleScrollToPanel(requestedPanel);
    _scheduleTransferMode(requestedTransfer);
  }

  final SettingsTransferMachine _transferMachine = SettingsTransferMachine();

  void _scheduleTransferMode(SettingsTransferMode? mode) {
    if (mode == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (mode == .importBundle) {
        _runGuardedNavigation(() => unawaited(_openTransferDialog(mode)));
      } else {
        unawaited(_openTransferDialog(mode));
      }
    });
  }

  Future<void> _openTransferDialog(SettingsTransferMode mode) async {
    if (!_transferMachine.tryOpen(mode)) return;
    final viewModel = SettingsTransferViewModel(
      service: widget.workspace.createSettingsPortabilityService(
        sourcePlatform: widget.isWeb ? 'web' : 'desktop',
      ),
      fileAdapter: createPlatformBundleFileAdapter(),
      onImportApplied: widget.workspace.reloadAfterBundleImport,
      machine: _transferMachine,
      hasDirtyShaderEditor: widget.workspace.hasAnyDirtyShaderEditor,
      hasUnsavedConnectionsDraft: _connectionsDraft.hasUnsavedChanges,
    );
    try {
      final feedback = await showSettingsTransferDialog(
        context: context,
        mode: mode,
        viewModel: viewModel,
        palette: widget.palette,
      );
      if (mounted && feedback != null && feedback.isNotEmpty) {
        _showStatusFeedback(feedback);
      }
    } finally {
      _transferMachine.tryAbort();
      viewModel.dispose();
      _restoreOverlayFocus();
    }
  }

  GlobalKey _anchorKeyForPanel(String panelId) => _panelAnchorKeys.putIfAbsent(
    panelId,
    () => GlobalKey(debugLabel: 'settings-anchor-$panelId'),
  );

  void _scheduleScrollToPanel(String? panelId) {
    if (panelId == null || panelId.isEmpty) return;
    _collapsedPanels.remove(panelId);
    _pendingScrollPanelId = panelId;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final targetId = _pendingScrollPanelId;
      if (targetId == null) return;
      final anchorCtx = _panelAnchorKeys[targetId]?.currentContext;
      if (anchorCtx == null) return;
      _pendingScrollPanelId = null;
      unawaited(
        Scrollable.ensureVisible(
          anchorCtx,
          alignment: 0.0,
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  void _onWorkspaceChromeChanged() {
    if (!mounted) return;
    _consumeRequestedSection();
    setState(() {});
  }

  bool _isPanelExpanded(String panelId) => !_collapsedPanels.contains(panelId);

  void _togglePanel(String panelId) {
    setState(() {
      if (!_collapsedPanels.remove(panelId)) {
        _collapsedPanels.add(panelId);
      }
    });
  }

  void _selectSection(FtermSettingsSection section) {
    final resolved = _resolveSection(section);
    if (resolved == _activeSection && _searchQuery.isEmpty) return;
    _runGuardedNavigation(() {
      if (!mounted) return;
      widget.workspace.rememberSettingsSection(resolved);
      setState(() {
        _activeSection = resolved;
        if (_searchQuery.isNotEmpty) {
          _searchCtrl.clear();
          _searchQuery = '';
        }
      });
      if (_contentScrollCtrl.hasClients) {
        _contentScrollCtrl.jumpTo(0);
      }
    });
  }

  void _handleSearchChanged(String value) {
    final willSearch = value.trim().isNotEmpty;
    if (willSearch &&
        !_isSearching &&
        _activeSection == .connections &&
        _connectionsDraft.hasUnsavedChanges) {
      _searchCtrl.clear();
      _runGuardedNavigation(() {
        if (!mounted) return;
        _searchCtrl.text = value;
        _searchCtrl.selection = TextSelection.collapsed(offset: value.length);
        setState(() => _searchQuery = value);
      });
      return;
    }
    setState(() => _searchQuery = value);
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() => _searchQuery = '');
    if (_searchFocusNode.hasFocus) {
      _overlayFocusNode.requestFocus();
    }
  }

  void _restoreOverlayFocus() {
    if (mounted) {
      _overlayFocusNode.requestFocus();
    }
  }

  void _showStatusFeedback(String message) {
    _statusTimer?.cancel();
    setState(() => _statusFeedback = message);
    _statusTimer = Timer(_statusFeedbackDuration, () {
      if (!mounted) return;
      setState(() => _statusFeedback = null);
    });
  }

  void _handlePrefsMenuAction(SettingsPrefsMenuAction action) {
    switch (action) {
      case .reloadFromStorage:
        widget.workspace.reloadSettingsFromStorage();
        _showStatusFeedback('Reloaded from storage');
      case .exportBundle:
        unawaited(_openTransferDialog(.exportBundle));
      case .importBundle:
        _runGuardedNavigation(
          () => unawaited(_openTransferDialog(.importBundle)),
        );
      case .resetAllToDefaults:
        setState(() => _confirmingReset = true);
    }
    _restoreOverlayFocus();
  }

  void _confirmResetToDefaults() {
    widget.workspace.resetSettingsToDefaults();
    setState(() => _confirmingReset = false);
    _showStatusFeedback('Settings reset to defaults');
    _restoreOverlayFocus();
  }

  KeyEventResult _handleKeyEvent(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent) return .ignored;
    final kb = HardwareKeyboard.instance;
    final platform = _effectivePlatform(context);
    final isFindChord =
        event.logicalKey == .keyF &&
        !kb.isAltPressed &&
        !kb.isShiftPressed &&
        (platform == .macOS
            ? kb.isMetaPressed && !kb.isControlPressed
            : kb.isControlPressed && !kb.isMetaPressed);
    if (isFindChord) {
      _searchFocusNode.requestFocus();
      _searchCtrl.selection = TextSelection(
        baseOffset: 0,
        extentOffset: _searchCtrl.text.length,
      );
      return .handled;
    }
    if (event.logicalKey == .escape) {
      if (_confirmingReset) {
        setState(() => _confirmingReset = false);
        return .handled;
      }
      if (_isSearching) {
        _clearSearch();
        return .handled;
      }
    }
    return .ignored;
  }

  @override
  Widget build(BuildContext context) {
    final workspace = widget.workspace;
    final palette = widget.palette;
    final activeSection = _resolveSection(_activeSection);
    final visibleSections = SettingsCatalog.visibleSections(
      isWeb: widget.isWeb,
      isDesktopHost: workspace.isDesktopHost,
      supportsUpdates: _supportsUpdates,
    );
    final isSearching = _isSearching;
    final platform = _effectivePlatform(context);
    final capabilities = FtermCapabilityContext.fromWorkspace(
      workspace,
      isWeb: widget.isWeb,
      platform: platform,
      supportsUpdates: _supportsUpdates,
      enabledFeatures: widget.enabledFeatures,
    );
    final searchResult = isSearching
        ? SettingsCatalog.search(_searchQuery, capabilities: capabilities)
        : const SettingsSearchResult(
            sectionMatchCounts: <FtermSettingsSection, int>{},
            panelMatches: <SettingsSearchPanelMatch>[],
            totalMatches: 0,
          );

    return Focus(
      focusNode: _overlayFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Column(
        crossAxisAlignment: .stretch,
        children: [
          _SettingsHeaderBar(
            palette: palette,
            searchController: _searchCtrl,
            searchFocusNode: _searchFocusNode,
            searchQuery: _searchQuery,
            shortcutHint: platform == .macOS ? '⌘F' : 'Ctrl+F',
            onSearchChanged: _handleSearchChanged,
            onClearSearch: _clearSearch,
            onClose: () => _runGuardedNavigation(workspace.dismissOverlay),
          ),
          Divider(height: 1, thickness: 1, color: palette.border),
          Expanded(
            child: Row(
              crossAxisAlignment: .stretch,
              children: [
                ListenableBuilder(
                  listenable: workspace.updateViewModel,
                  builder: (_, _) => BlenderSidebarRail(
                    sections: visibleSections,
                    activeSection: activeSection,
                    isSearching: isSearching,
                    searchMatchCounts: searchResult.sectionMatchCounts,
                    showUpdateDot:
                        !widget.isWeb &&
                        workspace.updateViewModel.hasActionableUpdate,
                    palette: palette,
                    onSelectSection: _selectSection,
                    onMenuAction: _handlePrefsMenuAction,
                    onMenuCanceled: _restoreOverlayFocus,
                  ),
                ),
                VerticalDivider(width: 1, thickness: 1, color: palette.border),
                Expanded(
                  child: Column(
                    crossAxisAlignment: .stretch,
                    children: [
                      if (_pendingUnsavedAction != null)
                        _UnsavedConnectionsBanner(
                          palette: palette,
                          saving: _savingUnsavedDraft,
                          onCancel: () {
                            setState(() => _pendingUnsavedAction = null);
                            _restoreOverlayFocus();
                          },
                          onDiscard: _discardUnsavedAndContinue,
                          onSave: () =>
                              unawaited(_confirmSaveUnsavedAndContinue()),
                        ),
                      if (_confirmingReset)
                        _ResetConfirmBanner(
                          palette: palette,
                          onCancel: () {
                            setState(() => _confirmingReset = false);
                            _restoreOverlayFocus();
                          },
                          onConfirm: _confirmResetToDefaults,
                        ),
                      Expanded(
                        child: !isSearching && activeSection == .connections
                            ? Padding(
                                padding: const .all(14),
                                child: FtermConnectionsSettingsTab(
                                  workspace: workspace,
                                  palette: palette,
                                  onPickTlsCaFile: widget.onPickTlsCaFile,
                                  onSelectSection: _selectSection,
                                  draftController: _connectionsDraft,
                                  onGuardAction: _runGuardedNavigation,
                                  platformOverride: platform,
                                  filter: SettingsPanelFilter(
                                    isPanelExpanded: _isPanelExpanded,
                                    onTogglePanel: _togglePanel,
                                    panelAnchorKey: _anchorKeyForPanel,
                                  ),
                                ),
                              )
                            : Scrollbar(
                                controller: _contentScrollCtrl,
                                thumbVisibility: true,
                                child: SingleChildScrollView(
                                  controller: _contentScrollCtrl,
                                  padding: const .all(14),
                                  child: isSearching
                                      ? _SettingsSearchResultsBody(
                                          workspace: workspace,
                                          palette: palette,
                                          onOpenUrl: widget.onOpenUrl,
                                          onPickTlsCaFile:
                                              widget.onPickTlsCaFile,
                                          onSelectSection: _selectSection,
                                          onExportBundle: () =>
                                              _handlePrefsMenuAction(
                                                .exportBundle,
                                              ),
                                          onImportBundle: () =>
                                              _handlePrefsMenuAction(
                                                .importBundle,
                                              ),
                                          capabilities: capabilities,
                                          searchQuery: _searchQuery,
                                          result: searchResult,
                                          onClearSearch: _clearSearch,
                                        )
                                      : _SettingsSectionContent(
                                          section: activeSection,
                                          workspace: workspace,
                                          palette: palette,
                                          onOpenUrl: widget.onOpenUrl,
                                          onPickTlsCaFile:
                                              widget.onPickTlsCaFile,
                                          onSelectSection: _selectSection,
                                          onExportBundle: () =>
                                              _handlePrefsMenuAction(
                                                .exportBundle,
                                              ),
                                          onImportBundle: () =>
                                              _handlePrefsMenuAction(
                                                .importBundle,
                                              ),
                                          capabilities: capabilities,
                                          filter: SettingsPanelFilter(
                                            isPanelExpanded: _isPanelExpanded,
                                            onTogglePanel: _togglePanel,
                                            panelAnchorKey: _anchorKeyForPanel,
                                          ),
                                        ),
                                ),
                              ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, thickness: 1, color: palette.border),
          _SettingsFooterBar(
            workspace: workspace,
            palette: palette,
            statusFeedback: _statusFeedback,
            hasUnsavedConnections: _connectionsDraft.hasUnsavedChanges,
            onOpenAbout: () =>
                _runGuardedNavigation(() => workspace.setOverlay(.about)),
            onDone: () => _runGuardedNavigation(workspace.dismissOverlay),
          ),
        ],
      ),
    );
  }
}

final class _SettingsSectionContent extends StatelessWidget {
  final FtermSettingsSection section;
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final UrlOpener onOpenUrl;
  final TlsCaFilePicker onPickTlsCaFile;
  final ValueChanged<FtermSettingsSection>? onSelectSection;
  final VoidCallback? onExportBundle;
  final VoidCallback? onImportBundle;
  final FtermCapabilityContext capabilities;
  final SettingsPanelFilter filter;

  const _SettingsSectionContent({
    required this.section,
    required this.workspace,
    required this.palette,
    required this.onOpenUrl,
    required this.onPickTlsCaFile,
    required this.capabilities,
    required this.filter,
    this.onSelectSection,
    this.onExportBundle,
    this.onImportBundle,
  });

  @override
  Widget build(BuildContext context) => switch (section) {
    .interface => SettingsInterfaceSection(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
    .themes => SettingsThemesSection(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
    .typography => SettingsTypographySection(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
    .shaders => SettingsShadersSection(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
    .keyboard => FtermKeyboardSettingsTab(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
    .shell => SettingsShellSection(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
    .connections => FtermConnectionsSettingsTab(
      workspace: workspace,
      palette: palette,
      filter: filter,
      onPickTlsCaFile: onPickTlsCaFile,
      onSelectSection: onSelectSection,
    ),
    .system => SettingsSystemSection(
      workspace: workspace,
      palette: palette,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
      onExportBundle: onExportBundle,
      onImportBundle: onImportBundle,
    ),
    .automation => FtermAutomationSettingsTab(
      driver: workspace.automationDriver,
      palette: palette,
      filter: filter,
    ),
    .updates => SettingsUpdatesSection(
      workspace: workspace,
      palette: palette,
      onOpenUrl: onOpenUrl,
      isWeb: capabilities.isWeb,
      platformOverride: capabilities.platform,
      capabilities: capabilities,
      filter: filter,
    ),
  };
}

final class _SettingsSearchResultsBody extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final UrlOpener onOpenUrl;
  final TlsCaFilePicker onPickTlsCaFile;
  final ValueChanged<FtermSettingsSection> onSelectSection;
  final VoidCallback? onExportBundle;
  final VoidCallback? onImportBundle;
  final FtermCapabilityContext capabilities;
  final String searchQuery;
  final SettingsSearchResult result;
  final VoidCallback onClearSearch;

  const _SettingsSearchResultsBody({
    required this.workspace,
    required this.palette,
    required this.onOpenUrl,
    required this.onPickTlsCaFile,
    required this.onSelectSection,
    required this.capabilities,
    required this.searchQuery,
    required this.result,
    required this.onClearSearch,
    this.onExportBundle,
    this.onImportBundle,
  });

  @override
  Widget build(BuildContext context) {
    if (result.totalMatches == 0) {
      return Center(
        child: Padding(
          padding: const .symmetric(vertical: 40),
          child: Column(
            key: const ValueKey('settings-search-empty'),
            mainAxisSize: .min,
            children: [
              Icon(
                Icons.search_off,
                size: 28,
                color: palette.muted.withValues(alpha: 0.6),
              ),
              const SizedBox(height: 8),
              Text(
                'No settings match "${searchQuery.trim()}"',
                style: TextStyle(color: palette.muted, fontSize: 12),
              ),
              const SizedBox(height: 10),
              BlenderButton(
                buttonKey: const ValueKey('settings-search-clear-empty'),
                label: 'Clear Search',
                palette: palette,
                onPressed: onClearSearch,
              ),
            ],
          ),
        ),
      );
    }

    final matchWord = result.totalMatches == 1 ? 'setting' : 'settings';
    return SettingsSpacedColumn(
      key: const ValueKey('settings-search-results'),
      children: [
        Text(
          '${result.totalMatches} matching $matchWord',
          key: const ValueKey('settings-search-count'),
          style: TextStyle(color: palette.muted, fontSize: 11),
        ),
        for (final match in result.panelMatches)
          _SettingsSectionContent(
            section: match.sectionMeta.section,
            workspace: workspace,
            palette: palette,
            onOpenUrl: onOpenUrl,
            onPickTlsCaFile: onPickTlsCaFile,
            onSelectSection: onSelectSection,
            onExportBundle: onExportBundle,
            onImportBundle: onImportBundle,
            capabilities: capabilities,
            filter: SettingsPanelFilter(
              onlyPanelId: match.panelId,
              visibleItemIds: match.matchedItemIds,
              categoryBreadcrumb: match.sectionMeta.label,
            ),
          ),
      ],
    );
  }
}

final class _SettingsHeaderBar extends StatelessWidget {
  final FtermOverlayPalette palette;
  final TextEditingController searchController;
  final FocusNode searchFocusNode;
  final String searchQuery;
  final String shortcutHint;
  final ValueChanged<String> onSearchChanged;
  final VoidCallback onClearSearch;
  final VoidCallback onClose;

  const _SettingsHeaderBar({
    required this.palette,
    required this.searchController,
    required this.searchFocusNode,
    required this.searchQuery,
    required this.shortcutHint,
    required this.onSearchChanged,
    required this.onClearSearch,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) => Padding(
    padding: const .fromLTRB(14, 9, 10, 9),
    child: Row(
      children: [
        Text(
          'Settings',
          style: TextStyle(
            color: palette.foreground,
            fontWeight: .w600,
            fontSize: 13,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Align(
            alignment: .centerRight,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 280),
              child: SizedBox(
                height: 28,
                child: TextField(
                  key: const ValueKey('settings-search-field'),
                  controller: searchController,
                  focusNode: searchFocusNode,
                  onChanged: onSearchChanged,
                  style: TextStyle(color: palette.foreground, fontSize: 11.5),
                  decoration: InputDecoration(
                    isDense: true,
                    filled: true,
                    fillColor: palette.surfaceAlt,
                    hintText: 'Search settings…',
                    hintStyle: TextStyle(
                      color: palette.muted.withValues(alpha: 0.75),
                      fontSize: 11,
                    ),
                    contentPadding: const .symmetric(
                      horizontal: 8,
                      vertical: 5,
                    ),
                    prefixIcon: Icon(
                      Icons.search,
                      size: 14,
                      color: palette.muted,
                    ),
                    prefixIconConstraints: const BoxConstraints.tightFor(
                      width: 28,
                      height: 28,
                    ),
                    suffixIcon: searchQuery.isNotEmpty
                        ? Center(
                            widthFactor: 1,
                            child: BlenderIconButton(
                              buttonKey: const ValueKey(
                                'settings-search-clear',
                              ),
                              tooltip: 'Clear search (Esc)',
                              variant: .ghost,
                              size: 24,
                              iconSize: 14,
                              iconColor: palette.muted,
                              icon: Icons.close,
                              palette: palette,
                              onPressed: onClearSearch,
                            ),
                          )
                        : Padding(
                            padding: const .only(right: 8),
                            child: Center(
                              widthFactor: 1,
                              child: Text(
                                shortcutHint,
                                style: TextStyle(
                                  color: palette.muted.withValues(alpha: 0.65),
                                  fontSize: 9.5,
                                ),
                              ),
                            ),
                          ),
                    suffixIconConstraints: const BoxConstraints(
                      minWidth: 26,
                      maxHeight: 28,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: .circular(5),
                      borderSide: BorderSide(color: palette.border),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: .circular(5),
                      borderSide: BorderSide(color: palette.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: .circular(5),
                      borderSide: BorderSide(color: palette.accent, width: 1.2),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        BlenderIconButton(
          buttonKey: const ValueKey('settings-close-button'),
          onPressed: onClose,
          icon: Icons.close,
          iconSize: 16,
          iconColor: palette.muted,
          variant: .ghost,
          palette: palette,
          tooltip: 'Close (Esc)',
        ),
      ],
    ),
  );
}

final class _ResetConfirmBanner extends StatelessWidget {
  final FtermOverlayPalette palette;
  final VoidCallback onCancel;
  final VoidCallback onConfirm;

  const _ResetConfirmBanner({
    required this.palette,
    required this.onCancel,
    required this.onConfirm,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('settings-reset-confirm-banner'),
    padding: const .symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.14),
      border: Border(
        bottom: BorderSide(color: palette.danger.withValues(alpha: 0.5)),
      ),
    ),
    child: Wrap(
      alignment: .spaceBetween,
      crossAxisAlignment: .center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: .min,
          children: [
            Icon(Icons.warning_amber_rounded, size: 16, color: palette.danger),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Reset all settings to factory defaults? '
                '(Relay credentials and automation settings are preserved.)',
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 4,
          runSpacing: 4,
          crossAxisAlignment: .center,
          children: [
            BlenderButton(
              buttonKey: const ValueKey('settings-reset-cancel'),
              label: 'Cancel',
              variant: .ghost,
              palette: palette,
              onPressed: onCancel,
            ),
            BlenderButton(
              buttonKey: const ValueKey('settings-reset-confirm'),
              label: 'Reset All',
              variant: .danger,
              palette: palette,
              onPressed: onConfirm,
            ),
          ],
        ),
      ],
    ),
  );
}

final class _UnsavedConnectionsBanner extends StatelessWidget {
  final FtermOverlayPalette palette;
  final bool saving;
  final VoidCallback onCancel;
  final VoidCallback onDiscard;
  final VoidCallback onSave;

  const _UnsavedConnectionsBanner({
    required this.palette,
    required this.saving,
    required this.onCancel,
    required this.onDiscard,
    required this.onSave,
  });

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('connections-unsaved-dialog'),
    padding: const .symmetric(horizontal: 14, vertical: 8),
    decoration: BoxDecoration(
      color: palette.warning.withValues(alpha: 0.14),
      border: Border(
        bottom: BorderSide(color: palette.warning.withValues(alpha: 0.55)),
      ),
    ),
    child: Wrap(
      alignment: .spaceBetween,
      crossAxisAlignment: .center,
      spacing: 8,
      runSpacing: 6,
      children: [
        Row(
          mainAxisSize: .min,
          children: [
            Icon(Icons.warning_amber_rounded, size: 16, color: palette.warning),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'You have unsaved relay connection changes. '
                'Would you like to save them before leaving?',
                style: TextStyle(color: palette.foreground, fontSize: 11.5),
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: .center,
          children: [
            BlenderButton(
              buttonKey: const ValueKey('connections-unsaved-cancel'),
              label: 'Keep Editing',
              variant: .ghost,
              palette: palette,
              onPressed: saving ? null : onCancel,
            ),
            BlenderButton(
              buttonKey: const ValueKey('connections-unsaved-discard'),
              label: 'Discard',
              variant: .danger,
              palette: palette,
              onPressed: saving ? null : onDiscard,
            ),
            BlenderButton(
              buttonKey: const ValueKey('connections-unsaved-save'),
              label: saving ? 'Saving...' : 'Save & Continue',
              variant: .primary,
              palette: palette,
              onPressed: saving ? null : onSave,
            ),
          ],
        ),
      ],
    ),
  );
}

final class _SettingsFooterBar extends StatelessWidget {
  final FtermWorkspaceController workspace;
  final FtermOverlayPalette palette;
  final String? statusFeedback;
  final bool hasUnsavedConnections;
  final VoidCallback onOpenAbout;
  final VoidCallback onDone;

  const _SettingsFooterBar({
    required this.workspace,
    required this.palette,
    required this.statusFeedback,
    required this.hasUnsavedConnections,
    required this.onOpenAbout,
    required this.onDone,
  });

  @override
  Widget build(BuildContext context) {
    final effectiveFeedback = statusFeedback ?? workspace.folderStatusNotice;
    final isError =
        statusFeedback == null &&
        workspace.folderStatusNotice != null &&
        workspace.folderStatusNoticeIsError;
    final feedbackColor = isError
        ? palette.danger
        : effectiveFeedback != null
        ? palette.accent
        : hasUnsavedConnections
        ? palette.warning
        : palette.muted;
    final feedbackMessage =
        effectiveFeedback ??
        (hasUnsavedConnections
            ? 'Unsaved connection changes'
            : 'Changes save automatically');
    final feedbackText = Text(
      feedbackMessage,
      key: const ValueKey('settings-status-feedback'),
      overflow: .ellipsis,
      maxLines: 1,
      style: TextStyle(color: feedbackColor, fontSize: 10.5),
    );
    return Padding(
      padding: const .symmetric(horizontal: 14, vertical: 8),
      child: Wrap(
        alignment: .spaceBetween,
        crossAxisAlignment: .center,
        spacing: 8,
        runSpacing: 6,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: effectiveFeedback != null
                ? Tooltip(message: effectiveFeedback, child: feedbackText)
                : feedbackText,
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            crossAxisAlignment: .center,
            children: [
              BlenderButton(
                buttonKey: const ValueKey('settings-open-about'),
                onPressed: onOpenAbout,
                icon: Icons.info_outline,
                label: 'About',
                palette: palette,
              ),
              BlenderButton(
                buttonKey: const ValueKey('settings-done'),
                onPressed: onDone,
                label: 'Done',
                variant: .primary,
                palette: palette,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
