import 'package:fterm/src/settings_storage.dart';

/// In-memory [BatchSettingsStorage] double shared across `apps/fterm` tests.
final class MemorySettingsStorage implements BatchSettingsStorage {
  /// Mutable backing key/value map.
  final Map<String, String> data = <String, String>{};

  /// Number of individual or batched writes recorded.
  int writeCount = 0;

  /// Number of [flush] calls observed.
  int flushCount = 0;

  /// Number of [invalidateCache] calls observed.
  int invalidateCount = 0;

  @override
  Object? lastError;

  @override
  String? getItem(String key) => data[key];

  @override
  void setItem(String key, String value) {
    writeCount += 1;
    data[key] = value;
  }

  @override
  void setItems(Map<String, String> entries) {
    if (entries.isEmpty) return;
    writeCount += 1;
    data.addAll(entries);
  }

  @override
  void invalidateCache() {
    invalidateCount += 1;
  }

  @override
  Future<void> flush() async {
    flushCount += 1;
  }
}
