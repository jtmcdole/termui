import 'dart:io';
import 'dart:typed_data';

import 'package:termui_cast_protocol/termui_cast_protocol.dart';
import 'package:termui_cast_protocol/termui_cast_protocol_io.dart';
import 'package:yaml/yaml.dart';

/// Async file text reader seam for hermetic tokens file loading.
typedef TokensFileReader = Future<String> Function(String path);

Future<String> _defaultTokensFileReader(String path) =>
    File(path).readAsString();

/// Strictly typed YAML parser for `--tokens-file` peer authentication configs.
///
/// Expects a YAML mapping with optional `casters:` and `clients:` maps of
/// `label: secret` entries, where each `secret` is either a plaintext bearer
/// string or a `sha256:<64-hex>` digest.
abstract final class TokensFileParser {
  /// Parses [yamlContent] into an immutable [TokenAuthenticator].
  ///
  /// Empty `casters: {}` / `clients: {}` sections, bare empty sections (e.g.
  /// `casters:` with only comments), or omitted sections map to
  /// [DenyAllRolePolicy] so removals fail closed, while explicit `null` values
  /// (e.g. `casters: null`) throw [FormatException]. When
  /// [trustProxyClientAuth] is `true`, any `clients:` section in [yamlContent]
  /// is rejected with a [FormatException] and `CastRole.client` is assigned
  /// [UnrestrictedRolePolicy].
  static TokenAuthenticator parse(
    String yamlContent, {
    required bool trustProxyClientAuth,
  }) {
    final root = _loadYamlRootMap(yamlContent);
    final sections = <String, YamlNode>{};
    for (final entry in root.nodes.entries) {
      final key = _extractStringKey(entry.key, context: 'top-level');
      if (key != 'casters' && key != 'clients') {
        throw FormatException(
          'Unknown top-level key "$key" in tokens file; '
          'expected "casters" and/or "clients".',
        );
      }
      if (key == 'clients' && trustProxyClientAuth) {
        throw const FormatException(
          'Tokens file cannot define a clients: section when '
          '--trust-proxy-client-auth is enabled.',
        );
      }
      if (sections.containsKey(key)) {
        throw FormatException('Duplicate top-level key "$key" in tokens file.');
      }
      sections[key] = entry.value;
    }

    final casterPolicy = _parseRoleSection(
      sections['casters'],
      sectionName: 'casters',
    );
    final clientPolicy = trustProxyClientAuth
        ? const UnrestrictedRolePolicy()
        : _parseRoleSection(sections['clients'], sectionName: 'clients');

    return TokenAuthenticator.fromPolicies(
      casterPolicy: casterPolicy,
      clientPolicy: clientPolicy,
    );
  }

  static YamlMap _loadYamlRootMap(String yamlContent) {
    final YamlNode root;
    try {
      root = loadYamlNode(yamlContent);
    } on YamlException catch (e) {
      final line = e.span?.start.line;
      final location = line == null ? '' : ' at line ${line + 1}';
      throw FormatException('Invalid YAML syntax in tokens file$location.');
    }
    if (root is! YamlMap) {
      throw const FormatException(
        'Tokens file must contain a YAML mapping with casters and/or clients sections.',
      );
    }
    return root;
  }

  /// Reads [path] asynchronously (expanding leading `~/`) and parses it.
  static Future<TokenAuthenticator> parseFile(
    String path, {
    required bool trustProxyClientAuth,
    TokensFileReader? readFile,
    Map<String, String>? environment,
    String? operatingSystem,
  }) async {
    final resolvedPath = expandHomePath(
      path,
      environment: environment,
      operatingSystem: operatingSystem,
    );
    final reader = readFile ?? _defaultTokensFileReader;
    final contents = await reader(resolvedPath);
    return parse(contents, trustProxyClientAuth: trustProxyClientAuth);
  }

  static TokenRolePolicy _parseRoleSection(
    YamlNode? sectionNode, {
    required String sectionName,
  }) {
    if (sectionNode == null) {
      return const DenyAllRolePolicy();
    }
    if (sectionNode is YamlScalar &&
        sectionNode.value == null &&
        sectionNode.span.text.isEmpty) {
      return const DenyAllRolePolicy();
    }
    if (sectionNode is! YamlMap) {
      throw FormatException(
        'Expected "$sectionName" section in tokens file to be a YAML map.',
      );
    }
    if (sectionNode.nodes.isEmpty) {
      return const DenyAllRolePolicy();
    }

    final digestsByLabel = <String, Uint8List>{};
    for (final entry in sectionNode.nodes.entries) {
      final label = _extractStringKey(entry.key, context: '$sectionName label');
      if (digestsByLabel.containsKey(label)) {
        throw FormatException(
          'Duplicate label "$label" in "$sectionName" section.',
        );
      }
      final rawSecret = _extractStringScalar(
        entry.value,
        context: '$sectionName["$label"]',
      );
      digestsByLabel[label] = TokenAuthenticator.parseDigestOrPlaintext(
        rawSecret,
      );
    }
    return AllowDigestsRolePolicy(digestsByLabel);
  }

  static String _extractStringKey(
    Object? rawKeyNode, {
    required String context,
  }) {
    if (rawKeyNode is! YamlScalar) {
      throw FormatException(
        'Expected a non-empty string $context key in tokens file.',
      );
    }
    final Object? value = rawKeyNode.value;
    if (value is! String || value.trim().isEmpty) {
      throw FormatException(
        'Expected a non-empty string $context key in tokens file.',
      );
    }
    return value.trim();
  }

  static String _extractStringScalar(
    YamlNode valueNode, {
    required String context,
  }) {
    if (valueNode is! YamlScalar) {
      throw FormatException(
        'Expected a string token secret for $context in tokens file.',
      );
    }
    final Object? value = valueNode.value;
    if (value is! String) {
      throw FormatException(
        'Expected a string token secret for $context in tokens file.',
      );
    }
    return value;
  }
}

/// Checks POSIX permissions on [path] and returns a warning string if group or
/// other permission bits (`mode & 0x3F != 0`, i.e. octal `0077`) are set, or
/// `null` otherwise.
String? checkTokensFilePermissions(
  String path, {
  Map<String, String>? environment,
  String? operatingSystem,
}) {
  final isWindows = (operatingSystem ?? Platform.operatingSystem) == 'windows';
  if (isWindows) return null;
  final resolvedPath = expandHomePath(
    path,
    environment: environment,
    operatingSystem: operatingSystem,
  );
  final stat = File(resolvedPath).statSync();
  if (stat.type == FileSystemEntityType.notFound) return null;
  if ((stat.mode & 0x3F) == 0) return null;
  final octalMode = (stat.mode & 0x1FF).toRadixString(8).padLeft(3, '0');
  return 'Tokens file "$resolvedPath" has permissive POSIX mode $octalMode '
      '(group/other accessible); recommend running chmod 600 "$resolvedPath".';
}
