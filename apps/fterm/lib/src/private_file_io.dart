import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

/// Injectable process runner for executing `chmod` or `icacls` in tests.
typedef PrivateFileProcessRunner = Future<ProcessResult> Function(
  String executable,
  List<String> arguments,
);

int _privateTempFileCounter = 0;

/// Ensures [directory] exists, is not a symlink, and has private permissions:
/// POSIX `0700` on macOS/Linux or user-only `(OI)(CI)F` ACLs on Windows.
///
/// Throws [FileSystemException] when [directory] is a symlink, a non-directory,
/// or when `chmod 0700` fails on POSIX.
Future<void> ensurePrivateDirectoryIo(
  Directory directory, {
  Map<String, String>? environment,
  bool? isWindows,
  PrivateFileProcessRunner? processRunner,
}) async {
  final dirType = await FileSystemEntity.type(
    directory.path,
    followLinks: false,
  );
  if (dirType == .link) {
    throw FileSystemException(
      'Refusing to use symlinked private directory',
      directory.path,
    );
  }
  final windows = isWindows ?? Platform.isWindows;
  final runner = processRunner ?? Process.run;
  if (dirType == .notFound) {
    await directory.create(recursive: true);
    if (windows) {
      await restrictWindowsAclIo(
        directory.path,
        isDirectory: true,
        environment: environment,
        processRunner: runner,
      );
    } else if (!Platform.isWindows || processRunner != null) {
      await _chmodStrictIo(directory.path, '0700', processRunner: runner);
    }
    return;
  }
  if (dirType != .directory) {
    throw FileSystemException(
      'Private directory path exists and is not a directory',
      directory.path,
    );
  }
  if (!windows &&
      (!Platform.isWindows || processRunner != null) &&
      ((await directory.stat()).mode & 0x1FF) != 0x1C0) {
    await _chmodStrictIo(directory.path, '0700', processRunner: runner);
  }
}

/// Restricts Windows ACLs on [path] to the current user (`$DOMAIN\$USER` or
/// `$USER`), applying directory-only `(OI)(CI)F` flags when [isDirectory] is
/// `true` and file-only `F` flags when [isDirectory] is `false`.
///
/// Best-effort: silently returns when `USERNAME` is unset or `icacls` is
/// unavailable on `PATH`.
Future<void> restrictWindowsAclIo(
  String path, {
  required bool isDirectory,
  Map<String, String>? environment,
  PrivateFileProcessRunner? processRunner,
}) async {
  final env = environment ?? Platform.environment;
  final user = env['USERNAME']?.trim();
  if (user == null || user.isEmpty) return;
  final domain = env['USERDOMAIN']?.trim();
  final principal = (domain != null && domain.isNotEmpty)
      ? '$domain\\$user'
      : user;
  final grantArg = isDirectory ? '$principal:(OI)(CI)F' : '$principal:F';
  final runner = processRunner ?? Process.run;
  try {
    await runner('icacls', <String>[
      path,
      '/inheritance:r',
      '/grant:r',
      grantArg,
    ]);
  } on Exception {
    // Best-effort ACL restriction when icacls is unavailable on PATH.
  }
}

/// Atomically writes [bytes] to [target] via an exclusive sibling temp file.
///
/// Rejects symlinks on [target], its parent directory, and temp files.
/// When [secureParentDirectory] is `true`, calls [ensurePrivateDirectoryIo] on
/// `target.parent`; keep it `false` when writing into shared user folders such
/// as `Downloads` so parent ACLs are never modified.
/// When [restrictPermissions] is `true`, applies POSIX `0600` or Windows
/// file-only `icacls` ACLs to the temp file before renaming it into place.
Future<void> writePrivateFileAtomicallyIo(
  File target,
  Uint8List bytes, {
  required bool restrictPermissions,
  bool secureParentDirectory = false,
  Map<String, String>? environment,
  bool? isWindows,
  PrivateFileProcessRunner? processRunner,
}) async {
  final parent = target.parent;
  if (secureParentDirectory) {
    await ensurePrivateDirectoryIo(
      parent,
      environment: environment,
      isWindows: isWindows,
      processRunner: processRunner,
    );
  } else {
    if (!await parent.exists()) {
      await parent.create(recursive: true);
    }
  }
  if (await _isSymlinkIo(target.path)) {
    throw FileSystemException(
      'Refusing to overwrite symlinked file',
      target.path,
    );
  }
  final tempFile = await _createExclusiveTempFileIo(
    target,
    restrictPermissions: restrictPermissions,
    environment: environment,
    isWindows: isWindows,
    processRunner: processRunner,
  );
  try {
    await tempFile.writeAsBytes(bytes, flush: true);
    if (await _isSymlinkIo(target.path)) {
      throw FileSystemException(
        'Refusing to overwrite symlinked file',
        target.path,
      );
    }
    await tempFile.rename(target.path);
  } catch (_) {
    await _deleteQuietlyIo(tempFile);
    rethrow;
  }
}

Future<File> _createExclusiveTempFileIo(
  File target, {
  required bool restrictPermissions,
  Map<String, String>? environment,
  bool? isWindows,
  PrivateFileProcessRunner? processRunner,
}) async {
  final parentPath = target.parent.path;
  final prefix = '.${p.basename(target.path)}.tmp.$pid';
  final windows = isWindows ?? Platform.isWindows;
  final runner = processRunner ?? Process.run;
  while (true) {
    final id = ++_privateTempFileCounter;
    final candidate = File(p.join(parentPath, '$prefix.$id'));
    if (await _isSymlinkIo(candidate.path)) {
      throw FileSystemException(
        'Refusing to write symlinked temp file',
        candidate.path,
      );
    }
    try {
      await candidate.create(exclusive: true);
    } on PathExistsException {
      continue;
    }
    if (restrictPermissions) {
      try {
        if (windows) {
          await restrictWindowsAclIo(
            candidate.path,
            isDirectory: false,
            environment: environment,
            processRunner: runner,
          );
        } else if (!Platform.isWindows || processRunner != null) {
          await _chmodStrictIo(candidate.path, '0600', processRunner: runner);
        }
      } catch (_) {
        await _deleteQuietlyIo(candidate);
        rethrow;
      }
    }
    return candidate;
  }
}

Future<void> _chmodStrictIo(
  String path,
  String mode, {
  required PrivateFileProcessRunner processRunner,
}) async {
  final result = await processRunner('chmod', <String>[mode, path]);
  if (result.exitCode != 0) {
    throw FileSystemException('chmod $mode failed (${result.stderr})', path);
  }
}

Future<bool> _isSymlinkIo(String path) async =>
    await FileSystemEntity.type(path, followLinks: false) == .link;

Future<void> _deleteQuietlyIo(File target) async {
  try {
    if (await FileSystemEntity.type(target.path, followLinks: false) !=
        .notFound) {
      await target.delete();
    }
  } on Exception {
    // Best-effort cleanup of abandoned temp file.
  }
}
