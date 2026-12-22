import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart';

import '../../launch_config.dart';
import '../../workspace/fterm_workspace_controller.dart';
import '../../workspace/relay_connection_manager.dart';
import '../fterm_overlays.dart';
import 'connection_emoji_catalog.dart';
import 'settings_primitives.dart';

enum _IapEditorMode { none, serviceAccount, keyFile }

/// Coordinates unsaved-change detection and save/discard actions between
/// `FtermSettingsOverlay` and [FtermConnectionsSettingsTab].
final class FtermConnectionsDraftController extends ChangeNotifier {
  bool Function()? _hasUnsavedChanges;
  Future<bool> Function()? _saveDraft;
  void Function()? _discardDraft;
  bool _lastDirty = false;
  bool _disposed = false;

  /// Whether the active Connections draft contains unsaved edits.
  bool get hasUnsavedChanges => _hasUnsavedChanges?.call() ?? false;

  /// Validates and saves the active draft without reconnecting, returning
  /// `true` on success or `false` if validation failed.
  Future<bool> saveDraft() async => (await _saveDraft?.call()) ?? true;

  /// Discards unsaved draft edits and restores the last persisted baseline.
  void discardDraft() => _discardDraft?.call();

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _attach({
    required bool Function() hasUnsavedChanges,
    required Future<bool> Function() saveDraft,
    required void Function() discardDraft,
  }) {
    _hasUnsavedChanges = hasUnsavedChanges;
    _saveDraft = saveDraft;
    _discardDraft = discardDraft;
    _notifyIfDirtyChanged(defer: true);
  }

  void _detach() {
    _hasUnsavedChanges = null;
    _saveDraft = null;
    _discardDraft = null;
    if (_lastDirty) {
      _lastDirty = false;
      scheduleMicrotask(() {
        if (!_disposed && !_lastDirty) {
          notifyListeners();
        }
      });
    }
  }

  void _notifyIfDirtyChanged({bool defer = false}) {
    final dirty = hasUnsavedChanges;
    if (dirty != _lastDirty) {
      _lastDirty = dirty;
      if (defer) {
        scheduleMicrotask(() {
          if (!_disposed) {
            notifyListeners();
          }
        });
      } else {
        notifyListeners();
      }
    }
  }
}

typedef _DraftBaseline = ({
  String name,
  String emoji,
  String url,
  String clientToken,
  String casterToken,
  String tlsCa,
  String iapSa,
  String iapKey,
  String gcloudPath,
  String gcloudEnv,
  bool autoConnect,
  bool defaultShare,
  _IapEditorMode iapMode,
});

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
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _emojiCtrl = TextEditingController();
  final TextEditingController _urlCtrl = TextEditingController();
  final TextEditingController _clientTokenCtrl = TextEditingController();
  final TextEditingController _casterTokenCtrl = TextEditingController();
  final TextEditingController _tlsCaCtrl = TextEditingController();
  final TextEditingController _iapSaCtrl = TextEditingController();
  final TextEditingController _iapKeyCtrl = TextEditingController();
  final TextEditingController _gcloudPathCtrl = TextEditingController();
  final TextEditingController _gcloudEnvCtrl = TextEditingController();

  RelayConnectionId? _selectedId;
  bool _isAddingNew = false;
  bool _autoConnect = true;
  bool _defaultShare = false;
  _IapEditorMode _iapMode = .none;
  String? _probedGcloudPath;
  String? _validationError;
  bool _busy = false;
  bool _pickingCa = false;
  bool _emojiPickerOpen = false;
  bool _formInitialized = false;
  bool _suppressDraftNotifications = false;
  _DraftBaseline? _baseline;

  bool get _isFiltering =>
      widget.filter.onlyPanelId != null || widget.filter.visibleItemIds != null;

  List<TextEditingController> get _allControllers => <TextEditingController>[
    _nameCtrl,
    _emojiCtrl,
    _urlCtrl,
    _clientTokenCtrl,
    _casterTokenCtrl,
    _tlsCaCtrl,
    _iapSaCtrl,
    _iapKeyCtrl,
    _gcloudPathCtrl,
    _gcloudEnvCtrl,
  ];

  @override
  void initState() {
    super.initState();
    if (!_isFiltering) {
      _ensureFormInitialized();
    }
    widget.workspace.chromeNotifier.addListener(_onWorkspaceChanged);
  }

  void _ensureFormInitialized() {
    if (_formInitialized) return;
    _formInitialized = true;
    if (widget.workspace.isDesktopHost) {
      _probedGcloudPath = widget.workspace.probeGcloudExecutable();
    }
    _syncSelectionFromWorkspace(forceLoad: true);
    for (final ctrl in _allControllers) {
      ctrl.addListener(_onDraftInputChanged);
    }
    _attachDraftController(widget.draftController);
  }

  @override
  void didUpdateWidget(FtermConnectionsSettingsTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isFiltering && !_formInitialized) {
      _ensureFormInitialized();
    } else if (_formInitialized &&
        !identical(oldWidget.draftController, widget.draftController)) {
      oldWidget.draftController?._detach();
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
      widget.draftController?._detach();
    }
    widget.workspace.chromeNotifier.removeListener(_onWorkspaceChanged);
    for (final ctrl in _allControllers) {
      if (_formInitialized) {
        ctrl.removeListener(_onDraftInputChanged);
      }
      ctrl.dispose();
    }
    super.dispose();
  }

  void _attachDraftController(FtermConnectionsDraftController? controller) {
    controller?._attach(
      hasUnsavedChanges: _hasUnsavedChanges,
      saveDraft: _saveCurrentDraft,
      discardDraft: _discardCurrentDraft,
    );
  }

  void _onDraftInputChanged() {
    if (_suppressDraftNotifications) return;
    widget.draftController?._notifyIfDirtyChanged();
  }

  void _withoutDraftNotifications(VoidCallback action) {
    _suppressDraftNotifications = true;
    try {
      action();
    } finally {
      _suppressDraftNotifications = false;
    }
  }

  _DraftBaseline _captureCurrentDraft() => (
    name: _nameCtrl.text,
    emoji: _emojiCtrl.text,
    url: _urlCtrl.text,
    clientToken: _clientTokenCtrl.text,
    casterToken: _casterTokenCtrl.text,
    tlsCa: _tlsCaCtrl.text,
    iapSa: _iapSaCtrl.text,
    iapKey: _iapKeyCtrl.text,
    gcloudPath: _gcloudPathCtrl.text,
    gcloudEnv: _gcloudEnvCtrl.text,
    autoConnect: _autoConnect,
    defaultShare: _defaultShare,
    iapMode: _iapMode,
  );

  void _recordBaseline({bool deferNotify = false}) {
    _baseline = _captureCurrentDraft();
    widget.draftController?._notifyIfDirtyChanged(defer: deferNotify);
  }

  bool _hasUnsavedChanges() {
    if (_isFiltering) return false;
    final baseline = _baseline;
    if (baseline == null) return false;
    if (!widget.workspace.isDesktopHost) {
      return _urlCtrl.text != baseline.url ||
          _clientTokenCtrl.text != baseline.clientToken;
    }
    if (!_isAddingNew && _selectedId == null) return false;
    return _captureCurrentDraft() != baseline;
  }

  Future<bool> _saveCurrentDraft() async {
    if (!widget.workspace.isDesktopHost) {
      return _connectWebOrigin();
    }
    if (!_isAddingNew && _selectedId == null) {
      return true;
    }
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
    if (_formInitialized) {
      _syncSelectionFromWorkspace(forceLoad: false);
    }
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
        final webConn = connections.isNotEmpty ? connections.first : null;
        _loadWebControllers(webConn, deferNotify: deferNotify);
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
    _withoutDraftNotifications(() {
      for (final ctrl in _allControllers) {
        ctrl.clear();
      }
    });
    _autoConnect = true;
    _defaultShare = false;
    _iapMode = .none;
    _emojiPickerOpen = false;
    _validationError = null;
    _recordBaseline(deferNotify: deferNotify);
  }

  void _loadWebControllers(
    RelayConnectionSnapshot? conn, {
    bool deferNotify = false,
  }) {
    _withoutDraftNotifications(() {
      _urlCtrl.text =
          conn?.profile.serverUrl ??
          '${widget.workspace.launchConfig.serverUri}';
      _clientTokenCtrl.text =
          conn?.profile.clientToken ?? widget.workspace.launchConfig.token;
    });
    _validationError = null;
    _recordBaseline(deferNotify: deferNotify);
  }

  void _loadProfileIntoEditors(
    RelayConnectionSnapshot snapshot, {
    bool deferNotify = false,
  }) {
    final p = snapshot.profile;
    _withoutDraftNotifications(() {
      _nameCtrl.text = p.name;
      _emojiCtrl.text = p.emoji ?? '';
      _urlCtrl.text = p.serverUrl;
      _clientTokenCtrl.text = p.clientToken;
      _casterTokenCtrl.text = p.casterToken;
      _tlsCaCtrl.text = p.tlsCaPath;
      _iapSaCtrl.text = p.iapServiceAccount;
      _iapKeyCtrl.text = p.iapKeyFilePath;
      _gcloudPathCtrl.text = p.gcloudPath;
      _gcloudEnvCtrl.text = EnvironmentOverrides.formatText(
        p.gcloudEnvironment,
      );
    });
    _autoConnect = p.autoConnect;
    _defaultShare =
        widget.workspace.relayManager.defaultShareConnectionId == snapshot.id;
    _iapMode = _resolveIapMode(p);
    _emojiPickerOpen = false;
    _validationError = null;
    _recordBaseline(deferNotify: deferNotify);
  }

  static _IapEditorMode _resolveIapMode(RelayConnectionProfile profile) {
    if (profile.iapKeyFilePath.isNotEmpty) return .keyFile;
    if (profile.iapServiceAccount.isNotEmpty) return .serviceAccount;
    return .none;
  }

  void _beginAddConnection() {
    setState(() {
      _isAddingNew = true;
      _selectedId = null;
      _withoutDraftNotifications(() {
        _nameCtrl.clear();
        _emojiCtrl.clear();
        _urlCtrl.text = defaultClientServerUrl;
        _clientTokenCtrl.clear();
        _casterTokenCtrl.clear();
        _tlsCaCtrl.clear();
        _iapSaCtrl.clear();
        _iapKeyCtrl.clear();
        _gcloudPathCtrl.clear();
        _gcloudEnvCtrl.clear();
      });
      _autoConnect = true;
      _defaultShare = false;
      _iapMode = .none;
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

  RelayConnectionProfile _buildDraftProfile({required RelayConnectionId id}) {
    final uri = CastLaunchConfig.parseRelayUri(_urlCtrl.text.trim());
    final tlsCa = _tlsCaCtrl.text.trim();
    if (tlsCa.isNotEmpty && uri.scheme != 'wss') {
      throw const FormatException(
        'Custom TLS CA certificate requires a wss:// relay URL.',
      );
    }
    final iap = _parseIapInputs(uri);
    final rawName = _nameCtrl.text.trim();
    return RelayConnectionProfile(
      id: id,
      name: RelayConnectionProfile.normalizeName(
        rawName,
        fallbackHost: uri.host,
      ),
      emoji: RelayConnectionProfile.normalizeEmoji(_emojiCtrl.text),
      serverUrl: '$uri',
      clientToken: _clientTokenCtrl.text.trim(),
      casterToken: _casterTokenCtrl.text.trim(),
      iapServiceAccount: iap.serviceAccount,
      iapKeyFilePath: iap.keyFilePath,
      gcloudPath: iap.gcloudPath,
      gcloudEnvironment: iap.gcloudEnvironment,
      tlsCaPath: tlsCa,
      autoConnect: _autoConnect,
    );
  }

  ({
    String serviceAccount,
    String keyFilePath,
    String gcloudPath,
    Map<String, String> gcloudEnvironment,
  })
  _parseIapInputs(Uri uri) {
    final gcloudPath = _gcloudPathCtrl.text.trim();
    switch (_iapMode) {
      case .none:
        return (
          serviceAccount: '',
          keyFilePath: '',
          gcloudPath: gcloudPath,
          gcloudEnvironment: _preservedGcloudEnvironment(),
        );
      case .serviceAccount:
        if (uri.scheme != 'wss') {
          throw const FormatException(
            'Cloud Run IAP authentication requires a wss:// relay URL.',
          );
        }
        final sa = _iapSaCtrl.text.trim();
        if (sa.isEmpty || !TokenAuthenticator.isValidServiceAccountEmail(sa)) {
          throw const FormatException(
            'Enter a valid GCP service account email.',
          );
        }
        return (
          serviceAccount: sa,
          keyFilePath: '',
          gcloudPath: gcloudPath,
          gcloudEnvironment: EnvironmentOverrides.parseText(
            _gcloudEnvCtrl.text,
          ),
        );
      case .keyFile:
        if (uri.scheme != 'wss') {
          throw const FormatException(
            'Cloud Run IAP authentication requires a wss:// relay URL.',
          );
        }
        final keyPath = _iapKeyCtrl.text.trim();
        if (keyPath.isEmpty) {
          throw const FormatException(
            'Enter a Cloud Run IAP JSON key file path or select None.',
          );
        }
        return (
          serviceAccount: '',
          keyFilePath: keyPath,
          gcloudPath: gcloudPath,
          gcloudEnvironment: const <String, String>{},
        );
    }
  }

  Map<String, String> _preservedGcloudEnvironment() {
    final id = _selectedId;
    if (id == null) return const <String, String>{};
    return widget.workspace.relayManager
            .connectionById(id)
            ?.profile
            .gcloudEnvironment ??
        const <String, String>{};
  }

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
      if (mounted) {
        setState(() => _validationError = error.message);
      }
      return false;
    } on Object catch (error) {
      if (mounted) {
        setState(() => _validationError = '$error');
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  Future<void> _createNewDesktopProfile({required bool connectNow}) async {
    final ws = widget.workspace;
    final draft = _buildDraftProfile(id: const RelayConnectionId(''));
    final createdId = await ws.addConnectionProfile(
      draft,
      setDefaultShare: _defaultShare && draft.isShareCapable,
      connectNow: connectNow,
    );
    if (!mounted) return;
    final created = ws.relayManager.connectionById(createdId);
    setState(() {
      _isAddingNew = false;
      _selectedId = createdId;
      if (created != null) {
        _loadProfileIntoEditors(created);
      } else {
        _recordBaseline();
      }
    });
  }

  Future<void> _updateExistingDesktopProfile(
    RelayConnectionId id, {
    required bool connectNow,
  }) async {
    final ws = widget.workspace;
    final draft = _buildDraftProfile(id: id);
    final effect = await ws.saveConnectionProfile(
      draft,
      setDefaultShare: _defaultShare && draft.isShareCapable,
      reconnect: connectNow,
    );
    if (mounted) {
      final updated = ws.relayManager.connectionById(id);
      if (updated != null) {
        setState(() => _loadProfileIntoEditors(updated));
      } else {
        _recordBaseline();
      }
    }
    if (!connectNow || ws.isDisposed) return;
    if (effect == .saved && draft.iapKeyFilePath.trim().isEmpty) {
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
      final uri = CastLaunchConfig.parseRelayUri(_urlCtrl.text.trim());
      final profile = RelayConnectionProfile(
        id: RelayConnectionManager.webPrimaryConnectionId,
        name: RelayConnectionProfile.normalizeName('', fallbackHost: uri.host),
        serverUrl: '$uri',
        clientToken: _clientTokenCtrl.text.trim(),
        autoConnect: true,
      );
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
      if (mounted) {
        setState(() => _validationError = error.message);
      }
      return false;
    } on Object catch (error) {
      if (mounted) {
        setState(() => _validationError = '$error');
      }
      return false;
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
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
        initialDirectory: _initialTlsCaPickerDirectory(_tlsCaCtrl.text),
      );
      if (mounted && picked != null && picked.trim().isNotEmpty) {
        _tlsCaCtrl.text = picked.trim();
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() => _validationError = 'Failed to select CA file: $error');
      }
    } finally {
      if (mounted) {
        setState(() => _pickingCa = false);
      }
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
    final dir = isWindowsPath
        ? p.windows.dirname(trimmed)
        : p.posix.dirname(trimmed);
    return dir.isEmpty || dir == '.' ? null : dir;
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
      if (mounted) {
        setState(() => _validationError = '$error');
      }
    } finally {
      if (mounted) {
        setState(() => _busy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isFiltering) {
      return _buildSearchSummaryCard();
    }
    if (!widget.workspace.isDesktopHost) {
      return _buildWebSingleOriginView();
    }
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
    final p = widget.palette;
    final manager = widget.workspace.relayManager;
    final current = manager.connections.isNotEmpty
        ? manager.connections.first
        : null;
    final statusError =
        _validationError ??
        current?.authErrorMessage ??
        current?.lastConnectError;
    return SingleChildScrollView(
      key: const ValueKey('connections-web-view'),
      child: SettingsSpacedColumn(
        children: [
          BlenderSettingsPanel(
            id: 'connections-web',
            title: 'Web Relay Connection',
            expanded: true,
            palette: p,
            child: SettingsSpacedColumn(
              spacing: 8,
              children: [
                if (statusError != null)
                  _ErrorBanner(message: statusError, palette: p),
                _LabeledTextField(
                  fieldKey: const ValueKey('connections-url-field'),
                  label: 'Relay Server URL',
                  controller: _urlCtrl,
                  palette: p,
                  enabled: !_busy,
                  hint: defaultClientServerUrl,
                ),
                _LabeledTextField(
                  fieldKey: const ValueKey('connections-client-token-field'),
                  label: 'Viewer Token',
                  controller: _clientTokenCtrl,
                  palette: p,
                  enabled: !_busy,
                  obscureText: true,
                ),
                Row(
                  children: [
                    BlenderButton(
                      buttonKey: const ValueKey(
                        'connections-save-connect-button',
                      ),
                      label: _busy ? 'Connecting...' : 'Connect',
                      icon: Icons.power_settings_new,
                      variant: .primary,
                      palette: p,
                      onPressed: _busy ? null : _connectWebOrigin,
                    ),
                    if (current != null &&
                        current.connectionState != .unconnected) ...[
                      const SizedBox(width: 8),
                      BlenderButton(
                        buttonKey: const ValueKey(
                          'connections-disconnect-button',
                        ),
                        label: 'Disconnect',
                        palette: p,
                        onPressed: _busy
                            ? null
                            : () => _runAction(
                                () => widget.workspace.disconnectConnection(
                                  current.id,
                                ),
                              ),
                      ),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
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
        final detail = selected == null && !_isAddingNew
            ? _buildEmptyDetailState()
            : _buildDetailEditor(selected);
        if (constraints.maxHeight < 240) {
          return SingleChildScrollView(
            child: Column(
              mainAxisSize: .min,
              crossAxisAlignment: .stretch,
              children: [
                _buildCompactConnectionList(connections, selected),
                Divider(height: 12, thickness: 1, color: p.border),
                selected == null && !_isAddingNew
                    ? _buildEmptyDetailState()
                    : _buildDetailContent(selected),
              ],
            ),
          );
        }
        if (constraints.maxWidth < 460) {
          return Column(
            crossAxisAlignment: .stretch,
            children: [
              SizedBox(
                height: 120,
                child: _buildConnectionListRail(connections, selected),
              ),
              Divider(height: 10, thickness: 1, color: p.border),
              Expanded(child: detail),
            ],
          );
        }
        return Row(
          crossAxisAlignment: .stretch,
          children: [
            SizedBox(
              width: 210,
              child: _buildConnectionListRail(connections, selected),
            ),
            VerticalDivider(width: 16, thickness: 1, color: p.border),
            Expanded(child: detail),
          ],
        );
      },
    );
  }

  Widget _buildConnectionListRail(
    List<RelayConnectionSnapshot> connections,
    RelayConnectionSnapshot? selected,
  ) {
    final p = widget.palette;
    final canDisconnectAll =
        widget.workspace.relayManager.hasActiveConnections ||
        widget.workspace.hasActiveLocalShares;
    return Column(
      crossAxisAlignment: .stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Relays (${connections.length})',
                style: TextStyle(
                  color: p.foreground,
                  fontSize: 12,
                  fontWeight: .w600,
                ),
              ),
            ),
            if (canDisconnectAll)
              BlenderButton(
                buttonKey: const ValueKey('connections-disconnect-all'),
                label: 'Disconnect All',
                variant: .ghost,
                palette: p,
                onPressed: _busy
                    ? null
                    : () => _runAction(widget.workspace.disconnectAllRelays),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Expanded(
          child: connections.isEmpty
              ? Center(
                  child: Text(
                    'No relay connections configured.',
                    style: TextStyle(color: p.muted, fontSize: 11.5),
                    textAlign: .center,
                  ),
                )
              : ListView.separated(
                  itemCount: connections.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 4),
                  itemBuilder: (_, index) {
                    final conn = connections[index];
                    return _ConnectionListTile(
                      snapshot: conn,
                      selected: !_isAddingNew && selected?.id == conn.id,
                      palette: p,
                      busy: _busy,
                      onSelect: () => _selectConnection(conn),
                      onToggleConnect: () => _runAction(
                        () => conn.connectionState == .unconnected
                            ? widget.workspace.connectConnection(conn.id)
                            : widget.workspace.disconnectConnection(conn.id),
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 8),
        BlenderButton(
          buttonKey: const ValueKey('connections-add-button'),
          label: 'Add Connection',
          icon: Icons.add,
          variant: .primary,
          palette: p,
          onPressed: _busy ? null : () => _guardAndRun(_beginAddConnection),
        ),
      ],
    );
  }

  Widget _buildEmptyDetailState() {
    final p = widget.palette;
    return Center(
      child: Column(
        mainAxisSize: .min,
        children: [
          Icon(
            Icons.cloud_outlined,
            size: 28,
            color: p.muted.withValues(alpha: 0.65),
          ),
          const SizedBox(height: 8),
          Text(
            'Add a relay connection to view remote terminals or share panes.',
            style: TextStyle(color: p.muted, fontSize: 12),
            textAlign: .center,
          ),
          const SizedBox(height: 12),
          BlenderButton(
            buttonKey: const ValueKey('connections-empty-add-button'),
            label: 'Add Connection',
            icon: Icons.add,
            variant: .primary,
            palette: p,
            onPressed: _busy ? null : _beginAddConnection,
          ),
        ],
      ),
    );
  }

  Widget _buildCompactConnectionList(
    List<RelayConnectionSnapshot> connections,
    RelayConnectionSnapshot? selected,
  ) {
    final p = widget.palette;
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        for (final conn in connections) ...[
          _ConnectionListTile(
            snapshot: conn,
            selected: !_isAddingNew && selected?.id == conn.id,
            palette: p,
            busy: _busy,
            onSelect: () => _selectConnection(conn),
            onToggleConnect: () => _runAction(
              () => conn.connectionState == .unconnected
                  ? widget.workspace.connectConnection(conn.id)
                  : widget.workspace.disconnectConnection(conn.id),
            ),
          ),
          const SizedBox(height: 4),
        ],
        BlenderButton(
          buttonKey: const ValueKey('connections-add-button'),
          label: 'Add Connection',
          icon: Icons.add,
          variant: .primary,
          palette: p,
          onPressed: _busy ? null : () => _guardAndRun(_beginAddConnection),
        ),
      ],
    );
  }

  Widget _buildDetailEditor(RelayConnectionSnapshot? selected) =>
      SingleChildScrollView(
        key: const ValueKey('connections-detail-scroll'),
        child: _buildDetailContent(selected),
      );

  Widget _buildDetailContent(RelayConnectionSnapshot? selected) {
    final p = widget.palette;
    final errorBanner =
        _validationError ??
        selected?.authErrorMessage ??
        selected?.lastConnectError ??
        widget.workspace.statusBanner;
    final isShareCapable = _previewShareCapable();
    return SettingsSpacedColumn(
      spacing: 10,
      children: [
        _buildDetailHeader(selected),
        if (errorBanner != null) _ErrorBanner(message: errorBanner, palette: p),
        _buildNameAndEmojiRow(p),
        if (_emojiPickerOpen) _buildEmojiPickerPanel(p),
        _LabeledTextField(
          fieldKey: const ValueKey('connections-url-field'),
          label: 'Relay Server URL',
          controller: _urlCtrl,
          palette: p,
          enabled: !_busy,
          hint: 'wss://relay.example.com/v1/client',
          onChanged: (_) => setState(() {}),
        ),
        _LabeledTextField(
          fieldKey: const ValueKey('connections-client-token-field'),
          label: 'Viewer Token',
          controller: _clientTokenCtrl,
          palette: p,
          enabled: !_busy,
          obscureText: true,
        ),
        _LabeledTextField(
          fieldKey: const ValueKey('connections-caster-token-field'),
          label: 'Caster Token (optional, for sharing local panes)',
          controller: _casterTokenCtrl,
          palette: p,
          enabled: !_busy,
          obscureText: true,
          onChanged: (_) => setState(() {}),
        ),
        _buildTlsCaRow(),
        _buildIapSection(),
        BlenderCheckbox(
          key: const ValueKey('connections-auto-connect-checkbox'),
          value: _autoConnect,
          palette: p,
          expandLabel: true,
          label: Text(
            'Auto-connect on launch',
            style: TextStyle(color: p.foreground, fontSize: 11.5),
          ),
          onChanged: _busy
              ? null
              : (value) {
                  setState(() => _autoConnect = value);
                  _onDraftInputChanged();
                },
        ),
        BlenderCheckbox(
          key: const ValueKey('connections-default-share-checkbox'),
          value: _defaultShare && isShareCapable,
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
                  setState(() => _defaultShare = value);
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

  Widget _buildDetailHeader(RelayConnectionSnapshot? selected) {
    final p = widget.palette;
    final title = _isAddingNew || selected == null
        ? 'New Relay Connection'
        : selected.profile.name;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      alignment: .spaceBetween,
      crossAxisAlignment: .center,
      children: [
        Text(
          title,
          style: TextStyle(
            color: p.foreground,
            fontSize: 13,
            fontWeight: .w600,
          ),
          overflow: .ellipsis,
        ),
        if (selected != null) _buildDetailHeaderActions(selected, p),
      ],
    );
  }

  Widget _buildDetailHeaderActions(
    RelayConnectionSnapshot selected,
    FtermOverlayPalette p,
  ) {
    final isDisconnected = selected.connectionState == .unconnected;
    return Wrap(
      spacing: 6,
      runSpacing: 6,
      children: [
        if (selected.source != .saved)
          BlenderButton(
            buttonKey: const ValueKey('connections-promote-profile'),
            label: 'Save as Profile',
            icon: Icons.bookmark_add_outlined,
            palette: p,
            onPressed: _busy
                ? null
                : () => _runAction(
                    () => widget.workspace.promoteRuntimeConnectionToSaved(
                      selected.id,
                    ),
                  ),
          ),
        BlenderButton(
          buttonKey: const ValueKey('connections-toggle-connect'),
          label: isDisconnected ? 'Connect' : 'Disconnect',
          palette: p,
          onPressed: _busy ? null : () => _toggleSelectedConnection(selected),
        ),
        BlenderButton(
          buttonKey: const ValueKey('connections-delete-button'),
          label: 'Delete',
          variant: .danger,
          palette: p,
          onPressed: _busy ? null : () => _deleteSelectedConnection(selected),
        ),
      ],
    );
  }

  void _toggleSelectedConnection(RelayConnectionSnapshot selected) {
    final isDisconnected = selected.connectionState == .unconnected;
    unawaited(
      _runAction(
        () => isDisconnected
            ? widget.workspace.connectConnection(selected.id)
            : widget.workspace.disconnectConnection(selected.id),
      ),
    );
  }

  void _deleteSelectedConnection(RelayConnectionSnapshot selected) {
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

  Widget _buildTlsCaRow() {
    final p = widget.palette;
    return Row(
      crossAxisAlignment: .end,
      children: [
        Expanded(
          child: _LabeledTextField(
            fieldKey: const ValueKey('connections-tls-ca-field'),
            label: 'Custom TLS CA Certificate (optional, wss://)',
            controller: _tlsCaCtrl,
            palette: p,
            enabled: !_busy,
            hint: 'Select ca.pem...',
          ),
        ),
        const SizedBox(width: 6),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _tlsCaCtrl,
          builder: (_, value, _) {
            if (value.text.trim().isEmpty) return const SizedBox.shrink();
            return Padding(
              padding: const .only(right: 4),
              child: BlenderIconButton(
                buttonKey: const ValueKey('connections-tls-ca-clear'),
                icon: Icons.close,
                tooltip: 'Clear CA certificate path',
                variant: .ghost,
                palette: p,
                onPressed: _busy ? null : _tlsCaCtrl.clear,
              ),
            );
          },
        ),
        BlenderButton(
          buttonKey: const ValueKey('connections-tls-ca-browse'),
          label: 'Browse',
          icon: Icons.folder_open,
          palette: p,
          onPressed: _busy || _pickingCa ? null : _pickTlsCaFile,
        ),
      ],
    );
  }

  Widget _buildIapSection() {
    final p = widget.palette;
    final gcloudHint = _gcloudPathCtrl.text.trim().isNotEmpty
        ? 'Using custom gcloud path'
        : switch (_probedGcloudPath) {
            final found? => 'Auto-detected: $found',
            null =>
              'gcloud not found on PATH — enter full path '
                  '(e.g. /Users/.../google-cloud-sdk/bin/gcloud)',
          };
    return SettingsSpacedColumn(
      spacing: 8,
      children: [
        Text(
          'Cloud Run IAP Authentication (wss://)',
          style: TextStyle(color: p.muted, fontSize: 11, fontWeight: .w600),
        ),
        BlenderSegmentedControl<_IapEditorMode>(
          palette: p,
          value: _iapMode,
          onChanged: _busy
              ? null
              : (mode) {
                  setState(() {
                    _iapMode = mode;
                    _validationError = null;
                  });
                  _onDraftInputChanged();
                },
          options: const <BlenderSegmentedOption<_IapEditorMode>>[
            BlenderSegmentedOption(
              value: .none,
              label: 'None',
              key: ValueKey('connections-iap-mode-none'),
            ),
            BlenderSegmentedOption(
              value: .serviceAccount,
              label: 'Service Account',
              key: ValueKey('connections-iap-mode-sa'),
            ),
            BlenderSegmentedOption(
              value: .keyFile,
              label: 'JSON Key File',
              key: ValueKey('connections-iap-mode-key'),
            ),
          ],
        ),
        if (_iapMode == .serviceAccount) ...[
          _LabeledTextField(
            fieldKey: const ValueKey('connections-iap-sa-field'),
            label: 'GCP Service Account Email',
            controller: _iapSaCtrl,
            palette: p,
            enabled: !_busy,
            hint: 'viewer@project.iam.gserviceaccount.com',
          ),
          _LabeledTextField(
            fieldKey: const ValueKey('connections-gcloud-path-field'),
            label: 'gcloud Path Override (optional)',
            controller: _gcloudPathCtrl,
            palette: p,
            enabled: !_busy,
            onChanged: (_) => setState(() {}),
          ),
          Text(
            gcloudHint,
            key: const ValueKey('connections-gcloud-probe-hint'),
            style: TextStyle(color: p.muted, fontSize: 10.5),
          ),
          _LabeledTextField(
            fieldKey: const ValueKey('connections-gcloud-env-field'),
            label: 'gcloud Environment Overrides (KEY=VALUE per line)',
            controller: _gcloudEnvCtrl,
            palette: p,
            enabled: !_busy,
            maxLines: 3,
          ),
        ],
        if (_iapMode == .keyFile)
          _LabeledTextField(
            fieldKey: const ValueKey('connections-iap-key-field'),
            label: 'Service Account JSON Key File Path',
            controller: _iapKeyCtrl,
            palette: p,
            enabled: !_busy,
            hint: '/path/to/service-account.json',
          ),
      ],
    );
  }

  Widget _buildNameAndEmojiRow(FtermOverlayPalette p) => Row(
    crossAxisAlignment: .end,
    children: [
      Expanded(
        child: _LabeledTextField(
          fieldKey: const ValueKey('connections-name-field'),
          label: 'Connection Name',
          controller: _nameCtrl,
          palette: p,
          enabled: !_busy,
          hint: 'Prod GCP',
        ),
      ),
      const SizedBox(width: 8),
      SizedBox(
        width: 84,
        child: _LabeledTextField(
          fieldKey: const ValueKey('connections-emoji-field'),
          label: 'Tab Emoji',
          controller: _emojiCtrl,
          palette: p,
          enabled: !_busy,
          hint: '☁️',
          onTap: () {
            if (!_emojiPickerOpen) {
              setState(() => _emojiPickerOpen = true);
            }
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
    return _ConnectionEmojiPickerPanel(
      palette: p,
      activeEmoji: RelayConnectionProfile.normalizeEmoji(_emojiCtrl.text),
      busy: _busy,
      osShortcutHint: ConnectionEmojiCatalog.osEmojiShortcutHint(
        isMacOs: platform == .macOS,
        isWindows: platform == .windows,
      ),
      onSelect: (emoji) {
        _emojiCtrl.text = emoji;
        setState(() => _emojiPickerOpen = false);
      },
      onClear: () {
        _emojiCtrl.clear();
        setState(() => _emojiPickerOpen = false);
      },
      onClose: () => setState(() => _emojiPickerOpen = false),
    );
  }

  bool _previewShareCapable() {
    if (_casterTokenCtrl.text.trim().isNotEmpty) return true;
    try {
      final parsed = CastLaunchConfig.parseRelayUri(_urlCtrl.text.trim());
      return RelayConnectionProfile.isLoopbackHost(parsed.host);
    } on FormatException {
      return false;
    }
  }
}

final class _ConnectionListTile extends StatelessWidget {
  final RelayConnectionSnapshot snapshot;
  final bool selected;
  final FtermOverlayPalette palette;
  final bool busy;
  final VoidCallback onSelect;
  final VoidCallback onToggleConnect;

  const _ConnectionListTile({
    required this.snapshot,
    required this.selected,
    required this.palette,
    required this.busy,
    required this.onSelect,
    required this.onToggleConnect,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final statusColor = _statusDotColor(snapshot.connectionState, p);
    final host =
        snapshot.profile.parsedServerUri?.host ?? snapshot.profile.serverUrl;
    final sourceBadge = switch (snapshot.source) {
      .saved => null,
      .cliEphemeral => 'CLI',
      .managedLocal => 'Local',
    };
    return Material(
      color: selected ? p.accent.withValues(alpha: 0.16) : p.surfaceAlt,
      shape: RoundedRectangleBorder(
        borderRadius: .circular(5),
        side: BorderSide(color: selected ? p.accent : p.border),
      ),
      clipBehavior: .antiAlias,
      child: InkWell(
        key: ValueKey('connections-item-${snapshot.id.value}'),
        onTap: onSelect,
        child: Padding(
          padding: const .symmetric(horizontal: 8, vertical: 6),
          child: Row(
            children: [
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(color: statusColor, shape: .circle),
              ),
              const SizedBox(width: 6),
              if (snapshot.profile.emoji case final emoji?)
                Text(emoji, style: const TextStyle(fontSize: 13))
              else
                Icon(Icons.cloud_outlined, size: 14, color: p.muted),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: .start,
                  mainAxisSize: .min,
                  children: [
                    Row(
                      children: [
                        Flexible(
                          child: Text(
                            snapshot.profile.name,
                            maxLines: 1,
                            overflow: .ellipsis,
                            style: TextStyle(
                              color: p.foreground,
                              fontSize: 11.5,
                              fontWeight: selected ? .w600 : .w500,
                            ),
                          ),
                        ),
                        if (sourceBadge != null) ...[
                          const SizedBox(width: 4),
                          Text(
                            sourceBadge,
                            style: TextStyle(color: p.accent, fontSize: 9.5),
                          ),
                        ],
                      ],
                    ),
                    Text(
                      host,
                      maxLines: 1,
                      overflow: .ellipsis,
                      style: TextStyle(color: p.muted, fontSize: 10),
                    ),
                  ],
                ),
              ),
              BlenderIconButton(
                buttonKey: ValueKey(
                  'connections-item-toggle-${snapshot.id.value}',
                ),
                icon: snapshot.connectionState == .unconnected
                    ? Icons.play_arrow
                    : Icons.stop,
                tooltip: snapshot.connectionState == .unconnected
                    ? 'Connect'
                    : 'Disconnect',
                size: 22,
                iconSize: 13,
                variant: .ghost,
                palette: p,
                onPressed: busy ? null : onToggleConnect,
              ),
            ],
          ),
        ),
      ),
    );
  }

  static Color _statusDotColor(
    ClientConnectionState state,
    FtermOverlayPalette p,
  ) => switch (state) {
    .authenticated => const Color(0xFF4CAF50),
    .connecting || .reconnecting => p.warning,
    .authFailed => p.danger,
    .unconnected => p.muted.withValues(alpha: 0.5),
  };
}

final class _LabeledTextField extends StatelessWidget {
  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final FtermOverlayPalette palette;
  final bool enabled;
  final bool obscureText;
  final String? hint;
  final int maxLines;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onTap;

  const _LabeledTextField({
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.palette,
    required this.enabled,
    this.obscureText = false,
    this.hint,
    this.maxLines = 1,
    this.onChanged,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Column(
      crossAxisAlignment: .start,
      mainAxisSize: .min,
      children: [
        Text(label, style: TextStyle(color: p.muted, fontSize: 11)),
        const SizedBox(height: 4),
        TextField(
          key: fieldKey,
          controller: controller,
          enabled: enabled,
          obscureText: obscureText,
          maxLines: obscureText ? 1 : maxLines,
          onChanged: onChanged,
          onTap: onTap,
          style: TextStyle(color: p.foreground, fontSize: 12),
          decoration: InputDecoration(
            isDense: true,
            hintText: hint,
            hintStyle: TextStyle(
              color: p.muted.withValues(alpha: 0.6),
              fontSize: 11.5,
            ),
            filled: true,
            fillColor: p.surface,
            contentPadding: const .symmetric(horizontal: 8, vertical: 7),
            border: OutlineInputBorder(
              borderRadius: .circular(5),
              borderSide: BorderSide(color: p.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: .circular(5),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: .circular(5),
              borderSide: BorderSide(color: p.accent),
            ),
          ),
        ),
      ],
    );
  }
}

final class _ConnectionEmojiPickerPanel extends StatefulWidget {
  final FtermOverlayPalette palette;
  final String? activeEmoji;
  final bool busy;
  final String osShortcutHint;
  final ValueChanged<String> onSelect;
  final VoidCallback onClear;
  final VoidCallback onClose;

  const _ConnectionEmojiPickerPanel({
    required this.palette,
    required this.activeEmoji,
    required this.busy,
    required this.osShortcutHint,
    required this.onSelect,
    required this.onClear,
    required this.onClose,
  });

  @override
  State<_ConnectionEmojiPickerPanel> createState() =>
      _ConnectionEmojiPickerPanelState();
}

final class _ConnectionEmojiPickerPanelState
    extends State<_ConnectionEmojiPickerPanel> {
  final TextEditingController _searchCtrl = TextEditingController();
  ConnectionEmojiCategory? _selectedCategory;

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.palette;
    final query = _searchCtrl.text;
    final matches = ConnectionEmojiCatalog.search(
      query: query,
      category: _selectedCategory,
    );
    return Container(
      key: const ValueKey('connections-emoji-picker-panel'),
      padding: const .all(8),
      decoration: BoxDecoration(
        color: p.surfaceAlt,
        borderRadius: .circular(5),
        border: .all(color: p.border),
      ),
      child: Column(
        crossAxisAlignment: .stretch,
        mainAxisSize: .min,
        children: [
          _buildSearchRow(p, query),
          const SizedBox(height: 6),
          _buildCategoryStrip(p),
          const SizedBox(height: 6),
          _buildEmojiGrid(p, matches),
          const SizedBox(height: 6),
          _buildFooter(p),
        ],
      ),
    );
  }

  Widget _buildSearchRow(FtermOverlayPalette p, String query) => Row(
    children: [
      Expanded(
        child: TextField(
          key: const ValueKey('connections-emoji-search-field'),
          controller: _searchCtrl,
          enabled: !widget.busy,
          onChanged: (_) => setState(() {}),
          style: TextStyle(color: p.foreground, fontSize: 11.5),
          decoration: InputDecoration(
            isDense: true,
            hintText: 'Search (whale, lock, rocket, linux...)',
            hintStyle: TextStyle(
              color: p.muted.withValues(alpha: 0.65),
              fontSize: 11,
            ),
            prefixIcon: Icon(Icons.search, size: 14, color: p.muted),
            prefixIconConstraints: const BoxConstraints(
              minWidth: 26,
              minHeight: 24,
            ),
            filled: true,
            fillColor: p.surface,
            contentPadding: const .symmetric(horizontal: 6, vertical: 6),
            border: OutlineInputBorder(
              borderRadius: .circular(4),
              borderSide: BorderSide(color: p.border),
            ),
            enabledBorder: OutlineInputBorder(
              borderRadius: .circular(4),
              borderSide: BorderSide(color: p.border),
            ),
            focusedBorder: OutlineInputBorder(
              borderRadius: .circular(4),
              borderSide: BorderSide(color: p.accent),
            ),
          ),
        ),
      ),
      if (query.isNotEmpty) ...[
        const SizedBox(width: 4),
        BlenderIconButton(
          buttonKey: const ValueKey('connections-emoji-search-clear'),
          icon: Icons.close,
          tooltip: 'Clear emoji search',
          size: 24,
          iconSize: 13,
          variant: .ghost,
          palette: p,
          onPressed: () {
            _searchCtrl.clear();
            setState(() {});
          },
        ),
      ],
    ],
  );

  Widget _buildCategoryStrip(FtermOverlayPalette p) => Wrap(
    spacing: 4,
    runSpacing: 4,
    children: [
      _buildCategoryChip(
        key: const ValueKey('connections-emoji-cat-all'),
        label: 'All',
        selected: _selectedCategory == null,
        palette: p,
        onTap: () => setState(() => _selectedCategory = null),
      ),
      for (final category in ConnectionEmojiCategory.values)
        _buildCategoryChip(
          key: ValueKey('connections-emoji-cat-${category.name}'),
          label: category.label,
          selected: _selectedCategory == category,
          palette: p,
          onTap: () => setState(() => _selectedCategory = category),
        ),
    ],
  );

  Widget _buildCategoryChip({
    required Key key,
    required String label,
    required bool selected,
    required FtermOverlayPalette palette,
    required VoidCallback onTap,
  }) => Material(
    color: selected ? palette.accent.withValues(alpha: 0.22) : palette.surface,
    shape: RoundedRectangleBorder(
      borderRadius: .circular(4),
      side: BorderSide(color: selected ? palette.accent : palette.border),
    ),
    clipBehavior: .antiAlias,
    child: InkWell(
      key: key,
      onTap: widget.busy ? null : onTap,
      child: Padding(
        padding: const .symmetric(horizontal: 7, vertical: 3),
        child: Text(
          label,
          style: TextStyle(
            color: selected ? palette.foreground : palette.muted,
            fontSize: 10.5,
            fontWeight: selected ? .w600 : .w500,
          ),
        ),
      ),
    ),
  );

  Widget _buildEmojiGrid(
    FtermOverlayPalette p,
    List<ConnectionEmojiEntry> matches,
  ) {
    if (matches.isEmpty) {
      return SizedBox(
        height: 52,
        child: Center(
          child: Text(
            'No matching emojis — ${widget.osShortcutHint}',
            style: TextStyle(color: p.muted, fontSize: 11),
            textAlign: .center,
          ),
        ),
      );
    }
    return SizedBox(
      height: 156,
      child: GridView.builder(
        key: const ValueKey('connections-emoji-grid'),
        gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
          maxCrossAxisExtent: 34,
          mainAxisSpacing: 4,
          crossAxisSpacing: 4,
          childAspectRatio: 1.05,
        ),
        itemCount: matches.length,
        itemBuilder: (_, index) {
          final entry = matches[index];
          final selected = widget.activeEmoji == entry.emoji;
          return Tooltip(
            message: entry.name,
            child: Material(
              color: selected ? p.accent.withValues(alpha: 0.22) : p.surface,
              shape: RoundedRectangleBorder(
                borderRadius: .circular(4),
                side: BorderSide(color: selected ? p.accent : p.border),
              ),
              clipBehavior: .antiAlias,
              child: InkWell(
                key: ValueKey('connections-emoji-option-${entry.emoji}'),
                onTap: widget.busy ? null : () => widget.onSelect(entry.emoji),
                child: Center(
                  child: Text(
                    entry.emoji,
                    style: const TextStyle(fontSize: 15),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildFooter(FtermOverlayPalette p) => Wrap(
    spacing: 8,
    runSpacing: 4,
    alignment: .spaceBetween,
    crossAxisAlignment: .center,
    children: [
      Text(
        widget.osShortcutHint,
        key: const ValueKey('connections-emoji-os-hint'),
        style: TextStyle(color: p.muted, fontSize: 10.5),
      ),
      Row(
        mainAxisSize: .min,
        children: [
          if (widget.activeEmoji != null)
            BlenderButton(
              buttonKey: const ValueKey('connections-emoji-clear'),
              label: 'Clear',
              variant: .ghost,
              palette: p,
              onPressed: widget.busy ? null : widget.onClear,
            ),
          BlenderButton(
            buttonKey: const ValueKey('connections-emoji-close'),
            label: 'Close',
            variant: .ghost,
            palette: p,
            onPressed: widget.onClose,
          ),
        ],
      ),
    ],
  );
}

final class _ErrorBanner extends StatelessWidget {
  final String message;
  final FtermOverlayPalette palette;

  const _ErrorBanner({required this.message, required this.palette});

  @override
  Widget build(BuildContext context) => Container(
    key: const ValueKey('connections-error-banner'),
    padding: const .all(8),
    decoration: BoxDecoration(
      color: palette.danger.withValues(alpha: 0.14),
      borderRadius: .circular(5),
      border: .all(color: palette.danger.withValues(alpha: 0.6)),
    ),
    child: Text(
      message,
      style: TextStyle(color: palette.danger, fontSize: 11.5),
    ),
  );
}
