import 'package:material_ui/material_ui.dart';
import 'package:termui_cast_client_core/termui_cast_client_core.dart';

import '../../workspace/relay_connection_models.dart';
import '../fterm_overlays.dart';
import 'settings_primitives.dart';

/// Left-hand master list rail showing saved and runtime relay connections
/// along with `Disconnect All` and `Add Connection` actions.
final class ConnectionListRail extends StatelessWidget {
  /// Ordered connection snapshots to render.
  final List<RelayConnectionSnapshot> connections;

  /// Currently selected connection snapshot, or `null` when adding a new one.
  final RelayConnectionSnapshot? selected;

  /// Whether the editor is currently creating a brand-new connection.
  final bool isAddingNew;

  /// Whether `Disconnect All` should be shown (active relays or local shares).
  final bool canDisconnectAll;

  /// Whether an async action is currently in flight.
  final bool busy;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Called when the user selects a connection row.
  final ValueChanged<RelayConnectionSnapshot> onSelect;

  /// Called when the user clicks a row's inline Connect/Disconnect button.
  final ValueChanged<RelayConnectionSnapshot> onToggleConnect;

  /// Called when the user clicks `Add Connection`.
  final VoidCallback onAddConnection;

  /// Called when the user clicks `Disconnect All`.
  final VoidCallback onDisconnectAll;

  /// Creates a [ConnectionListRail].
  const ConnectionListRail({
    super.key,
    required this.connections,
    required this.selected,
    required this.isAddingNew,
    required this.canDisconnectAll,
    required this.busy,
    required this.palette,
    required this.onSelect,
    required this.onToggleConnect,
    required this.onAddConnection,
    required this.onDisconnectAll,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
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
                onPressed: busy ? null : onDisconnectAll,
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
                    return ConnectionListTile(
                      snapshot: conn,
                      selected: !isAddingNew && selected?.id == conn.id,
                      palette: p,
                      busy: busy,
                      onSelect: () => onSelect(conn),
                      onToggleConnect: () => onToggleConnect(conn),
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
          onPressed: busy ? null : onAddConnection,
        ),
      ],
    );
  }
}

/// Non-scrolling stacked list of connections used on short viewports (`<240px`).
final class CompactConnectionList extends StatelessWidget {
  /// Ordered connection snapshots to render.
  final List<RelayConnectionSnapshot> connections;

  /// Currently selected connection snapshot, or `null`.
  final RelayConnectionSnapshot? selected;

  /// Whether the editor is currently creating a new connection.
  final bool isAddingNew;

  /// Whether an async action is currently in flight.
  final bool busy;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Called when the user selects a connection row.
  final ValueChanged<RelayConnectionSnapshot> onSelect;

  /// Called when the user toggles a row's connection state.
  final ValueChanged<RelayConnectionSnapshot> onToggleConnect;

  /// Called when the user clicks `Add Connection`.
  final VoidCallback onAddConnection;

  /// Creates a [CompactConnectionList].
  const CompactConnectionList({
    super.key,
    required this.connections,
    required this.selected,
    required this.isAddingNew,
    required this.busy,
    required this.palette,
    required this.onSelect,
    required this.onToggleConnect,
    required this.onAddConnection,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Column(
      mainAxisSize: .min,
      crossAxisAlignment: .stretch,
      children: [
        for (final conn in connections) ...[
          ConnectionListTile(
            snapshot: conn,
            selected: !isAddingNew && selected?.id == conn.id,
            palette: p,
            busy: busy,
            onSelect: () => onSelect(conn),
            onToggleConnect: () => onToggleConnect(conn),
          ),
          const SizedBox(height: 4),
        ],
        BlenderButton(
          buttonKey: const ValueKey('connections-add-button'),
          label: 'Add Connection',
          icon: Icons.add,
          variant: .primary,
          palette: p,
          onPressed: busy ? null : onAddConnection,
        ),
      ],
    );
  }
}

/// Empty-state detail view prompting the user to add their first relay profile.
final class ConnectionEmptyDetailState extends StatelessWidget {
  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether an async action is currently in flight.
  final bool busy;

  /// Called when the user clicks `Add Connection`.
  final VoidCallback onAddConnection;

  /// Creates a [ConnectionEmptyDetailState].
  const ConnectionEmptyDetailState({
    super.key,
    required this.palette,
    required this.busy,
    required this.onAddConnection,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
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
            onPressed: busy ? null : onAddConnection,
          ),
        ],
      ),
    );
  }
}

/// Selectable connection tile showing live status dot, optional tab emoji,
/// display name, origin badge, host subtitle, and inline connect/disconnect.
final class ConnectionListTile extends StatelessWidget {
  /// Live snapshot for this connection.
  final RelayConnectionSnapshot snapshot;

  /// Whether this row is currently selected in the master-detail view.
  final bool selected;

  /// Active overlay palette.
  final FtermOverlayPalette palette;

  /// Whether an async action is currently in flight.
  final bool busy;

  /// Called when the user taps the tile.
  final VoidCallback onSelect;

  /// Called when the user clicks the inline Connect/Disconnect icon button.
  final VoidCallback onToggleConnect;

  /// Creates a [ConnectionListTile].
  const ConnectionListTile({
    super.key,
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
