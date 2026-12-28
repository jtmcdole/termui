/// Toggles `hooks.user_defines.termui_audio.skip_native_build: true` in the
/// workspace root `pubspec.yaml` for Flutter-only CI lanes where `CliAudioEngine`
/// and `libtermui_soloud` are never loaded.
///
/// Uses explicit comment markers so `--disable` restores `pubspec.yaml` cleanly
/// without altering unrelated formatting.
library;

import 'dart:io';

/// Opening marker written around the ephemeral CI `hooks:` block.
const String skipBlockBeginMarker = '# BEGIN_CI_SKIP_TERMUI_AUDIO_NATIVE';

/// Closing marker written around the ephemeral CI `hooks:` block.
const String skipBlockEndMarker = '# END_CI_SKIP_TERMUI_AUDIO_NATIVE';

const String _skipBlock =
    '''
$skipBlockBeginMarker
hooks:
  user_defines:
    termui_audio:
      skip_native_build: true
$skipBlockEndMarker''';

final RegExp _markedBlockPattern = RegExp(
  r'\r?\n?'
  '${RegExp.escape(skipBlockBeginMarker)}'
  r'[\s\S]*?'
  '${RegExp.escape(skipBlockEndMarker)}'
  r'\r?\n?',
);

/// Applies or removes the ephemeral `skip_native_build` block in [pubspecFile].
void setSkipTermuiAudioNative(File pubspecFile, {required bool enable}) {
  final current = pubspecFile.readAsStringSync();
  final updated = transformPubspecSkipNative(current, enable: enable);
  if (updated != current) {
    pubspecFile.writeAsStringSync(updated);
  }
}

/// Returns [pubspecSource] with the marked `skip_native_build` block added or
/// removed idempotently.
String transformPubspecSkipNative(
  String pubspecSource, {
  required bool enable,
}) {
  final lineEnding = pubspecSource.contains('\r\n') ? '\r\n' : '\n';
  final stripped = pubspecSource.replaceAll(_markedBlockPattern, '');
  if (!enable) {
    if (stripped.isEmpty || stripped.endsWith('\n')) return stripped;
    return '$stripped$lineEnding';
  }
  final normalizedBase = stripped.trimRight();
  final block = _skipBlock.replaceAll('\n', lineEnding);
  return '$normalizedBase$lineEnding$lineEnding$block$lineEnding';
}

/// CLI entrypoint: pass `--enable` or `--disable` (and optional `--pubspec=<path>`).
void main(List<String> args) {
  bool? enable;
  var pubspecPath = 'pubspec.yaml';
  for (final arg in args) {
    if (arg == '--enable') {
      enable = true;
    } else if (arg == '--disable') {
      enable = false;
    } else if (arg.startsWith('--pubspec=')) {
      pubspecPath = arg.substring('--pubspec='.length);
    } else {
      stderr.writeln(
        'Usage: dart run tool/ci_skip_termui_audio_native.dart '
        '--enable|--disable [--pubspec=<path>]',
      );
      exitCode = 64;
      return;
    }
  }
  if (enable == null) {
    stderr.writeln('Missing required flag: --enable or --disable.');
    exitCode = 64;
    return;
  }
  final file = File(pubspecPath);
  if (!file.existsSync()) {
    stderr.writeln('pubspec.yaml not found at ${file.path}.');
    exitCode = 66;
    return;
  }
  setSkipTermuiAudioNative(file, enable: enable);
}
