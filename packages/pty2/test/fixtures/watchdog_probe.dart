import 'dart:io';

Future<void> main(List<String> args) async {
  final preReadyMs = args.isNotEmpty ? int.parse(args[0]) : 0;
  final postReadyMs = args.length > 1 ? int.parse(args[1]) : 0;

  if (preReadyMs > 0) {
    await Future<void>.delayed(Duration(milliseconds: preReadyMs));
  }
  stdout.writeln('DRIVER_READY');
  await stdout.flush();

  if (postReadyMs > 0) {
    await Future<void>.delayed(Duration(milliseconds: postReadyMs));
  }
  stdout.writeln('PROBE_DONE');
  await stdout.flush();
}
