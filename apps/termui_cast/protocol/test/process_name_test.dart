@TestOn('vm')
library;

import 'dart:convert';
import 'dart:io';

import 'package:checks/checks.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:test/test.dart';

void main() {
  group('setProcessName', () {
    late Directory tempDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('termui_process_name_');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('writes names up to 15 UTF-8 bytes verbatim on Linux', () {
      final commFile = File('${tempDir.path}/comm');

      setProcessName('termui_cast', isLinux: true, commPath: commFile.path);

      check(commFile.readAsStringSync()).equals('termui_cast');
    });

    test('truncates ASCII names longer than 15 bytes to 15 bytes', () {
      final commFile = File('${tempDir.path}/comm');

      setProcessName(
        'termui_cast_server',
        isLinux: true,
        commPath: commFile.path,
      );

      final written = commFile.readAsStringSync();
      check(written).equals('termui_cast_ser');
      check(utf8.encode(written).length).equals(maxLinuxProcessNameBytes);
    });

    test('truncates multi-byte UTF-8 names on grapheme cluster boundaries', () {
      final commFile = File('${tempDir.path}/comm');
      // Each rocket emoji is 4 UTF-8 bytes; 4 rockets = 16 bytes -> 3 fit (12).
      setProcessName('🚀🚀🚀🚀', isLinux: true, commPath: commFile.path);

      final written = commFile.readAsStringSync();
      check(written).equals('🚀🚀🚀');
      check(
        utf8.encode(written).length,
      ).isLessOrEqual(maxLinuxProcessNameBytes);

      // Family ZWJ emoji is 25 UTF-8 bytes (> 15) after an ASCII prefix.
      setProcessName('cast👨‍👩‍👧‍👦', isLinux: true, commPath: commFile.path);
      check(commFile.readAsStringSync()).equals('cast');
    });

    test('does nothing on non-Linux platforms', () {
      final commFile = File('${tempDir.path}/comm');

      setProcessName('termui_cast', isLinux: false, commPath: commFile.path);

      check(commFile.existsSync()).isFalse;
    });

    test('does nothing for empty names or oversized leading grapheme', () {
      final commFile = File('${tempDir.path}/comm');

      setProcessName('', isLinux: true, commPath: commFile.path);
      check(commFile.existsSync()).isFalse;

      setProcessName('👨‍👩‍👧‍👦', isLinux: true, commPath: commFile.path);
      check(commFile.existsSync()).isFalse;
    });

    test(
      'silently ignores FileSystemException when commPath is unavailable',
      () {
        final missingPath = '${tempDir.path}/nonexistent_dir/comm';

        check(
          () => setProcessName(
            'termui_cast',
            isLinux: true,
            commPath: missingPath,
          ),
        ).returnsNormally();
      },
    );
  });
}
