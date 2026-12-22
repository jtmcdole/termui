import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../launch_config.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../../workspace/relay_connection_manager.dart';
import '../fterm_overlays.dart';
import 'connection_editor_sections.dart';
import 'connection_emoji_catalog.dart';
import 'connection_emoji_picker_panel.dart';
import 'connection_form_controller.dart';
import 'connection_list_widgets.dart';
import 'connection_web_origin_view.dart';
import 'fterm_connections_draft_controller.dart';
import 'settings_primitives.dart';

export 'fterm_connections_draft_controller.dart';

/// Settings section managing simultaneous desktop relay connection profiles
/// (master-detail layout) or the single-origin Web relay connection.
final class FtermConnectionsSettingsTab extends StatefulWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Panel and search filter passed by `FtermSettingsOverlay`.
  final SettingsPanelFilter filter;

  /// Native file picker for custom TLS CA certificate bundles.
  final TlsCaFilePicker onPickTlsCaFile;

  /// Optional callback navigating directly to [FtermSettingsSection.connections]
  /// when tapped from a Settings search result card.
  final ValueChanged<FtermSettingsSection>? onSelectSection;

  /// Optional controller exposing unsaved-change state and save/discard hooks
  /// to the enclosing `FtermSettingsOverlay`.
  final FtermConnectionsDraftController? draftController;

  /// Optional navigation guard invoked before switching connections or
  /// starting a new draft while unsaved changes exist.
  final void Function(VoidCallback action)? onGuardAction;

  /// Optional platform override for platform-specific shortcut hints in tests.
  final TargetPlatform? platformOverride;

  /// Creates the `Settings -> Connections` tab.
  const FtermConnectionsSettingsTab({
    super.key,
    required this.workspace,
    required this.palette,
    required this.filter,
    required this.onPickTlsCaFile,
    this.onSelectSection,
    this.draftController,
    this.onGuardAction,
    this.platformOverride,
  });

  @override
  State<FtermConnectionsSettingsTab> createState() =>
      _FtermConnectionsSettingsTabState();
}

final class _FtermConnectionsSettingsTabState
    extends State<FtermConnectionsSettingsTab> {
  final ConnectionFormFields _form = ConnectionFormFields();

  RelayConnectionId? _selectedId;
  bool _isAddingNew = false;
  String? _probedGcloudPath;
  String? _validationError;
  bool _busy = false;
  bool _pickingCa = false;
  bool _emojiPickerOpen = false;
  bool _formInitialized = false;
  bool _suppressDraftNotifications = false;
  ConnectionFormSnapshot? _baseline;

  bool get _isFiltering =>
      widget.filter.onlyPanelId != null || widget.filter.visibleItemIds != null;

  @override
  void initState() {
    super.initState();
    if (!_isFiltering) _ensureFormInitialized();
    widget.workspace.chromeNotifier.addListener(_onWorkspaceChanged);
  }

  void _ensureFormInitialized() {
    if (_formInitialized) return;
    _formInitialized = true;
    if (widget.workspace.isDesktopHost) {
      _probedGcloudPath = widget.workspace.probeGcloudExecutable();
    }
    _syncSelectionFromWorkspace(forceLoad: true);
    _form.addInputListener(_onDraftInputChanged);
    _attachDraftController(widget.draftController);
  }

  @override
  void didUpdateWidget(FtermConnectionsSettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isFiltering && !_formInitialized) {
      _ensureFormInitialized();
    } else if (_formInitialized &&
        !identical(oldWidget.draftController, widget.draftController)) {
      oldWidget.draftController?.detach();
      _attachDraftController(widget.draftController);
    }
    if (!identical(oldWidget.workspace, widget.workspace)) {
      oldWidget.workspace.chromeNotifier.removeListener(_onWorkspaceChanged);
      widget.workspace.chromeNotifier.addListener(_onWorkspaceChanged);
      if (_formInitialized) {
        _syncSelectionFromWorkspace(forceLoad: true, deferNotify: true);
      }
    }
  }

  @override
  void dispose() {
    if (_formInitialized) {
      widget.draftController?.detach();
      _form.removeInputListener(_onDraftInputChanged);
    }
    widget.workspace.chromeNotifier.removeListener(_onWorkspaceChanged);
    _form.dispose();
    super.dispose();
  }

  void _attachDraftController(FtermConnectionsDraftController? controller) {
    controller?.attach(
      hasUnsavedChanges: _hasUnsavedChanges,
      saveDraft: _saveCurrentDraft,
      discardDraft: _discardCurrentDraft,
    );
  }

  void _onDraftInputChanged() {
    if (_suppressDraftNotifications) return;
    widget.draftController?.notifyDirtyChanged();
  }

  void _withoutDraftNotifications(VoidCallback action) {
    _suppressDraftNotifications = true;
    try {
      action();
    } finally {
      _suppressDraftNotifications = false;
    }
  }

  void _recordBaseline({bool deferNotify = false}) {
    _baseline = _form.captureSnapshot();
    widget.draftController?.notifyDirtyChanged(defer: deferNotify);
  }

  bool _hasUnsavedChanges() {
    if (_isFiltering) return false;
    final baseline = _baseline;
    if (baseline == null) return false;
    if (!widget.workspace.isDesktopHost) {
      return _form.url.text != baseline.url ||
          _form.clientToken.text != baseline.clientToken;
    }
    if (!_isAddingNew && _selectedId == null) return false;
    return _form.captureSnapshot() != baseline;
  }

  Future<bool> _saveCurrentDraft() async {
    if (!widget.workspace.isDesktopHost) return _connectWebOrigin();
    if (!_isAddingNew && _selectedId == null) return true;
    return _saveDesktopProfile(connectNow: false);
  }

  void _discardCurrentDraft() {
    if (!mounted) return;
    setState(() {
      _isAddingNew = false;
      _emojiPickerOpen = false;
      _validationError = null;
      _syncSelectionFromWorkspace(forceLoad: true);
    });
  }

  void _guardAndRun(VoidCallback action) {
    final guard = widget.onGuardAction;
    if (guard != null && _hasUnsavedChanges()) {
      guard(action);
      return;
    }
    action();
  }

  void _onWorkspaceChanged() {
    if (!mounted) return;
    if (_formInitialized) _syncSelectionFromWorkspace(forceLoad: false);
    setState(() {});
  }

  void _syncSelectionFromWorkspace({
    required bool forceLoad,
    bool deferNotify = false,
  }) {
    final manager = widget.workspace.relayManager;
    final connections = manager.connections;
    if (!widget.workspace.isDesktopHost) {
      if (forceLoad) {
        _withoutDraftNotifications(
          () => _form.loadWeb(
            connections.isNotEmpty ? connections.first : null,
            widget.workspace.launchConfig,
          ),
        );
        _validationError = null;
        _recordBaseline(deferNotify: deferNotify);
      }
      return;
    }
    if (_isAddingNew) return;
    if (_selectedId != null && manager.connectionById(_selectedId!) != null) {
      if (forceLoad) {
        _loadProfileIntoEditors(
          manager.connectionById(_selectedId!)!,
          deferNotify: deferNotify,
        );
      }
      return;
    }
    if (connections.isNotEmpty) {
      _selectedId = connections.first.id;
      _loadProfileIntoEditors(connections.first, deferNotify: deferNotify);
    } else {
      _clearEditorsToEmpty(deferNotify: deferNotify);
    }
  }

  void _clearEditorsToEmpty({bool deferNotify = false}) {
    _selectedId = null;
    _withoutDraftNotifications(_form.clearAll);
    _emojiPickerOpen = false;
    _validationError = null;
    _recordBaseline(deferNotify: deferNotify);
  }

  void _loadProfileIntoEditors(
    RelayConnectionSnapshot snapshot, {
    bool deferNotify = false,
  }) {
    _withoutDraftNotifications(
      () => _form.loadProfile(
        snapshot.profile,
        isDefaultShare:
            widget.workspace.relayManager.defaultShareConnectionId ==
            snapshot.id,
      ),
    );
    _emojiPickerOpen = false;
    _validationError = null;
    _recordBaseline(deferNotify: deferNotify);
  }

  void _beginAddConnection() {
    setState(() {
      _isAddingNew = true;
      _selectedId = null;
      _withoutDraftNotifications(_form.resetForNew);
      _emojiPickerOpen = false;
      _validationError = null;
      _recordBaseline();
    });
  }

  void _selectConnection(RelayConnectionSnapshot snapshot) {
    if (!_isAddingNew && _selectedId == snapshot.id) return;
    _guardAndRun(() {
      if (!mounted) return;
      setState(() {
        _isAddingNew = false;
        _selectedId = snapshot.id;
        _loadProfileIntoEditors(snapshot);
      });
    });
  }

  RelayConnectionProfile _buildDraft(RelayConnectionId id) =>
      _form.buildDraftProfile(
        id: id,
        preservedGcloudEnvironment: _selectedId == null
            ? const <String, String>{}
            : widget.workspace.relayManager
                      .connectionById(_selectedId!)
                      ?.profile
                      .iap
                      .gcloudEnvironment ??
                  const <String, String>{},
      );

  Future<bool> _saveDesktopProfile({required bool connectNow}) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _validationError = null;
    });
    try {
      if (_isAddingNew || _selectedId == null) {
        await _createNewDesktopProfile(connectNow: connectNow);
      } else {
        await _updateExistingDesktopProfile(
          _selectedId!,
          connectNow: connectNow,
        );
      }
      return true;
    } on FormatException catch (error) {
      if (mounted) setState(() => _validationError = error.message);
      return false;
    } on Object catch (error) {
      if (mounted) setState(() => _validationError = '$error');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _createNewDesktopProfile({required bool connectNow}) async {
    final ws = widget.workspace;
    final draft = _buildDraft(const RelayConnectionId(''));
    final createdId = await ws.addConnectionProfile(
      draft,
      setDefaultShare: _form.defaultShare && draft.isShareCapable,
      connectNow: connectNow,
    );
    if (!mounted) return;
    final created = ws.relayManager.connectionById(createdId);
    setState(() {
      _isAddingNew = false;
      _selectedId = createdId;
      if (created != null) _loadProfileIntoEditors(created);
    });
  }

  Future<void> _updateExistingDesktopProfile(
    RelayConnectionId id, {
    required bool connectNow,
  }) async {
    final ws = widget.workspace;
    final draft = _buildDraft(id);
    final effect = await ws.saveConnectionProfile(
      draft,
      setDefaultShare: _form.defaultShare && draft.isShareCapable,
      reconnect: connectNow,
    );
    if (mounted) {
      final updated = ws.relayManager.connectionById(id);
      if (updated != null) setState(() => _loadProfileIntoEditors(updated));
    }
    if (!connectNow || ws.isDisposed) return;
    if (effect == .saved && draft.iap.keyFilePath.trim().isEmpty) {
      await ws.connectConnection(id);
    }
  }

  Future<bool> _connectWebOrigin() async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _validationError = null;
    });
    try {
      final uri = CastLaunchConfig.parseRelayUri(_form.url.text.trim());
      final profile = RelayConnectionProfile(
        id: RelayConnectionManager.webPrimaryConnectionId,
        name: '',
        serverUrl: '$uri',
        clientToken: _form.clientToken.text.trim(),
        autoConnect: true,
      ).normalized();
      final ws = widget.workspace;
      final existing = ws.relayManager.connectionById(
        RelayConnectionManager.webPrimaryConnectionId,
      );
      if (existing != null) {
        final effect = await ws.saveConnectionProfile(profile, reconnect: true);
        if (!ws.isDisposed && effect == .saved) {
          await ws.connectConnection(profile.id);
        }
      } else {
        await ws.addConnectionProfile(profile, connectNow: true);
      }
      if (mounted) _recordBaseline();
      return true;
    } on FormatException catch (error) {
      if (mounted) setState(() => _validationError = error.message);
      return false;
    } on Object catch (error) {
      if (mounted) setState(() => _validationError = '$error');
      return false;
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickTlsCaFile() async {
    if (_pickingCa || _busy) return;
    setState(() {
      _pickingCa = true;
      _validationError = null;
    });
    try {
      final picked = await widget.onPickTlsCaFile(
        initialDirectory: ConnectionFormFields.initialTlsCaPickerDirectory(
          _form.tlsCa.text,
        ),
      );
      if (mounted && picked != null && picked.trim().isNotEmpty) {
        _form.tlsCa.text = picked.trim();
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _validationError = 'Failed to select CA file: $error');
      }
    } finally {
      if (mounted) setState(() => _pickingCa = false);
    }
  }

  Future<void> _runAction(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _validationError = null;
    });
    try {
      await action();
    } on Object catch (error) {
      if (mounted) setState(() => _validationError = '$error');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _toggleConnection(RelayConnectionSnapshot conn) {
    unawaited(
      _runAction(
        () => conn.connectionState == .unconnected
            ? widget.workspace.connectConnection(conn.id)
            : widget.workspace.disconnectConnection(conn.id),
      ),
    );
  }

  void _toggleSelectedConnection(RelayConnectionSnapshot? selected) {
    if (selected != null) _toggleConnection(selected);
  }

  void _promoteConnection(RelayConnectionSnapshot? selected) {
    if (selected == null) return;
    unawaited(
      _runAction(
        () => widget.workspace.promoteRuntimeConnectionToSaved(selected.id),
      ),
    );
  }

  void _deleteConnection(RelayConnectionSnapshot? selected) {
    if (selected == null) return;
    unawaited(
      _runAction(() async {
        await widget.workspace.deleteConnectionProfile(selected.id);
        if (!mounted) return;
        setState(() {
          _selectedId = null;
          _syncSelectionFromWorkspace(forceLoad: true);
        });
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isFiltering) return _buildSearchSummaryCard();
    if (!widget.workspace.isDesktopHost) return _buildWebSingleOriginView();
    return _buildDesktopMasterDetail();
  }

  Widget _buildSearchSummaryCard() {
    final p = widget.palette;
    final count = widget.workspace.relayManager.connections.length;
    return BlenderSettingsPanel(
      id: 'connections-relays',
      title: 'Relay Connections',
      categoryBreadcrumb: widget.filter.categoryBreadcrumb,
      expanded: true,
      palette: p,
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: .spaceBetween,
        crossAxisAlignment: .center,
        children: [
          Text(
            count == 0
                ? 'Manage saved relay connections, TLS CA certificates, '
                      'Cloud Run IAP, and default share targets.'
                : '$count configured relay connection(s). Open Connections '
                      'to add, edit, or toggle relays.',
            style: TextStyle(color: p.muted, fontSize: 11.5),
          ),
          BlenderButton(
            buttonKey: const ValueKey('settings-connections-open-section'),
            label: 'Open Connections',
            icon: Icons.cloud_outlined,
            variant: .primary,
            palette: p,
            onPressed: widget.onSelectSection == null
                ? null
                : () => widget.onSelectSection!(.connections),
          ),
        ],
      ),
    );
  }

  Widget _buildWebSingleOriginView() {
    final manager = widget.workspace.relayManager;
    final current = manager.connections.isNotEmpty
        ? manager.connections.first
        : null;
    return ConnectionWebOriginView(
      current: current,
      statusError:
          _validationError ??
          current?.authErrorMessage ??
          current?.lastConnectError,
      urlController: _form.url,
      clientTokenController: _form.clientToken,
      busy: _busy,
      palette: widget.palette,
      onConnect: _connectWebOrigin,
      onDisconnect: () {
        if (current != null) {
          unawaited(
            _runAction(() => widget.workspace.disconnectConnection(current.id)),
          );
        }
      },
    );
  }

  Widget _buildDesktopMasterDetail() {
    final p = widget.palette;
    final manager = widget.workspace.relayManager;
    final connections = manager.connections;
    final selected = _isAddingNew || _selectedId == null
        ? null
        : manager.connectionById(_selectedId!);
    return LayoutBuilder(
      key: const ValueKey('connections-desktop-master-detail'),
      builder: (_, constraints) {
        final emptyDetail = ConnectionEmptyDetailState(
          palette: p,
          busy: _busy,
          onAddConnection: _beginAddConnection,
        );
        final detail = selected == null && !_isAddingNew
            ? emptyDetail
            : SingleChildScrollView(
                key: const ValueKey('connections-detail-scroll'),
                child: _buildDetailContent(selected),
              );
        final rail = ConnectionListRail(
          connections: connections,
          selected: selected,
          isAddingNew: _isAddingNew,
          canDisconnectAll:
              manager.hasActiveConnections ||
              widget.workspace.hasActiveLocalShares,
          busy: _busy,
          palette: p,
          onSelect: _selectConnection,
          onToggleConnect: _toggleConnection,
          onAddConnection: () => _guardAndRun(_beginAddConnection),
          onDisconnectAll: () =>
              unawaited(_runAction(widget.workspace.disconnectAllRelays)),
        );
        if (constraints.maxHeight < 240) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: [
                CompactConnectionList(
                  connections: connections,
                  selected: selected,
                  isAddingNew: _isAddingNew,
                  busy: _busy,
                  palette: p,
                  onSelect: _selectConnection,
                  onToggleConnect: _toggleConnection,
                  onAddConnection: () => _guardAndRun(_beginAddConnection),
                ),
                Divider(height: 12, thickness: 1, color: p.border),
                selected == null && !_isAddingNew
                    ? emptyDetail
                    : _buildDetailContent(selected),
              ],
            ),
          );
        }
        if (constraints.maxWidth < 460) {
          return Column(
            crossAxisAlignment: .stretch,
            children: [
              SizedBox(height: 120, child: rail),
              Divider(height: 10, thickness: 1, color: p.border),
              Expanded(child: detail),
            ],
          );
        }
        return Row(
          crossAxisAlignment: .stretch,
          children: [
            SizedBox(width: 210, child: rail),
            VerticalDivider(width: 16, thickness: 1, color: p.border),
            Expanded(child: detail),
          ],
        );
      },
    );
  }

  Widget _buildDetailContent(RelayConnectionSnapshot? selected) {
    final p = widget.palette;
    final errorBanner =
        _validationError ??
        selected?.authErrorMessage ??
        selected?.lastConnectError ??
        widget.workspace.statusBanner;
    final isShareCapable = _form.previewShareCapable;
    return SettingsSpacedColumn(
      spacing: 10,
      children: [
        ConnectionDetailHeader(
          selected: selected,
          isAddingNew: _isAddingNew,
          busy: _busy,
          palette: p,
          onPromoteToSaved: () => _promoteConnection(selected),
          onToggleConnect: () => _toggleSelectedConnection(selected),
          onDelete: () => _deleteConnection(selected),
        ),
        if (errorBanner != null)
          ConnectionErrorBanner(message: errorBanner, palette: p),
        _buildNameAndEmojiRow(p),
        if (_emojiPickerOpen) _buildEmojiPickerPanel(p),
        ConnectionLabeledField(
          fieldKey: const ValueKey('connections-url-field'),
          label: 'Relay Server URL',
          controller: _form.url,
          palette: p,
          enabled: !_busy,
          hint: 'wss://relay.example.com/v1/client',
          onChanged: (_) => setState(() {}),
        ),
        ConnectionLabeledField(
          fieldKey: const ValueKey('connections-client-token-field'),
          label: 'Viewer Token',
          controller: _form.clientToken,
          palette: p,
          enabled: !_busy,
          obscureText: true,
        ),
        ConnectionLabeledField(
          fieldKey: const ValueKey('connections-caster-token-field'),
          label: 'Caster Token (optional, for sharing local panes)',
          controller: _form.casterToken,
          palette: p,
          enabled: !_busy,
          obscureText: true,
          onChanged: (_) => setState(() {}),
        ),
        ConnectionTlsCaRow(
          controller: _form.tlsCa,
          palette: p,
          busy: _busy,
          pickingCa: _pickingCa,
          onBrowse: _pickTlsCaFile,
        ),
        ConnectionIapSection(
          mode: _form.iapMode,
          palette: p,
          busy: _busy,
          probedGcloudPath: _probedGcloudPath,
          serviceAccountController: _form.iapServiceAccount,
          gcloudPathController: _form.gcloudPath,
          gcloudEnvController: _form.gcloudEnv,
          keyFileController: _form.iapKeyFile,
          onModeChanged: (mode) {
            setState(() {
              _form.iapMode = mode;
              _validationError = null;
            });
            _onDraftInputChanged();
          },
          onGcloudPathChanged: () => setState(() {}),
        ),
        BlenderCheckbox(
          key: const ValueKey('connections-auto-connect-checkbox'),
          value: _form.autoConnect,
          palette: p,
          expandLabel: true,
          label: Text(
            'Auto-connect on launch',
            style: TextStyle(color: p.foreground, fontSize: 11.5),
          ),
          onChanged: _busy
              ? null
              : (value) {
                  setState(() => _form.autoConnect = value);
                  _onDraftInputChanged();
                },
        ),
        BlenderCheckbox(
          key: const ValueKey('connections-default-share-checkbox'),
          value: _form.defaultShare && isShareCapable,
          palette: p,
          expandLabel: true,
          label: Text(
            isShareCapable ? 'Default share relay for Ctrl+\\ b' : 'Default share relay (requires caster token or loopback host)',
            style: TextStyle(
              color: isShareCapable ? p.foreground : p.muted,
              fontSize: 11.5,
            ),
          ),
          onChanged: !_busy && isShareCapable
              ? (value) {
                  setState(() => _form.defaultShare = value);
                  _onDraftInputChanged();
                }
              : null,
        ),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          children: [
            BlenderButton(
              buttonKey: const ValueKey('connections-save-button'),
              label: 'Save',
              palette: p,
              onPressed: _busy
                  ? null
                  : () => _saveDesktopProfile(connectNow: false),
            ),
            BlenderButton(
              buttonKey: const ValueKey('connections-save-connect-button'),
              label:
                  selected == null || selected.connectionState == .unconnected
                  ? 'Save & Connect'
                  : 'Save & Reconnect',
              variant: .primary,
              palette: p,
              onPressed: _busy
                  ? null
                  : () => _saveDesktopProfile(connectNow: true),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildNameAndEmojiRow(FtermOverlayPalette p) => Row(
    crossAxisAlignment: .end,
    children: [
      Expanded(
        child: ConnectionLabeledField(
          fieldKey: const ValueKey('connections-name-field'),
          label: 'Connection Name',
          controller: _form.name,
          palette: p,
          enabled: !_busy,
          hint: 'Prod GCP',
        ),
      ),
      const SizedBox(width: 8),
      SizedBox(
        width: 84,
        child: ConnectionLabeledField(
          fieldKey: const ValueKey('connections-emoji-field'),
          label: 'Tab Emoji',
          controller: _form.emoji,
          palette: p,
          enabled: !_busy,
          hint: '☁️',
          onTap: () {
            if (!_emojiPickerOpen) setState(() => _emojiPickerOpen = true);
          },
        ),
      ),
      const SizedBox(width: 4),
      BlenderIconButton(
        buttonKey: const ValueKey('connections-emoji-picker-button'),
        icon: Icons.emoji_emotions_outlined,
        tooltip: _emojiPickerOpen ? 'Hide emoji picker' : 'Choose tab emoji',
        variant: _emojiPickerOpen ? .primary : .ghost,
        palette: p,
        onPressed: _busy
            ? null
            : () => setState(() => _emojiPickerOpen = !_emojiPickerOpen),
      ),
    ],
  );

  Widget _buildEmojiPickerPanel(FtermOverlayPalette p) {
    final platform = widget.platformOverride ?? Theme.of(context).platform;
    return ConnectionEmojiPickerPanel(
      palette: p,
      activeEmoji: _form.emoji.text.normalizedRelayEmoji(),
      busy: _busy,
      osShortcutHint: ConnectionEmojiCatalog.osEmojiShortcutHint(
        isMacOs: platform == .macOS,
        isWindows: platform == .windows,
      ),
      onSelect: (emoji) {
        _form.emoji.text = emoji;
        setState(() => _emojiPickerOpen = false);
      },
      onClear: () {
        _form.emoji.clear();
        setState(() => _emojiPickerOpen = false);
      },
      onClose: () => setState(() => _emojiPickerOpen = false),
    );
  }
}
