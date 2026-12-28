# termui_audio_flutter

Flutter Desktop, Mobile, and Web SoLoud backend for `termui_audio`, powered by `flutter_soloud` (`^5.6.1`).

## Usage

Instantiate and initialize `FlutterAudioEngine` and pass it to your `termui` application or audio controller:

```dart
import 'package:flutter/widgets.dart';
import 'package:termui_audio_flutter/termui_audio_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  final audioEngine = FlutterAudioEngine();
  await audioEngine.init();

  final buffer = await audioEngine.loadFile('assets/sfx/click.wav');
  audioEngine.play(buffer);
}
```

## Web Setup

For Flutter Web apps using `termui_audio_flutter`, include the `flutter_soloud` 5.x loader script in `web/index.html`:

```html
<script src="assets/packages/flutter_soloud/web/init_soloud.js" defer></script>
```

## Skipping `termui_audio` CMake in Flutter Debug Builds (Optional)

In Flutter release and profile builds, `termui_audio/hook/link.dart` automatically omits `termui_soloud` when `CliAudioEngine` is unreachable. In debug builds, `termui_soloud` coexists cleanly alongside `flutter_soloud` with no filename or symbol collisions.

If your Flutter app never uses `CliAudioEngine` and you want instant zero-CMake debug builds, add this to your app's root `pubspec.yaml`:

```yaml
hooks:
  user_defines:
    termui_audio:
      skip_native_build: true
```

In a Dart pub workspace, `hooks.user_defines` is read only from the workspace root `pubspec.yaml`; avoid enabling `skip_native_build: true` in a shared monorepo root that also runs pure-Dart `termui_audio` tests.
