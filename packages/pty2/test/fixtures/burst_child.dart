import 'dart:convert';
import 'dart:io';

Future<void> main() async {
  try {
    stdin.echoMode = false;
    stdin.lineMode = false;
  } on StdinException {
    // Non-TTY fallback.
  }

  // Emit a START marker plus 128 KiB of APC passthrough sequences BEFORE
  // reading a single byte from stdin. ConPTY forwards APC sequences verbatim
  // (unlike plain scrolling text which gets coalesced to an 80x25 grid),
  // saturating the ConPTY output pipe while the parent awaits ackProcessed.
  final apcPayload = '\x1b_Gi=901,a=q;${'A' * 1000}\x1b\\';
  final burst = StringBuffer('BURST_START\n');
  for (var i = 0; i < 128; i++) {
    burst.write(apcPayload);
  }
  stdout.write(burst.toString());
  await stdout.flush();

  // Now drain stdin until END_MARKER arrives.
  var totalBytes = 0;
  var tail = '';
  await for (final chunk in stdin) {
    totalBytes += chunk.length;
    tail += utf8.decode(chunk, allowMalformed: true);
    if (tail.contains('END_MARKER')) {
      break;
    }
    if (tail.length > 64) {
      tail = tail.substring(tail.length - 64);
    }
  }
  stdout.writeln('CHILD_DONE:$totalBytes');
  await stdout.flush();
}
