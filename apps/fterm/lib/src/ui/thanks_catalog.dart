/// Contributor recognized on the `fterm` Thanks & Contributors overlay.
final class ThanksContributor {
  /// GitHub username without a leading `@`.
  final String githubHandle;

  /// Optional human display name shown above `@githubHandle`.
  final String? displayName;

  /// Optional short note describing how this contributor helped.
  final String? note;

  /// Optional bundled Flutter asset path for this contributor's avatar image.
  ///
  /// When `null` or unavailable, the overlay renders a tinted monogram badge
  /// using [initials].
  final String? avatarAsset;

  /// Creates an immutable [ThanksContributor].
  const ThanksContributor({
    required this.githubHandle,
    this.displayName,
    this.note,
    this.avatarAsset,
  });

  /// Canonical GitHub profile URL for [githubHandle].
  Uri get profileUrl => Uri.https('github.com', '/$githubHandle');

  /// One- or two-letter uppercase monogram used when no avatar image is shown.
  String get initials {
    final source = (displayName ?? githubHandle).trim();
    if (source.isEmpty) return '?';
    final parts = source
        .split(RegExp(r'[\s._-]+'))
        .where((part) => part.isNotEmpty)
        .toList();
    if (parts.length >= 2) {
      final first = String.fromCharCode(parts.first.runes.first);
      final last = String.fromCharCode(parts.last.runes.first);
      return '$first$last'.toUpperCase();
    }
    final runes = source.runes.take(2).toList();
    return String.fromCharCodes(runes).toUpperCase();
  }
}

/// Ordered list of contributors featured on the `fterm` Thanks page.
const List<ThanksContributor> thanksContributors = <ThanksContributor>[
  ThanksContributor(
    githubHandle: 'pope',
    displayName: 'K. Adam Christensen',
    avatarAsset: 'assets/thanks/pope.jpg',
  ),
  ThanksContributor(
    githubHandle: 'kevmoo',
    displayName: 'Kevin Moore',
    avatarAsset: 'assets/thanks/kevmoo.jpg',
  ),
];
