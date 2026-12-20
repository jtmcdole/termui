import 'package:material_ui/material_ui.dart';

import '../file_drop_bridge.dart';
import '../workspace/fterm_workspace_controller.dart';
import 'fterm_overlays.dart';
import 'settings/settings_primitives.dart' show BlenderButton;
import 'thanks_catalog.dart';

/// Modal overlay recognizing contributors and helpers who shaped `fterm`.
final class FtermThanksOverlay extends StatelessWidget {
  /// Backing workspace controller.
  final FtermWorkspaceController workspace;

  /// Active overlay theme palette.
  final FtermOverlayPalette palette;

  /// External URL launcher invoked when a contributor card is clicked.
  final UrlOpener onOpenUrl;

  /// Contributor list displayed in the overlay (defaults to
  /// [thanksContributors]).
  final List<ThanksContributor> contributors;

  /// Creates an [FtermThanksOverlay].
  const FtermThanksOverlay({
    super.key,
    required this.workspace,
    required this.palette,
    this.onOpenUrl = openExternalUrl,
    this.contributors = thanksContributors,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          buildFtermOverlayHeader(
            title: 'Thanks & Contributors',
            palette: p,
            onClose: workspace.dismissOverlay,
          ),
          const SizedBox(height: 6),
          Text(
            'Thank you to everyone who has helped test, shape, and improve '
            'fterm and termui.',
            style: TextStyle(color: p.muted, fontSize: 11),
          ),
          const SizedBox(height: 14),
          Flexible(
            child: SingleChildScrollView(
              child: LayoutBuilder(
                builder: (context, constraints) =>
                    _buildContributorGrid(constraints.maxWidth),
              ),
            ),
          ),
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              BlenderButton(
                buttonKey: const ValueKey('thanks-back-to-about'),
                label: 'Back to About',
                icon: Icons.arrow_back,
                palette: p,
                onPressed: () => workspace.setOverlay(FtermOverlay.about),
              ),
              BlenderButton(
                buttonKey: const ValueKey('thanks-done'),
                label: 'Done',
                variant: .primary,
                palette: p,
                onPressed: workspace.dismissOverlay,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildContributorGrid(double maxWidth) {
    const spacing = 10.0;
    final twoColumns = maxWidth >= 420 && contributors.length > 1;
    final cardWidth = twoColumns ? (maxWidth - spacing) / 2 : maxWidth;
    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      children: [
        for (final contributor in contributors)
          SizedBox(
            width: cardWidth,
            child: _ThanksContributorCard(
              contributor: contributor,
              palette: palette,
              onOpenUrl: onOpenUrl,
            ),
          ),
      ],
    );
  }
}

final class _ThanksContributorCard extends StatelessWidget {
  final ThanksContributor contributor;
  final FtermOverlayPalette palette;
  final UrlOpener onOpenUrl;

  const _ThanksContributorCard({
    required this.contributor,
    required this.palette,
    required this.onOpenUrl,
  });

  @override
  Widget build(BuildContext context) {
    final p = palette;
    final profileUrl = contributor.profileUrl;
    final title = contributor.displayName ?? '@${contributor.githubHandle}';
    final showSubtitleHandle = contributor.displayName != null;
    final note = contributor.note?.trim();

    return Semantics(
      link: true,
      label: profileUrl.toString(),
      child: Material(
        color: p.surfaceAlt,
        borderRadius: BorderRadius.circular(6),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: ValueKey('thanks-contributor-${contributor.githubHandle}'),
          onTap: () => onOpenUrl(profileUrl),
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: p.border),
            ),
            child: Row(
              children: [
                _ContributorAvatar(contributor: contributor, palette: p),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: p.foreground,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      if (showSubtitleHandle)
                        Text(
                          '@${contributor.githubHandle}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.accent, fontSize: 10.5),
                        ),
                      if (note != null && note.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          note,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: p.muted, fontSize: 10.5),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 6),
                Icon(Icons.open_in_new, size: 13, color: p.muted),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

final class _ContributorAvatar extends StatelessWidget {
  final ThanksContributor contributor;
  final FtermOverlayPalette palette;

  const _ContributorAvatar({required this.contributor, required this.palette});

  @override
  Widget build(BuildContext context) {
    final asset = contributor.avatarAsset;
    final fallback = _buildMonogram();
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: palette.border),
      ),
      child: ClipOval(
        child: asset != null
            ? Image.asset(
                asset,
                width: 36,
                height: 36,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }

  Widget _buildMonogram() => ColoredBox(
    color: palette.accent.withValues(alpha: 0.18),
    child: Center(
      child: Text(
        contributor.initials,
        style: TextStyle(
          color: palette.accent,
          fontSize: 12,
          fontWeight: FontWeight.w700,
        ),
      ),
    ),
  );
}
