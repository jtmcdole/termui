import 'dart:io';

import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:termui_cast_server/termui_cast_server.dart';

Future<void> main(List<String> args) async {
  setProcessName('termui_cast_server');
  exitCode = await runServerCli(args);
}
