import 'dart:convert';
import 'dart:io';

import 'package:characters/characters.dart';

/// Maximum UTF-8 byte length accepted by Linux `/proc/self/comm`
/// (`TASK_COMM_LEN - 1`).
const int maxLinuxProcessNameBytes = 15;

/// Sets the Linux process name (`/proc/self/comm`) to [name].
///
/// Compiled Dart executables have their main-thread name overwritten by the
/// Dart VM (`dart:<executable>`). Because Dart isolates execute on worker
/// threads rather than the process thread-group leader, writing directly to
/// `/proc/self/comm` updates the main process name visible to `ps`, `top`,
/// `pgrep`, and `pkill`.
///
/// Names longer than [maxLinuxProcessNameBytes] UTF-8 bytes are truncated on
/// grapheme-cluster boundaries. No-ops on non-Linux platforms, for empty
/// names, or when `/proc/self/comm` is unavailable or restricted.
void setProcessName(
  String name, {
  bool? isLinux,
  String commPath = '/proc/self/comm',
}) {
  if (!(isLinux ?? Platform.isLinux)) return;
  final truncated = _truncateUtf8Bytes(name, maxLinuxProcessNameBytes);
  if (truncated.isEmpty) return;
  try {
    File(commPath).writeAsStringSync(truncated);
  } on FileSystemException {
    // Ignore if /proc is unavailable or restricted.
  }
}

String _truncateUtf8Bytes(String value, int maxBytes) {
  if (value.isEmpty || maxBytes <= 0) return '';
  if (utf8.encode(value).length <= maxBytes) return value;
  final buffer = StringBuffer();
  var usedBytes = 0;
  for (final cluster in value.characters) {
    final clusterBytes = utf8.encode(cluster).length;
    if (usedBytes + clusterBytes > maxBytes) break;
    buffer.write(cluster);
    usedBytes += clusterBytes;
  }
  return buffer.toString();
}
