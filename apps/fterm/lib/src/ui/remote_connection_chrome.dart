import 'package:material_ui/material_ui.dart';
import 'package:termui/termui.dart' as tui;

import '../workspace/fterm_pane_controller.dart';
import '../workspace/fterm_workspace_controller.dart';
import '../workspace/relay_connection_manager.dart';
import 'fterm_shell_scaffold.dart' show clampShellColorContrast;

/// Resolved tab badge indicating whether a remote tab displays a custom
/// single-grapheme emoji or the default cloud icon.
typedef RemoteTabBadge = ({String? emoji, bool isRemote});

/// Resolved top-bar aggregate cloud icon, contrast-clamped color, and tooltip.
typedef AggregateCloudChrome = ({IconData icon, Color color, String tooltip});

/// Connection-grouped remote directory entries for `_SessionPickerOverlay`.
final class RemoteSessionGroup {
  /// Owning connection snapshot (name, emoji, state, uptime, error).
  final RelayConnectionSnapshot connection;

  /// Ordered remote directory sessions advertised by [connection].
  final List<RemoteSessionEntry> sessions;

  /// Creates an immutable [RemoteSessionGroup].
  RemoteSessionGroup({
    required this.connection,
    required List<RemoteSessionEntry> sessions,
  }) : sessions = List<RemoteSessionEntry>.unmodifiable(sessions);
}

/// Formats connection uptime between [connectedAtUtc] and [nowUtc] in compact
/// human-readable units (`12s`, `14m`, `2h 15m`, `3d 4h`).
String formatConnectionUptime(DateTime connectedAtUtc, DateTime nowUtc) {
  final delta = nowUtc.toUtc().difference(connectedAtUtc.toUtc());
  final totalSeconds = delta.isNegative ? 0 : delta.inSeconds;
  if (totalSeconds < 60) return '${totalSeconds}s';
  final totalMinutes = totalSeconds ~/ 60;
  if (totalMinutes < 60) return '${totalMinutes}m';
  final totalHours = totalMinutes ~/ 60;
  if (totalHours < 24) {
    final remMinutes = totalMinutes % 60;
    return remMinutes == 0 ? '${totalHours}h' : '${totalHours}h ${remMinutes}m';
  }
  final days = totalHours ~/ 24;
  final remHours = totalHours % 24;
  return remHours == 0 ? '${days}d' : '${days}d ${remHours}h';
}

/// Resolves whether [tab] is remote and whether its primary remote connection
/// supplies an optional 1-grapheme emoji replacing the default cloud icon.
RemoteTabBadge resolveRemoteTabBadge(
  FtermTabState tab,
  Map<String, FtermPaneController> panes,
  RelayConnectionManager manager,
) {
  final ref = _primaryRemoteRefForTab(tab, panes);
  if (ref == null) return (emoji: null, isRemote: false);
  final emoji = manager.connectionById(ref.connectionId)?.profile.emoji;
  return (emoji: emoji, isRemote: true);
}

/// Formats the hover tooltip for a remote tab chip (`<name> · connected <uptime>`
/// or `<name> · <state>`), emitting one line per distinct connection in
/// multi-connection split tabs.
String? formatRemoteTabTooltip(
  FtermTabState tab,
  Map<String, FtermPaneController> panes,
  RelayConnectionManager manager,
  DateTime nowUtc,
) {
  final seen = <RelayConnectionId>{};
  final lines = <String>[];
  for (final paneId in tab.splitTree.paneIds) {
    final ref = panes[paneId]?.remoteSessionRef;
    if (ref == null || !seen.add(ref.connectionId)) continue;
    final conn = manager.connectionById(ref.connectionId);
    if (conn == null) {
      lines.add(ref.connectionId.value);
      continue;
    }
    lines.add(_formatConnectionStatusLine(conn, nowUtc));
  }
  return lines.isEmpty ? null : lines.join('\n');
}

/// Resolves the aggregate top-bar cloud action button icon, contrast-clamped
/// color, and multi-connection tooltip summary.
AggregateCloudChrome resolveAggregateCloudChrome(
  RelayConnectionManager manager,
  tui.TerminalColorTheme theme,
  Color chromeBg, {
  DateTime? nowUtc,
  String? fallbackErrorSummary,
}) {
  final connections = manager.connections;
  final fg = Color(theme.foreground.argb);
  final (icon, color, headline) = switch (manager.aggregateConnectionState) {
    .authenticated => (
      Icons.cloud_done_outlined,
      clampShellColorContrast(
        Color(theme.resolveAnsi256(2).argb),
        chromeBg,
        minRatio: 3.0,
      ),
      _authenticatedHeadline(connections),
    ),
    .connecting || .reconnecting => (
      Icons.cloud_sync_outlined,
      clampShellColorContrast(
        Color(theme.resolveAnsi256(3).argb),
        chromeBg,
        minRatio: 3.0,
      ),
      _connectingHeadline(connections, fallbackErrorSummary),
    ),
    .authFailed => (
      Icons.cloud_off_outlined,
      clampShellColorContrast(
        Color(theme.resolveAnsi256(1).argb),
        chromeBg,
        minRatio: 3.0,
      ),
      'Relay authentication failed — manage connections (Ctrl+\\ c)',
    ),
    .unconnected => (
      Icons.cloud_outlined,
      fg.withValues(alpha: 0.72),
      connections.isEmpty
          ? 'Manage relay connections (Ctrl+\\ c)'
          : '${connections.length} relay(s) disconnected — manage (Ctrl+\\ c)',
    ),
  };

  if (connections.isEmpty) {
    return (icon: icon, color: color, tooltip: headline);
  }
  final effectiveNow = (nowUtc ?? DateTime.now()).toUtc();
  final lines = <String>[
    headline,
    for (final conn in connections)
      '• ${_formatConnectionStatusLine(conn, effectiveNow)}',
  ];
  return (icon: icon, color: color, tooltip: lines.join('\n'));
}

/// Groups [RelayConnectionManager.availableRemoteSessions] by owning connection
/// in canonical connection order (`saved`, `cliEphemeral`, `managedLocal`).
List<RemoteSessionGroup> groupRemoteSessionsByConnection(
  RelayConnectionManager manager,
) {
  final sessionsByConn = <RelayConnectionId, List<RemoteSessionEntry>>{};
  for (final entry in manager.availableRemoteSessions) {
    (sessionsByConn[entry.connectionId] ??= <RemoteSessionEntry>[]).add(entry);
  }
  final groups = <RemoteSessionGroup>[
    for (final conn in manager.connections)
      if (sessionsByConn[conn.id] case final list? when list.isNotEmpty)
        RemoteSessionGroup(connection: conn, sessions: list),
  ];
  return List<RemoteSessionGroup>.unmodifiable(groups);
}

/// Builds a collision-free `ValueKey` string qualified by connection and
/// session identifier (`'$prefix-${ref.connectionId.value}:${ref.sessionId.value}'`).
String buildQualifiedSessionKey(String prefix, RemoteSessionRef ref) =>
    '$prefix-${ref.connectionId.value}:${ref.sessionId.value}';

RemoteSessionRef? _primaryRemoteRefForTab(
  FtermTabState tab,
  Map<String, FtermPaneController> panes,
) {
  final focusedRef = panes[tab.splitTree.focusedPaneId]?.remoteSessionRef;
  if (focusedRef != null) return focusedRef;
  for (final paneId in tab.splitTree.paneIds) {
    final ref = panes[paneId]?.remoteSessionRef;
    if (ref != null) return ref;
  }
  return null;
}

String _formatConnectionStatusLine(
  RelayConnectionSnapshot conn,
  DateTime nowUtc,
) {
  final prefix = conn.profile.emoji != null
      ? '${conn.profile.emoji} ${conn.profile.name}'
      : conn.profile.name;
  return switch (conn.connectionState) {
    .authenticated => switch (conn.connectedAtUtc) {
      final at? => '$prefix · connected ${formatConnectionUptime(at, nowUtc)}',
      null => '$prefix · connected',
    },
    .connecting => '$prefix · connecting',
    .reconnecting => '$prefix · reconnecting',
    .authFailed => '$prefix · auth failed',
    .unconnected => '$prefix · disconnected',
  };
}

String _authenticatedHeadline(List<RelayConnectionSnapshot> connections) {
  var connectedCount = 0;
  for (final conn in connections) {
    if (conn.connectionState == .authenticated) connectedCount += 1;
  }
  if (connections.length <= 1) {
    return 'Relay connected — manage connections (Ctrl+\\ c)';
  }
  return '$connectedCount/${connections.length} relays connected — '
      'manage connections (Ctrl+\\ c)';
}

String _connectingHeadline(
  List<RelayConnectionSnapshot> connections,
  String? fallbackErrorSummary,
) {
  String? summary = fallbackErrorSummary;
  if (summary == null) {
    for (final conn in connections) {
      if (conn.lastConnectError case final err?) {
        summary = err.split('\n').first.trim();
        break;
      }
    }
  }
  return summary != null && summary.isNotEmpty
      ? 'Relay connecting — $summary (Ctrl+\\ c)'
      : 'Relay connecting — manage connections (Ctrl+\\ c)';
}
