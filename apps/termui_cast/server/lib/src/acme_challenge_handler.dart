import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';

/// Serves RFC 8555 ACME HTTP-01 key-authorization files from
/// `<webroot>/.well-known/acme-challenge/<token>`.
final class AcmeChallengeHandler {
  /// Exact HTTP request path prefix for ACME HTTP-01 challenges.
  static const String challengePrefix = '/.well-known/acme-challenge/';

  /// Maximum challenge payload size in bytes (`4 KiB`).
  static const int maxChallengeBytes = 4096;

  static final RegExp _tokenPattern = RegExp(r'^[A-Za-z0-9_-]{1,128}$');

  final String _expandedWebroot;
  final String? _canonicalWebroot;

  /// Creates an ACME HTTP-01 challenge handler rooted at [webrootPath].
  ///
  /// Expands any leading `~/` via [expandHomePath] and canonicalizes the
  /// webroot directory when present. Missing `.well-known/acme-challenge`
  /// subdirectories return `404 Not Found` at request time.
  AcmeChallengeHandler(
    String webrootPath, {
    Map<String, String>? environment,
    String? operatingSystem,
  }) : this._(
         expandHomePath(
           webrootPath,
           environment: environment,
           operatingSystem: operatingSystem,
         ),
       );

  AcmeChallengeHandler._(String expandedWebroot)
    : _expandedWebroot = expandedWebroot,
      _canonicalWebroot = _tryCanonicalizeSync(expandedWebroot);

  static String? _tryCanonicalizeSync(String dirPath) {
    final dir = Directory(dirPath);
    if (!dir.existsSync()) return null;
    try {
      return dir.resolveSymbolicLinksSync();
    } on FileSystemException {
      return null;
    }
  }

  /// Returns `true` when [rawPath] starts with [challengePrefix].
  bool isChallengePath(String rawPath) => rawPath.startsWith(challengePrefix);

  /// Handles an incoming HTTP [request] targeting an ACME HTTP-01 challenge.
  Future<void> handle(HttpRequest request) async {
    final rawPath = request.uri.path;
    if (!isChallengePath(rawPath)) {
      await _closeWithStatus(request.response, HttpStatus.notFound);
      return;
    }
    if (request.method != 'GET' && request.method != 'HEAD') {
      request.response
        ..statusCode = HttpStatus.methodNotAllowed
        ..headers.set(HttpHeaders.allowHeader, 'GET, HEAD');
      await request.response.close();
      return;
    }

    final token = rawPath.substring(challengePrefix.length);
    if (!_tokenPattern.hasMatch(token)) {
      await _closeWithStatus(request.response, HttpStatus.notFound);
      return;
    }

    final bytes = await _readChallengeBytes(token);
    if (bytes == null) {
      await _closeWithStatus(request.response, HttpStatus.notFound);
      return;
    }

    request.response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType('text', 'plain', charset: 'utf-8')
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('x-content-type-options', 'nosniff')
      ..headers.contentLength = bytes.length;
    if (request.method != 'HEAD') {
      request.response.add(bytes);
    }
    await request.response.close();
  }

  Future<Uint8List?> _readChallengeBytes(String token) async {
    try {
      final canonicalWebroot =
          _canonicalWebroot ??
          await Directory(_expandedWebroot).resolveSymbolicLinks();
      final canonicalChallengeDir = await Directory(
        p.join(canonicalWebroot, '.well-known', 'acme-challenge'),
      ).resolveSymbolicLinks();
      if (!p.isWithin(canonicalWebroot, canonicalChallengeDir)) return null;
      if (await FileSystemEntity.type(canonicalChallengeDir) !=
          FileSystemEntityType.directory) {
        return null;
      }

      final canonicalFilePath = await File(
        p.join(canonicalChallengeDir, token),
      ).resolveSymbolicLinks();
      if (!p.isWithin(canonicalChallengeDir, canonicalFilePath)) return null;

      final file = File(canonicalFilePath);
      final stat = await file.stat();
      if (stat.type != FileSystemEntityType.file ||
          stat.size > maxChallengeBytes) {
        return null;
      }

      final builder = BytesBuilder(copy: false);
      await for (final chunk in file.openRead(0, maxChallengeBytes + 1)) {
        builder.add(chunk);
        if (builder.length > maxChallengeBytes) {
          return null;
        }
      }
      return builder.takeBytes();
    } on FileSystemException {
      return null;
    }
  }

  Future<void> _closeWithStatus(HttpResponse response, int statusCode) async {
    response.statusCode = statusCode;
    await response.close();
  }
}
