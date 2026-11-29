import 'dart:io';

Future<void> main() async {
  stdout.writeln('SLEEPING');
  await stdout.flush();
  await Future<void>.delayed(const Duration(seconds: 30));
}
