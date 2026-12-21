import 'dart:typed_data';

import 'kitty_medium.dart';

export 'kitty_medium.dart';

/// Returns whether the current platform supports reading Kitty medium [medium]
/// (`'t'` temp file, `'s'` POSIX shared memory, or `'f'` regular file).
bool platformSupportsKittyMedium(String medium) => false;

/// Reads (and optionally unlinks for `t=t`/`t=s`) a local Kitty medium payload
/// on `dart:io` platforms. Always returns [KittyMediumReadUnsupported] on Web.
KittyMediumReadResult readPlatformKittyMedium(
  String medium,
  Uint8List encodedPathBytes, {
  required int maxBytes,
  int offset = 0,
  int? size,
  bool unlink = true,
  bool Function(Uint8List bytes)? shouldUnlink,
}) => const KittyMediumReadUnsupported();

/// Asynchronously reads (and optionally unlinks/inflates/normalizes) a local
/// Kitty medium payload off the UI isolate on `dart:io` platforms. Always
/// returns [KittyMediumReadUnsupported] on Web.
///
/// [format] must be `24` (RGB24, expanded to RGBA32) or `32` (RGBA32).
Future<KittyMediumReadResult> readPlatformKittyMediumAsync(
  String medium,
  Uint8List encodedPathBytes, {
  required int maxBytes,
  int offset = 0,
  int? size,
  bool unlink = true,
  bool compressed = false,
  int format = 32,
  int expectedWidth = 0,
  int expectedHeight = 0,
  bool Function()? isStillNeeded,
  bool Function()? isAllowed,
  Object? claimKey,
  int? preopenedFd,
}) async => const KittyMediumReadUnsupported();

/// Atomically claims and cancels a queued async read identified by [claimKey]
/// without scheduling a deferred unlink. Always returns unclaimed on Web.
({bool claimed, int? preopenedFd}) claimQueuedPlatformKittyMediumRead(
  Object claimKey,
) => (claimed: false, preopenedFd: null);

/// Shuts down the shared background Kitty media worker immediately if idle.
/// No-op on non-`dart:io` platforms.
void shutdownKittyMediaWorker() {}

/// No-op stub returning [PreopenedKittyShmSkipped] on non-`dart:io` platforms.
PreopenedKittyShmResult openAndUnlinkPlatformKittyShm(
  Uint8List encodedPathBytes, {
  required int maxBytes,
  int offset = 0,
  int? size,
  int minBytes = 0,
}) => const PreopenedKittyShmSkipped();

/// Unsupported stub on non-`dart:io` platforms.
KittyMediumReadResult readPreopenedPlatformKittyShm(
  int fd, {
  required int maxBytes,
  int offset = 0,
  int? size,
}) => const KittyMediumReadUnsupported();

/// No-op stub on non-`dart:io` platforms.
void closePreopenedPlatformKittyShm(int fd) {}
