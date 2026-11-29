import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  try {
    stdin.echoMode = false;
    stdin.lineMode = false;
  } on StdinException {
    // Non-TTY fallback.
  }
  stdout.writeln('READY');
  await stdout.flush();

  final buf = StringBuffer();
  await for (final chunk in stdin) {
    buf.write(utf8.decode(chunk, allowMalformed: true));
    if (buf.toString().contains('FIN')) break;
  }
  final received = buf.toString();
  final tokens = RegExp(
    r'T\d+',
  ).allMatches(received).map((m) => m.group(0)!).toList();
  var ordered = tokens.length == 200;
  for (var i = 0; ordered && i < 200; i++) {
    if (tokens[i] != 'T$i') ordered = false;
  }
  stdout.writeln('ORDERED:$ordered:${tokens.length}');
  await stdout.flush();
}
