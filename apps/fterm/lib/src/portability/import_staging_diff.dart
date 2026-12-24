import 'dart:convert';
import 'dart:typed_data';

import 'package:diff_match_patch/diff_match_patch.dart';
import 'package:fs_shim/fs_memory.dart';

import '../safe_filename.dart';
import 'bundle_zip_codec.dart';
import 'portability_models.dart';

/// Pure-Dart in-memory settings-folder staging workspace backed by `fs_shim`
/// ([newFileSystemMemory]) and Google's `diff_match_patch`.
///
/// Loads strictly the settings-folder files affected by an import into
/// `/settings/current/` and the proposed bundle outputs into
/// `/settings/incoming/`, computing selectable per-chunk patches without
/// touching the host filesystem until the user confirms commit.
final class SettingsFolderStagingFs {
  final FileSystem _fs;

  /// Creates a fresh isolated `fs_shim` memory filesystem for one import
  /// preview session.
  SettingsFolderStagingFs() : _fs = newFileSystemMemory();

  /// Stores a current settings-folder file at `/settings/current/<relPath>`.
  Future<void> writeCurrentBytes(String relPath, Uint8List bytes) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/current/$safe');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  /// Stores an incoming bundle file at `/settings/incoming/<relPath>`.
  Future<void> writeIncomingBytes(String relPath, Uint8List bytes) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/incoming/$safe');
    await file.parent.create(recursive: true);
    await file.writeAsBytes(bytes);
  }

  /// Reads bytes from `/settings/current/<relPath>`, or `null` if absent.
  Future<Uint8List?> readCurrentBytes(String relPath) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/current/$safe');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// Reads bytes from `/settings/incoming/<relPath>`, or `null` if absent.
  Future<Uint8List?> readIncomingBytes(String relPath) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/incoming/$safe');
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  /// Writes final resolved content into `/settings/staged/<relPath>` after
  /// applying the user's selected chunks, ready for commit.
  Future<void> writeStagedText(String relPath, String text) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/staged/$safe');
    await file.parent.create(recursive: true);
    await file.writeAsString(text);
  }

  /// Reads resolved UTF-8 text from `/settings/staged/<relPath>`, or `null`.
  Future<String?> readStagedText(String relPath) async {
    final safe = normalizeSafeBundlePath(relPath);
    final file = _fs.file('/settings/staged/$safe');
    if (!await file.exists()) return null;
    return file.readAsString();
  }

  /// Builds a [StagedFileDiff] comparing `/settings/current/<relPath>` against
  /// `/settings/incoming/<relPath>` using `diff_match_patch` for text files.
  Future<StagedFileDiff> buildFileDiff({
    required String relPath,
    required StagedFileCategory category,
    required bool isBinary,
    String? existingDiskName,
    String? suffixedCollisionName,
    bool isCollision = false,
  }) async {
    final currentBytes = await readCurrentBytes(relPath);
    final incomingBytes = await readIncomingBytes(relPath);
    if (incomingBytes == null) {
      throw StateError('Incoming staged file missing for "$relPath".');
    }

    final currentSha = currentBytes != null ? sha256HexOf(currentBytes) : null;
    final incomingSha = sha256HexOf(incomingBytes);
    final changeKind = _classifyChange(
      currentSha: currentSha,
      incomingSha: incomingSha,
      isCollision: isCollision,
    );
    final defaultRes = switch (changeKind) {
      .unchanged => FileConflictResolution.skip,
      .collision => FileConflictResolution.keepBoth,
      .added || .modified => FileConflictResolution.overwrite,
    };

    if (isBinary) {
      return StagedFileDiff(
        path: relPath,
        category: category,
        changeKind: changeKind,
        isBinary: true,
        existingDiskName: existingDiskName,
        suffixedCollisionName: suffixedCollisionName,
        currentSha256: currentSha,
        incomingSha256: incomingSha,
        defaultResolution: defaultRes,
      );
    }

    final currentText = currentBytes != null
        ? utf8.decode(currentBytes, allowMalformed: true)
        : null;
    final incomingText = utf8.decode(incomingBytes, allowMalformed: true);
    final chunks = changeKind == .unchanged
        ? const <StagedDiffChunk>[]
        : computeDiffChunks(currentText ?? '', incomingText);

    return StagedFileDiff(
      path: relPath,
      category: category,
      changeKind: changeKind,
      isBinary: false,
      existingDiskName: existingDiskName,
      suffixedCollisionName: suffixedCollisionName,
      currentSha256: currentSha,
      incomingSha256: incomingSha,
      currentText: currentText,
      incomingText: incomingText,
      chunks: chunks,
      defaultResolution: defaultRes,
    );
  }
}

/// Computes discrete, individually toggleable [StagedDiffChunk] hunks between
/// [currentText] and [incomingText] using Google's `diff_match_patch`.
List<StagedDiffChunk> computeDiffChunks(
  String currentText,
  String incomingText,
) {
  if (currentText == incomingText) return const <StagedDiffChunk>[];
  final rawDiffs = diff(currentText, incomingText);
  cleanupSemantic(rawDiffs);
  final patches = patchMake(currentText, b: rawDiffs);
  return <StagedDiffChunk>[
    for (var i = 0; i < patches.length; i++) _chunkFromPatch(i, patches[i]),
  ];
}

/// Reconstructs the merged text after applying only the chunks in [chunks]
/// whose index appears in [selectedIndices] onto [currentText].
///
/// - When [selectedIndices] is empty, returns [currentText] unchanged.
/// - When every chunk is selected, returns [incomingText] verbatim.
/// - Otherwise applies the selected `diff_match_patch` patches cleanly.
String applySelectedDiffChunks({
  required String currentText,
  required String incomingText,
  required List<StagedDiffChunk> chunks,
  required Set<int> selectedIndices,
}) {
  if (chunks.isEmpty || selectedIndices.isEmpty) return currentText;
  if (selectedIndices.length >= chunks.length &&
      chunks.every((chunk) => selectedIndices.contains(chunk.index))) {
    return incomingText;
  }
  final patches = <Patch>[
    for (final chunk in chunks)
      if (selectedIndices.contains(chunk.index))
        ...patchFromText(chunk.patchText),
  ];
  if (patches.isEmpty) return currentText;
  final applied = patchApply(patches, currentText);
  return applied[0] as String;
}

StagedChangeKind _classifyChange({
  required String? currentSha,
  required String incomingSha,
  required bool isCollision,
}) {
  if (currentSha == null) return .added;
  if (currentSha == incomingSha) return .unchanged;
  return isCollision ? .collision : .modified;
}

StagedDiffChunk _chunkFromPatch(int index, Patch patch) {
  final start1 = patch.start1 + 1;
  final start2 = patch.start2 + 1;
  final header = '@@ -$start1,${patch.length1} +$start2,${patch.length2} @@';
  final segments = <StagedDiffSegment>[
    for (final d in patch.diffs)
      StagedDiffSegment(
        op: switch (d.operation) {
          DIFF_DELETE => .delete,
          DIFF_INSERT => .insert,
          _ => .equal,
        },
        text: d.text,
      ),
  ];
  return StagedDiffChunk(
    index: index,
    header: header,
    patchText: patchToText(<Patch>[patch]),
    segments: segments,
  );
}
