import 'dart:io';

import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_caster_cli/termui_caster_cli.dart';

Future<void> main(List<String> args) async {
  setProcessName('termui_cast');
  exitCode = await runCasterCli(args);
}
