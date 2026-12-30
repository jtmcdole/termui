## 0.7.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(termui_audio): static-link Xiph into termui_soloud and upgrade workspace deps (#778).

## 0.6.0

> Note: This release has breaking changes for Flutter Web apps.

 - **BREAKING** **FEAT**(termui_audio_flutter): upgrade `flutter_soloud` to `^5.6.1`, migrating waveform visualization from removed `AudioData` to `SoLoud.instance.audioVisualizationEvents`, replacing deprecated `biquadFilter` with `biquadResonantFilter`, and adopting `deinitAsync()`.
   - **Web migration:** replace `<script src="assets/packages/flutter_soloud/web/libflutter_soloud_plugin.js" defer></script>` and `<script src="assets/packages/flutter_soloud/web/init_module.dart.js" defer></script>` in `web/index.html` with `<script src="assets/packages/flutter_soloud/web/init_soloud.js" defer></script>`.
 - **CHORE**(termui_audio_flutter): require `termui_audio: ^0.10.0` so downstream apps always resolve the collision-free static-Xiph `termui_soloud` build hook; document optional `hooks.user_defines.termui_audio.skip_native_build: true` for zero-CMake Flutter debug builds.

## 0.5.2

 - Update a dependency to the latest release.

## 0.5.1

 - Update a dependency to the latest release.

## 0.5.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**: replace restricted audio assets and fix POSIX CI test races.

## 0.4.1

 - **FIX**(termui_audio_flutter): decode native Ogg Opus and Ogg FLAC clips via BufferStream.

## 0.4.0

> Note: This release has breaking changes.

 - **BREAKING** **FIX**(audio,audio_flutter,pty): harden stream PCM capacity, transport fades, pitch buses, and wave gate.
 - **BREAKING** **FEAT**(termui,audio,audio_flutter,pty): add APC Float32 waveform queries and watchWaveform.
 - **BREAKING** **FEAT**(audio,audio_flutter,pty): add APC mixing buses, 12 DSP filters, and annexed pitch shift.

## 0.3.1

 - Update a dependency to the latest release.

## 0.3.0

> Note: This release has breaking changes.

 - **DOCS**(termui_audio_flutter): replace non-existent TermuiAudioFlutter snippet with FlutterAudioEngine.
 - **BREAKING** **FIX**(termui_flutter,examples): drop deprecated flutter/material.dart for Flutter 3.50.
 - **BREAKING** **FEAT**(termui_audio,termui_audio_flutter): fix dart.library.io guard, add setVoicePan, and add ApcAudioEncoder.

## 0.2.0

> Note: This release has breaking changes.

 - **BREAKING** **FEAT**(audio): split pure-Dart termui_audio and termui_audio_flutter package.

## 0.1.0

 - Initial extraction of the Flutter and Web SoLoud backend from `termui_audio`.
