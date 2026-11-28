import 'package:material_ui/material_ui.dart';

import '../about/fterm_svg_baker.dart';
import 'fterm_about_overlay.dart';

/// Full-window startup splash displaying the `fterm` vector logo and version
/// badge while desktop settings load and window bounds restore.
final class FtermSplashScreen extends StatelessWidget {
  /// Synchronous vector logo geometry derived from `web/favicon.svg`.
  final FtermLogoScene scene;

  /// Application version string rendered inside the logo badge.
  final String version;

  /// Creates the startup [FtermSplashScreen].
  const FtermSplashScreen({
    super.key,
    required this.scene,
    required this.version,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('fterm-startup-splash'),
      backgroundColor: const Color(0xFF0D1017),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 460),
          child: Column(
            mainAxisSize: .min,
            children: [
              ClipRRect(
                borderRadius: .circular(16),
                child: FtermVersionedLogo(
                  scene: scene,
                  version: version,
                  height: 280,
                ),
              ),
              const SizedBox(height: 16),
              const Text(
                'Restoring workspace…',
                key: ValueKey('fterm-startup-splash-status'),
                style: TextStyle(
                  color: Color(0xFF8C9BB0),
                  fontSize: 12,
                  letterSpacing: 0.3,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
