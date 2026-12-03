import 'package:code_assets/code_assets.dart';
import 'package:hooks/hooks.dart';
import 'package:record_use/record_use.dart';

const _cliAudioEngine = Class(
  'CliAudioEngine',
  Library('package:termui_audio/src/impl/cli/cli_audio_engine.dart'),
);

/// Native asset link hook for `termui_audio`.
///
/// NOTE (Design Trade-off — Option B vs. splitting `termui_audio_interface`):
/// `termui_audio` intentionally keeps both the pure-Dart audio interface and
/// the native CLI `soloud_cli` backend in a single publishable package to avoid
/// releasing and versioning a separate `termui_audio_interface` package.
///
/// Because `termui_audio_flutter` depends on `termui_audio` for the shared API
/// types while shipping its own `flutter_soloud` engine, `hook/build.dart`
/// still compiles `soloud_cli` during build/test/debug runs, and this link hook
/// drops `soloud_cli` (and its Xiph libraries) from AOT/release bundles
/// whenever `CliAudioEngine` is unreachable according to `@RecordUse()`.
///
/// Forwards `soloud_cli` and its Xiph code assets to the app bundle only when
/// `CliAudioEngine` is recorded as used (or when recordings are unavailable,
/// failing safe for toolchains without `record_use`).
void linkCliAudioAssets(LinkInput input, LinkOutputBuilder output) {
  final uses = input.recordedUses;
  if (uses == null || (uses.instances[_cliAudioEngine]?.isNotEmpty ?? false)) {
    output.assets.code.addAll(input.assets.code);
  }
}

/// Entry point for Dart's native asset link hook.
Future<void> main(List<String> args) => link(args, (input, output) async {
  linkCliAudioAssets(input, output);
});
