import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:termui/termui.dart' show TerminalColorTheme;
import 'package:termui_cast_client_core/termui_cast_client_core.dart';
import 'package:termui_cast_protocol/termui_cast_protocol.dart'
    show BufferFrameCodec, EnvironmentOverrides;
import 'package:termui_flutter/termui_flutter.dart'
    show
        ShaderAnimationMode,
        ShaderBackendKind,
        ShaderFrameBudget,
        kittyGpuCacheMaxBytes,
        kittyGpuCacheMaxImages;

import 'automation/automation_models.dart';
import 'font_loader.dart';
import 'fonts/system_font_models.dart';
import 'input/key_chord.dart';
import 'settings_storage_stub.dart'
    if (dart.library.js_interop) 'settings_storage_web.dart'
    if (dart.library.io) 'settings_storage_io.dart'
    as impl;
import 'themes/theme_catalog_models.dart';
import 'workspace/relay_connection_models.dart';
import 'workspace/split_tree_model.dart';
import 'workspace/tab_color_palette.dart';
import 'workspace/tab_shader_rules.dart';

/// Storage key used to persist [CastWorkspaceSettings] on Web and desktop.
const String castSettingsStorageKey = 'termui_cast.settings.v1';

/// Storage key used to persist `fterm`-specific UI and audio preferences.
const String ftermPreferencesStorageKey = 'fterm.preferences.v1';

/// Storage key used to persist relay connection credentials (`0600` on POSIX,
/// tab-scoped `window.sessionStorage` on Web).
const String ftermRelayCredentialsStorageKey = 'fterm.relay_credentials.v1';

/// Storage key used to persist the `v2` multi-connection relay store (`0600`
/// on POSIX, tab-scoped `window.sessionStorage` on Web).
const String ftermRelayConnectionsStorageKey = 'fterm.relay_connections.v2';

/// Storage key used to persist Web tab and split layout state in
/// `window.sessionStorage` across same-tab reloads (ignored on desktop).
const String ftermWebWorkspaceResumeStorageKey =
    'fterm.web_workspace_resume.v1';

/// Storage key used to persist desktop-only HTTP automation driver settings
/// (`port` and generated `password`) in private desktop storage (`0600` on
/// POSIX, user-only ACLs on Windows; ignored on Web).
const String ftermAutomationConfigStorageKey = 'fterm.automation.v1';

/// Key-value storage seam for persisting `fterm` settings, relay credentials,
/// and Web workspace resume state.
///
/// On Web, preferences use `window.localStorage`, while
/// [ftermRelayCredentialsStorageKey] and [ftermWebWorkspaceResumeStorageKey]
/// route to tab-scoped `window.sessionStorage` (and never persist to
/// `localStorage`). Native desktop uses `${XDG_CONFIG_HOME:-~/.config}/fterm/settings.json`
/// on POSIX (or `%APPDATA%\fterm\settings.json` on Windows), and `flutter test`
/// uses an isolated no-op store.
abstract interface class SettingsStorage {
  /// Reads the raw string stored at [key], or `null` if unset or unavailable.
  String? getItem(String key);

  /// Stores [value] at [key] (ignoring storage quota or privacy-mode errors).
  void setItem(String key, String value);
}

/// Optional [SettingsStorage] extension supporting multi-key coalesced writes,
/// cache invalidation on external reload, and awaiting pending async flushes.
abstract interface class BatchSettingsStorage implements SettingsStorage {
  /// Last filesystem or persistence error encountered during an async write, or
  /// `null` when the latest write succeeded.
  Object? get lastError;

  /// Atomically applies all key/value [entries] in one persistence write.
  void setItems(Map<String, String> entries);

  /// Clears any in-memory cached entries so subsequent reads reload from backing store.
  void invalidateCache();

  /// Awaits completion of any in-flight asynchronous disk persistence.
  Future<void> flush();
}

/// Default platform [SettingsStorage] (preferences in `window.localStorage` and
/// relay credentials / layout resume in `window.sessionStorage` on Web;
/// `${XDG_CONFIG_HOME:-~/.config}/fterm/settings.json` on POSIX or
/// `%APPDATA%\fterm\settings.json` on Windows).
SettingsStorage get defaultSettingsStorage => impl.platformSettingsStorage;

/// Cadence for checking GitHub `fterm-v*` releases on desktop builds.
enum UpdateCheckMode {
  /// Check only when the user clicks **Check for Updates**.
  manual,

  /// Check automatically once every 24 hours and on user request.
  daily,
}

/// Security trust policy governing CLI `ESC _ S` artistic shaders and
/// per-cell transforms on a local or remote `fterm` pane.
enum CliShaderPolicy {
  /// Block all CLI shaders, scoped regions, and per-cell transforms.
  disabled('disabled'),

  /// Allow built-in host presets and pane-clipped cell transforms; reject custom GLSL.
  presetsAndTransforms('presets_and_transforms'),

  /// Allow built-in presets and pane-clipped transforms; prompt once per custom GLSL SHA-256.
  promptCustomGlsl('prompt_custom_glsl'),

  /// Auto-trust custom GLSL shaders without prompting (intended for local dev panes).
  allowLocalCustomGlsl('allow_local_custom_glsl');

  /// Canonical JSON and wire identifier.
  final String wireName;

  const CliShaderPolicy(this.wireName);

  /// Parses [raw] from its [wireName] (or enum [name]), returning [fallback] if unrecognized.
  static CliShaderPolicy fromWireName(
    Object? raw, {
    required CliShaderPolicy fallback,
  }) => switch (raw) {
    'disabled' => disabled,
    'presets_and_transforms' || 'presetsAndTransforms' => presetsAndTransforms,
    'prompt_custom_glsl' || 'promptCustomGlsl' => promptCustomGlsl,
    'allow_local_custom_glsl' || 'allowLocalCustomGlsl' => allowLocalCustomGlsl,
    _ => fallback,
  };
}

/// Controls how CLI full-pane `a=set` shaders combine with user Settings shaders.
enum CliFullPaneShaderMode {
  /// Default: CLI full-pane passes run before user shaders (CRT/bloom builds on top).
  cliBeforeUser('cli_before_user'),

  /// CLI full-pane chain replaces the user full-pane chain while active.
  cliReplacesUser('cli_replaces_user'),

  /// Prompt the user when both CLI `a=set` and user Settings shaders are active.
  askOnConflict('ask_on_conflict');

  /// Canonical JSON and wire identifier.
  final String wireName;

  const CliFullPaneShaderMode(this.wireName);

  /// Parses [raw] from its [wireName] (or enum [name]), returning [fallback] if unrecognized.
  static CliFullPaneShaderMode fromWireName(
    Object? raw, {
    CliFullPaneShaderMode fallback = CliFullPaneShaderMode.cliBeforeUser,
  }) => switch (raw) {
    'cli_before_user' || 'cliBeforeUser' => cliBeforeUser,
    'cli_replaces_user' || 'cliReplacesUser' => cliReplacesUser,
    'ask_on_conflict' || 'askOnConflict' => askOnConflict,
    _ => fallback,
  };
}

/// Preferred GPU adapter policy read at native Windows startup before the
/// Flutter Impeller engine selects a DXGI adapter.
enum GpuDriverPreference {
  /// Use the operating system / driver default adapter (`NoPreference`).
  auto('auto'),

  /// Prefer a discrete / high-performance GPU (`HighPerformancePreference`).
  highPerformance('highPerformance'),

  /// Prefer an integrated / power-saving GPU (`LowPowerPreference`).
  powerSaving('powerSaving');

  /// Canonical JSON wire identifier (matched by `apps/fterm/windows/runner/main.cpp`).
  final String wireName;

  const GpuDriverPreference(this.wireName);

  /// Parses [raw] from its [wireName] (or shorthand), falling back to [auto].
  static GpuDriverPreference fromWireName(Object? raw) => switch (raw) {
    'highPerformance' || 'high_performance' || 'high' => highPerformance,
    'powerSaving' || 'power_saving' || 'low' => powerSaving,
    _ => auto,
  };
}

/// Policy governing how unhandled `Meta`/`Cmd` key chords are dispatched
/// relative to the host browser or operating system.
enum FtermMetaKeyMode {
  /// Pass through on Web and macOS; claim on Linux/Windows desktop when Kitty
  /// keyboard protocol is active.
  auto('auto'),

  /// Always pass unhandled `Meta`/`Cmd` chords through to the host OS/browser.
  passThrough('passThrough'),

  /// Claim unhandled `Meta`/`Cmd` chords whenever Kitty keyboard protocol is
  /// active (still passing through in legacy mode).
  kitty('kitty');

  /// Canonical JSON wire identifier.
  final String wireName;

  const FtermMetaKeyMode(this.wireName);

  /// Parses [raw] from its [wireName] (or snake_case alias), falling back to
  /// [auto].
  static FtermMetaKeyMode fromWireName(Object? raw) => switch (raw) {
    'passThrough' || 'pass_through' => .passThrough,
    'kitty' => .kitty,
    _ => .auto,
  };
}

/// Startup window size and placement restoration policy on native desktops.
enum WindowStartupPolicy {
  /// Restore the last remembered desktop window bounds and maximized state.
  rememberLast('rememberLast'),

  /// Restore the user-configured custom default size and optional placement.
  customDefault('customDefault'),

  /// Let the operating system window manager choose default size and placement.
  systemDefault('systemDefault');

  /// Canonical JSON wire identifier stored in `fterm.preferences.v1`.
  final String wireName;

  const WindowStartupPolicy(this.wireName);

  /// Parses [raw] from its [wireName] (or snake_case alias), falling back to
  /// [rememberLast].
  static WindowStartupPolicy fromWireName(Object? raw) => switch (raw) {
    'customDefault' || 'custom_default' => .customDefault,
    'systemDefault' || 'system_default' => .systemDefault,
    _ => .rememberLast,
  };
}

/// Linux desktop window decoration style read by the native GTK runner at
/// process startup (`apps/fterm/linux/runner/my_application.cc`).
enum LinuxWindowDecorationMode {
  /// Compact single 28px Flutter tab bar with native GTK CSD drop shadow and
  /// outer resize borders (collapsed GTK titlebar).
  integrated('integrated'),

  /// Native desktop window manager titlebar (KDE Breeze SSD on KWin, or
  /// `GtkHeaderBar` on GNOME) with Flutter caption buttons disabled.
  system('system');

  /// Canonical JSON wire identifier stored in `fterm.preferences.v1`.
  final String wireName;

  const LinuxWindowDecorationMode(this.wireName);

  /// Parses [raw] from its [wireName], falling back to [integrated].
  static LinuxWindowDecorationMode fromWireName(Object? raw) => switch (raw) {
    final String s when s.trim().toLowerCase() == 'system' => .system,
    _ => .integrated,
  };
}

/// Windows desktop window decoration style read by the native Win32 runner at
/// process startup (`apps/fterm/windows/runner/startup_settings.cpp`) and
/// switched live via `setWindowDecorationMode`.
///
/// The default ([integrated]) must stay aligned with C++
/// `StartupWindowDecorationMode::kIntegrated`.
enum WindowsWindowDecorationMode {
  /// Compact single 28px Flutter tab bar with Windows Fluent caption buttons,
  /// native DWM drop shadow, Snap, and resize borders.
  integrated('integrated'),

  /// Standard Win32 system title bar above the tab bar with Flutter caption
  /// buttons disabled.
  system('system');

  /// Canonical JSON wire identifier stored in `fterm.preferences.v1`.
  final String wireName;

  const WindowsWindowDecorationMode(this.wireName);

  /// Parses [raw] from its [wireName], falling back to [integrated].
  static WindowsWindowDecorationMode fromWireName(Object? raw) => switch (raw) {
    final String s when s.trim().toLowerCase() == 'system' => .system,
    _ => .integrated,
  };
}

/// Validated logical desktop window size, optional position, and maximize state
/// persisted inside `fterm.preferences.v1`.
final class WindowGeometry {
  /// Minimum allowed persisted window width in logical pixels.
  static const double minWidth = 320.0;

  /// Minimum allowed persisted window height in logical pixels.
  static const double minHeight = 200.0;

  /// Standard fallback width in logical pixels when configuring custom defaults.
  static const double defaultWidth = 1280.0;

  /// Standard fallback height in logical pixels when configuring custom defaults.
  static const double defaultHeight = 720.0;

  /// Optional left edge in logical pixels (omitted for OS/centered placement).
  final double? x;

  /// Optional top edge in logical pixels (omitted for OS/centered placement).
  final double? y;

  /// Window width in logical pixels (`>= minWidth`).
  final double width;

  /// Window height in logical pixels (`>= minHeight`).
  final double height;

  /// Whether the window should launch maximized / zoomed.
  final bool maximized;

  /// Optional positive device pixel ratio observed when capturing this geometry.
  final double? dpr;

  /// Creates an immutable [WindowGeometry].
  const WindowGeometry({
    this.x,
    this.y,
    required this.width,
    required this.height,
    this.maximized = false,
    this.dpr,
  });

  /// Validates and constructs a [WindowGeometry], returning `null` when any
  /// numeric field is non-finite, below `[minWidth] x [minHeight]`, or [dpr] is
  /// non-positive.
  static WindowGeometry? tryCreate({
    double? x,
    double? y,
    required double width,
    required double height,
    bool maximized = false,
    double? dpr,
  }) {
    final candidate = WindowGeometry(
      x: x,
      y: y,
      width: width,
      height: height,
      maximized: maximized,
      dpr: dpr,
    );
    return candidate.isValid ? candidate : null;
  }

  /// Whether all dimensions and optional coordinates are finite and meet the
  /// minimum `[minWidth] x [minHeight]` contract.
  bool get isValid =>
      width.isFinite &&
      height.isFinite &&
      width >= minWidth &&
      height >= minHeight &&
      (x == null || x!.isFinite) &&
      (y == null || y!.isFinite) &&
      (dpr == null || (dpr!.isFinite && dpr! > 0));

  /// Whether both [x] and [y] screen coordinates are specified.
  bool get hasPosition => x != null && y != null;

  /// Decodes a [WindowGeometry] from JSON map [raw], returning `null` when
  /// missing, malformed, non-finite, or smaller than `[minWidth] x [minHeight]`.
  static WindowGeometry? tryFromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final width = _tryFiniteNum(raw['width']);
    final height = _tryFiniteNum(raw['height']);
    if (width == null || height == null) return null;
    final rawX = raw['x'];
    final rawY = raw['y'];
    final x = rawX == null ? null : _tryFiniteNum(rawX);
    final y = rawY == null ? null : _tryFiniteNum(rawY);
    if ((rawX != null && x == null) || (rawY != null && y == null)) {
      return null;
    }
    final rawDpr = _tryFiniteNum(raw['dpr']);
    final dpr = (rawDpr != null && rawDpr > 0) ? rawDpr : null;
    return tryCreate(
      x: x,
      y: y,
      width: width,
      height: height,
      maximized: raw['maximized'] == true,
      dpr: dpr,
    );
  }

  /// Converts a native [WindowBoundsSnapshot] into logical [WindowGeometry],
  /// returning `null` when unsupported, minimized/iconic, or below minimum size.
  static WindowGeometry? tryFromSnapshot(WindowBoundsSnapshot snapshot) {
    if (!snapshot.supported || snapshot.minimized) return null;
    final dpr = (snapshot.dpr.isFinite && snapshot.dpr > 0)
        ? snapshot.dpr
        : 1.0;
    final logical =
        snapshot.logical ??
        switch (snapshot.physical) {
          final phys? => WindowBoundsRect(
            x: phys.x / dpr,
            y: phys.y / dpr,
            width: phys.width / dpr,
            height: phys.height / dpr,
          ),
          null => null,
        };
    if (logical == null) return null;
    return tryCreate(
      x: logical.x,
      y: logical.y,
      width: logical.width,
      height: logical.height,
      maximized: snapshot.maximized,
      dpr: dpr,
    );
  }

  /// Converts this geometry into a logical-unit [WindowBoundsRequest] clamped
  /// to the nearest monitor work area.
  WindowBoundsRequest toBoundsRequest() => WindowBoundsRequest(
    x: x,
    y: y,
    width: width,
    height: height,
    units: .logical,
    maximized: maximized,
    clampToWorkArea: true,
  );

  /// Returns a copy with selectively overridden fields.
  WindowGeometry copyWith({
    double? x,
    bool clearX = false,
    double? y,
    bool clearY = false,
    double? width,
    double? height,
    bool? maximized,
    double? dpr,
    bool clearDpr = false,
  }) => WindowGeometry(
    x: clearX ? null : (x ?? this.x),
    y: clearY ? null : (y ?? this.y),
    width: width ?? this.width,
    height: height ?? this.height,
    maximized: maximized ?? this.maximized,
    dpr: clearDpr ? null : (dpr ?? this.dpr),
  );

  /// Serializes this geometry as a JSON object.
  Map<String, Object?> toJson() => <String, Object?>{
    'x': ?x,
    'y': ?y,
    'width': width,
    'height': height,
    'maximized': maximized,
    'dpr': ?dpr,
  };

  static double? _tryFiniteNum(Object? raw) => switch (raw) {
    final num value when value.isFinite => value.toDouble(),
    _ => null,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WindowGeometry &&
          other.x == x &&
          other.y == y &&
          other.width == width &&
          other.height == height &&
          other.maximized == maximized &&
          other.dpr == dpr;

  @override
  int get hashCode => Object.hash(x, y, width, height, maximized, dpr);

  @override
  String toString() =>
      'WindowGeometry(x: $x, y: $y, width: $width, height: $height, '
      'maximized: $maximized, dpr: $dpr)';
}

/// App-level `fterm` audio, font-size, shell, tab-bar, and auto-update
/// preferences stored alongside [CastWorkspaceSettings].
final class FtermPreferences {
  /// Default unmuted audio volume in `[0.0, 1.0]`.
  static const double defaultAudioVolume = 0.7;

  /// Default terminal cell font size in logical pixels.
  static const double defaultFontSize = 13.0;

  /// Minimum clamped terminal cell font size in logical pixels.
  static const double minFontSize = 6.0;

  /// Maximum clamped terminal cell font size in logical pixels.
  static const double maxFontSize = 72.0;

  /// Default maximum number of cached Kitty GPU images (`64`).
  static const int defaultKittyGpuCacheImages = kittyGpuCacheMaxImages;

  /// Minimum user-configurable Kitty GPU image cache count.
  static const int minKittyGpuCacheImages = 16;

  /// Maximum user-configurable Kitty GPU image cache count.
  static const int maxKittyGpuCacheImages = 256;

  /// Default maximum Kitty GPU image cache memory budget in MiB (`256`).
  static const int defaultKittyGpuCacheMiB =
      kittyGpuCacheMaxBytes ~/ (1024 * 1024);

  /// Minimum user-configurable Kitty GPU image cache memory budget in MiB.
  static const int minKittyGpuCacheMiB = 64;

  /// Maximum user-configurable Kitty GPU image cache memory budget in MiB.
  static const int maxKittyGpuCacheMiB = 1024;

  /// Default native Unix PTY reader buffer size in KiB (`128`).
  static const int defaultPtyReadBufferKiB = 128;

  /// Minimum user-configurable native Unix PTY reader buffer size in KiB (`64`).
  static const int minPtyReadBufferKiB = 64;

  /// Maximum user-configurable native Unix PTY reader buffer size in KiB (`1024`).
  static const int maxPtyReadBufferKiB = 1024;

  /// Default primary-screen scrollback line capacity (`5000`).
  static const int defaultScrollbackLines = 5000;

  /// Minimum user-configurable scrollback line capacity (`0`, disabled).
  static const int minScrollbackLines = 0;

  /// Maximum user-configurable scrollback line capacity (`100000`).
  static const int maxScrollbackLines =
      BufferFrameCodec.maxScrollbackLinesLimit;

  /// Default value for [FtermPreferences].
  static const FtermPreferences defaults = FtermPreferences();

  /// Whether terminal `BEL` and `APC` audio output is muted.
  final bool audioMuted;

  /// Output audio volume scalar clamped to `[0.0, 1.0]`.
  final double audioVolume;

  /// Whether the 28px Flutter tab bar auto-hides when only one tab is open.
  final bool autoHideSingleTab;

  /// Whether macOS Option+key emits `Alt+key` instead of dead-key composition.
  final bool macosOptionAsAlt;

  /// Optional user-configured terminal font size clamped to
  /// `[minFontSize, maxFontSize]`, or `null` to use widget/default sizing.
  final double? fontSize;

  /// Optional user-selected terminal font family (trimmed, control-char free,
  /// max 128 chars; `null` uses bundled [castPrimaryFontFamily]).
  final String? fontFamily;

  /// Origin of [fontFamily] (`bundled`, `system`, or `google`).
  final FtermFontSource fontSource;

  /// Optional explicit local shell executable override (trimmed; empty/blank
  /// normalizes to `null` to use `$SHELL` / platform default).
  final String? shellExecutable;

  /// Optional explicit arguments forwarded to [shellExecutable] (unmodifiable
  /// list of non-empty strings).
  final List<String> shellArguments;

  /// Whether POSIX local shells launch as login shells (`-l`) when
  /// [shellArguments] is empty.
  final bool loginShell;

  /// Cadence for GitHub release update discovery (`manual` default).
  final UpdateCheckMode updateCheckMode;

  /// Whether pre-release tags (`fterm-vX.Y.Z-rc.N`) are eligible for updates.
  final bool includePrereleases;

  /// UTC timestamp of the most recent completed release check, if any.
  final DateTime? lastUpdateCheckUtc;

  /// Optional release version string skipped by the user for automatic prompts.
  final String? skippedUpdateVersion;

  /// Latest application version whose What's New modal the user has viewed.
  final String? lastSeenWhatsNewVersion;

  /// HTTP `ETag` from the latest successful `git/matching-refs/tags/fterm-v`
  /// query.
  final String? lastReleaseTagEtag;

  /// Cached `fterm-v*` tag names paired with [lastReleaseTagEtag] so `304`
  /// responses remain comparable across restarts and portable copies.
  final List<String> cachedReleaseTags;

  /// Optional path or storage key for the user's background wallpaper image.
  final String? backgroundImagePath;

  /// Ordered list of background fragment shader paths or preset identifiers.
  final List<String> backgroundShaderPaths;

  /// Ordered list of foreground post-process shader paths or preset identifiers.
  final List<String> foregroundShaderPaths;

  /// Policy controlling when time-varying fragment shaders advance `iTime`.
  final ShaderAnimationMode shaderAnimationMode;

  /// Optional runtime override for the active shader backend (`null` uses
  /// platform auto-selection).
  final ShaderBackendKind? shaderBackendOverride;

  /// Optional serialized JSON payload storing custom shader profile parameters.
  final String? customShaderProfileJson;

  /// Optional per-custom-shader GPU watchdog frame budget overrides keyed by
  /// normalized custom shader path or web shader key.
  final Map<String, ShaderFrameBudget> shaderFrameBudgets;

  /// Whether the in-app FPS and frame-timing performance HUD is visible.
  final bool showPerfHud;

  /// Preferred GPU adapter policy read by native desktop launchers on startup.
  final GpuDriverPreference gpuDriverPreference;

  /// Optional maximum ambient shader tick rate (`null` = uncapped, or positive
  /// FPS such as `120`, `60`, or `30`).
  final int? maxShaderFps;

  /// Trust policy for CLI `ESC _ S` shaders and transforms on local panes.
  final CliShaderPolicy localCliShaderPolicy;

  /// Trust policy for CLI `ESC _ S` shaders and transforms on remote `termui_cast` panes.
  final CliShaderPolicy remoteCliShaderPolicy;

  /// Composition mode when a CLI `a=set` full-pane shader coexists with user shaders.
  final CliFullPaneShaderMode cliFullPaneShaderMode;

  /// Persisted lowercase SHA-256 hex digests of user-trusted custom CLI GLSL sources.
  final Set<String> trustedCliShaderHashes;

  /// Policy controlling unhandled `Meta`/`Cmd` shortcut passthrough vs. Kitty
  /// forwarding.
  final FtermMetaKeyMode metaKeyMode;

  /// User-configured key chords always passed through to the host OS or browser
  /// ahead of `fterm` shortcuts and terminal input.
  final List<KeyChord> passthroughShortcuts;

  /// Whether local desktop shells allow Kitty Graphics Protocol temp-file
  /// transfers (`APC t=t`).
  final bool kittyTempFileMedium;

  /// Whether local desktop shells allow Kitty Graphics Protocol regular-file
  /// transfers (`APC t=f`, non-unlinking).
  final bool kittyFileMedium;

  /// Whether local POSIX desktop shells allow Kitty Graphics Protocol
  /// shared-memory transfers (`APC t=s`).
  final bool kittySharedMemoryMedium;

  /// Maximum number of decoded Kitty GPU images retained in cache before LRU
  /// eviction, clamped to `[minKittyGpuCacheImages, maxKittyGpuCacheImages]`.
  final int kittyGpuCacheImages;

  /// Maximum aggregate VRAM memory retained across cached Kitty GPU images in
  /// MiB, clamped to `[minKittyGpuCacheMiB, maxKittyGpuCacheMiB]`.
  final int kittyGpuCacheMiB;

  /// Native Unix PTY reader buffer size in KiB for newly opened shells,
  /// clamped to `[minPtyReadBufferKiB, maxPtyReadBufferKiB]`.
  final int ptyReadBufferKiB;

  /// Maximum primary-screen scrollback lines retained by local shells and
  /// remote client page caches, clamped to
  /// `[minScrollbackLines, maxScrollbackLines]`.
  final int scrollbackLines;

  /// Whether focused local desktop shells may write to the system clipboard
  /// via `OSC 52` or `OSC 5522`.
  final bool localClipboardWrite;

  /// Whether focused local desktop shells may read plain text from the system
  /// clipboard via `OSC 52 ; ?` or `OSC 5522 ; type=read`.
  final bool localClipboardRead;

  /// Startup window size and placement policy on native desktop hosts.
  final WindowStartupPolicy windowStartupPolicy;

  /// Persisted Linux desktop window decoration style read at startup.
  final LinuxWindowDecorationMode linuxWindowDecorationMode;

  /// Persisted Windows desktop window decoration style read at startup and
  /// applied live via `fterm/window`.
  final WindowsWindowDecorationMode windowsWindowDecorationMode;

  /// Last remembered desktop window bounds in logical pixels, if captured.
  final WindowGeometry? lastWindowGeometry;

  /// User-configured custom default desktop window bounds in logical pixels.
  final WindowGeometry? customWindowGeometry;

  final TabColorPalette? _tabColorPalette;

  /// Global opacity multiplier applied to colored tab backgrounds in `[0.0, 1.0]`.
  final double tabColorOpacity;

  final TabAutoColorRules? _tabAutoColorRules;

  /// Policy controlling when [tabAutoColorRules] evaluate against tab titles.
  final TabAutoColorMode tabAutoColorMode;

  final TabAutoShaderRules? _tabAutoShaderRules;

  /// Policy controlling when [tabAutoShaderRules] evaluate against tab titles.
  final TabAutoMatchMode tabAutoShaderMode;

  /// Cached un-overridden dark [TerminalColorTheme] snapshot for synchronous
  /// Frame 1 startup rendering when [TerminalThemeSettings.darkThemeId] is not
  /// a core built-in preset.
  final TerminalColorTheme? cachedDarkTheme;

  /// Cached un-overridden light [TerminalColorTheme] snapshot for synchronous
  /// Frame 1 startup rendering when [TerminalThemeSettings.lightThemeId] is not
  /// a core built-in preset.
  final TerminalColorTheme? cachedLightTheme;

  /// Preferred sort order in the Settings theme picker.
  final ThemeSortMode themeSortMode;

  /// Effective customizable tab color palette (defaults to CharmTone starters).
  TabColorPalette get tabColorPalette =>
      _tabColorPalette ?? TabColorPalette.defaults;

  /// Ordered tab-title auto-coloring rules (`PATTERN=COLOR_OR_NAME`).
  TabAutoColorRules get tabAutoColorRules =>
      _tabAutoColorRules ?? TabAutoColorRules.empty;

  /// Ordered tab-title auto-shader rules.
  TabAutoShaderRules get tabAutoShaderRules =>
      _tabAutoShaderRules ?? TabAutoShaderRules.empty;

  /// Creates immutable [FtermPreferences].
  const FtermPreferences({
    this.audioMuted = false,
    this.audioVolume = defaultAudioVolume,
    this.autoHideSingleTab = false,
    this.macosOptionAsAlt = false,
    this.fontSize,
    this.fontFamily,
    this.fontSource = .bundled,
    this.shellExecutable,
    this.shellArguments = const [],
    this.loginShell = true,
    this.updateCheckMode = UpdateCheckMode.manual,
    this.includePrereleases = false,
    this.lastUpdateCheckUtc,
    this.skippedUpdateVersion,
    this.lastSeenWhatsNewVersion,
    this.lastReleaseTagEtag,
    this.cachedReleaseTags = const [],
    this.backgroundImagePath,
    this.backgroundShaderPaths = const [],
    this.foregroundShaderPaths = const [],
    this.shaderAnimationMode = ShaderAnimationMode.focused,
    this.shaderBackendOverride,
    this.customShaderProfileJson,
    this.shaderFrameBudgets = const <String, ShaderFrameBudget>{},
    this.showPerfHud = false,
    this.gpuDriverPreference = GpuDriverPreference.auto,
    this.maxShaderFps,
    this.localCliShaderPolicy = CliShaderPolicy.promptCustomGlsl,
    this.remoteCliShaderPolicy = CliShaderPolicy.disabled,
    this.cliFullPaneShaderMode = CliFullPaneShaderMode.cliBeforeUser,
    this.trustedCliShaderHashes = const <String>{},
    this.metaKeyMode = .auto,
    this.passthroughShortcuts = const [],
    this.kittyTempFileMedium = true,
    this.kittyFileMedium = true,
    this.kittySharedMemoryMedium = true,
    this.kittyGpuCacheImages = defaultKittyGpuCacheImages,
    this.kittyGpuCacheMiB = defaultKittyGpuCacheMiB,
    this.ptyReadBufferKiB = defaultPtyReadBufferKiB,
    this.scrollbackLines = defaultScrollbackLines,
    this.localClipboardWrite = true,
    this.localClipboardRead = false,
    this.windowStartupPolicy = .rememberLast,
    this.linuxWindowDecorationMode = .integrated,
    this.windowsWindowDecorationMode = .integrated,
    this.lastWindowGeometry,
    this.customWindowGeometry,
    this._tabColorPalette,
    this.tabColorOpacity = 1.0,
    this._tabAutoColorRules,
    this.tabAutoColorMode = .live,
    this._tabAutoShaderRules,
    this.tabAutoShaderMode = .live,
    this.cachedDarkTheme,
    this.cachedLightTheme,
    this.themeSortMode = .visualGroups,
  });

  /// Returns [fontSize] (or [fallback] when unset), clamped to
  /// `[minFontSize, maxFontSize]`.
  double effectiveFontSize([double fallback = defaultFontSize]) =>
      (fontSize ?? fallback).clamp(minFontSize, maxFontSize).toDouble();

  /// Effective terminal font family (`fontFamily` or [castPrimaryFontFamily]).
  String get effectiveFontFamily => fontFamily ?? castPrimaryFontFamily;

  /// Effective Kitty GPU cache image count clamped to
  /// `[minKittyGpuCacheImages, maxKittyGpuCacheImages]`.
  int get effectiveKittyGpuCacheImages =>
      kittyGpuCacheImages.clamp(minKittyGpuCacheImages, maxKittyGpuCacheImages);

  /// Effective Kitty GPU cache memory budget in bytes clamped to
  /// `[minKittyGpuCacheMiB, maxKittyGpuCacheMiB]` MiB.
  int get effectiveKittyGpuCacheBytes =>
      kittyGpuCacheMiB.clamp(minKittyGpuCacheMiB, maxKittyGpuCacheMiB) *
      1024 *
      1024;

  /// Effective Unix PTY reader buffer size in bytes clamped to
  /// `[minPtyReadBufferKiB, maxPtyReadBufferKiB]` KiB.
  int get effectivePtyReadBufferBytes =>
      ptyReadBufferKiB.clamp(minPtyReadBufferKiB, maxPtyReadBufferKiB) * 1024;

  /// Effective scrollback line capacity clamped to
  /// `[minScrollbackLines, maxScrollbackLines]`.
  int get effectiveScrollbackLines =>
      scrollbackLines.clamp(minScrollbackLines, maxScrollbackLines);

  /// Resolves the logical [WindowGeometry] to apply at desktop startup under
  /// [windowStartupPolicy], or `null` when OS defaults should be kept.
  WindowGeometry? resolveStartupWindowGeometry() =>
      switch (windowStartupPolicy) {
        .rememberLast => lastWindowGeometry,
        .customDefault => customWindowGeometry,
        .systemDefault => null,
      };

  /// Returns a copy with overridden preference fields.
  FtermPreferences copyWith({
    bool? audioMuted,
    double? audioVolume,
    bool? autoHideSingleTab,
    bool? macosOptionAsAlt,
    double? fontSize,
    bool clearFontSize = false,
    String? fontFamily,
    bool clearFontFamily = false,
    FtermFontSource? fontSource,
    String? shellExecutable,
    bool clearShellExecutable = false,
    List<String>? shellArguments,
    bool? loginShell,
    UpdateCheckMode? updateCheckMode,
    bool? includePrereleases,
    DateTime? lastUpdateCheckUtc,
    bool clearLastUpdateCheckUtc = false,
    String? skippedUpdateVersion,
    bool clearSkippedUpdateVersion = false,
    String? lastSeenWhatsNewVersion,
    bool clearLastSeenWhatsNewVersion = false,
    String? lastReleaseTagEtag,
    bool clearLastReleaseTagEtag = false,
    List<String>? cachedReleaseTags,
    String? backgroundImagePath,
    bool clearBackgroundImagePath = false,
    List<String>? backgroundShaderPaths,
    List<String>? foregroundShaderPaths,
    ShaderAnimationMode? shaderAnimationMode,
    ShaderBackendKind? shaderBackendOverride,
    bool clearShaderBackendOverride = false,
    String? customShaderProfileJson,
    bool clearCustomShaderProfileJson = false,
    Map<String, ShaderFrameBudget>? shaderFrameBudgets,
    bool? showPerfHud,
    GpuDriverPreference? gpuDriverPreference,
    int? maxShaderFps,
    bool clearMaxShaderFps = false,
    CliShaderPolicy? localCliShaderPolicy,
    CliShaderPolicy? remoteCliShaderPolicy,
    CliFullPaneShaderMode? cliFullPaneShaderMode,
    Set<String>? trustedCliShaderHashes,
    FtermMetaKeyMode? metaKeyMode,
    List<KeyChord>? passthroughShortcuts,
    bool? kittyTempFileMedium,
    bool? kittyFileMedium,
    bool? kittySharedMemoryMedium,
    int? kittyGpuCacheImages,
    int? kittyGpuCacheMiB,
    int? ptyReadBufferKiB,
    int? scrollbackLines,
    bool? localClipboardWrite,
    bool? localClipboardRead,
    WindowStartupPolicy? windowStartupPolicy,
    LinuxWindowDecorationMode? linuxWindowDecorationMode,
    WindowsWindowDecorationMode? windowsWindowDecorationMode,
    WindowGeometry? lastWindowGeometry,
    bool clearLastWindowGeometry = false,
    WindowGeometry? customWindowGeometry,
    bool clearCustomWindowGeometry = false,
    TabColorPalette? tabColorPalette,
    bool clearTabColorPalette = false,
    double? tabColorOpacity,
    TabAutoColorRules? tabAutoColorRules,
    bool clearTabAutoColorRules = false,
    TabAutoColorMode? tabAutoColorMode,
    TabAutoShaderRules? tabAutoShaderRules,
    bool clearTabAutoShaderRules = false,
    TabAutoMatchMode? tabAutoShaderMode,
    TerminalColorTheme? cachedDarkTheme,
    bool clearCachedDarkTheme = false,
    TerminalColorTheme? cachedLightTheme,
    bool clearCachedLightTheme = false,
    ThemeSortMode? themeSortMode,
  }) {
    final nextFontFamily = _resolveOptionalField<String>(
      clear: clearFontFamily,
      next: fontFamily ?? this.fontFamily,
      normalize: sanitizeFontFamily,
    );
    return FtermPreferences(
      audioMuted: audioMuted ?? this.audioMuted,
      audioVolume: (audioVolume ?? this.audioVolume).clamp(0.0, 1.0).toDouble(),
      autoHideSingleTab: autoHideSingleTab ?? this.autoHideSingleTab,
      macosOptionAsAlt: macosOptionAsAlt ?? this.macosOptionAsAlt,
      fontSize: _resolveOptionalField<double>(
        clear: clearFontSize,
        next: fontSize ?? this.fontSize,
        normalize: _normalizeFontSize,
      ),
      fontFamily: nextFontFamily,
      fontSource: nextFontFamily == null
          ? .bundled
          : (fontSource ?? this.fontSource),
      shellExecutable: _resolveOptionalField<String>(
        clear: clearShellExecutable,
        next: shellExecutable ?? this.shellExecutable,
        normalize: _normalizeOptionalText,
      ),
      shellArguments: _normalizeNonEmptyStrings(
        shellArguments ?? this.shellArguments,
      ),
      loginShell: loginShell ?? this.loginShell,
      updateCheckMode: updateCheckMode ?? this.updateCheckMode,
      includePrereleases: includePrereleases ?? this.includePrereleases,
      lastUpdateCheckUtc: _resolveOptionalField<DateTime>(
        clear: clearLastUpdateCheckUtc,
        next: lastUpdateCheckUtc ?? this.lastUpdateCheckUtc,
        normalize: (dt) => dt?.toUtc(),
      ),
      skippedUpdateVersion: _resolveOptionalField<String>(
        clear: clearSkippedUpdateVersion,
        next: skippedUpdateVersion ?? this.skippedUpdateVersion,
        normalize: _normalizeOptionalText,
      ),
      lastSeenWhatsNewVersion: _resolveOptionalField<String>(
        clear: clearLastSeenWhatsNewVersion,
        next: lastSeenWhatsNewVersion ?? this.lastSeenWhatsNewVersion,
        normalize: _normalizeOptionalText,
      ),
      lastReleaseTagEtag: _resolveOptionalField<String>(
        clear: clearLastReleaseTagEtag,
        next: lastReleaseTagEtag ?? this.lastReleaseTagEtag,
        normalize: _normalizeOptionalText,
      ),
      cachedReleaseTags: _normalizeTrimmedStrings(
        cachedReleaseTags ?? this.cachedReleaseTags,
      ),
      backgroundImagePath: _resolveOptionalField<String>(
        clear: clearBackgroundImagePath,
        next: backgroundImagePath ?? this.backgroundImagePath,
        normalize: _normalizeOptionalText,
      ),
      backgroundShaderPaths: _normalizeTrimmedStrings(
        backgroundShaderPaths ?? this.backgroundShaderPaths,
      ),
      foregroundShaderPaths: _normalizeTrimmedStrings(
        foregroundShaderPaths ?? this.foregroundShaderPaths,
      ),
      shaderAnimationMode: shaderAnimationMode ?? this.shaderAnimationMode,
      shaderBackendOverride: clearShaderBackendOverride
          ? null
          : (shaderBackendOverride ?? this.shaderBackendOverride),
      customShaderProfileJson: _resolveOptionalField<String>(
        clear: clearCustomShaderProfileJson,
        next: customShaderProfileJson ?? this.customShaderProfileJson,
        normalize: _normalizeOptionalText,
      ),
      shaderFrameBudgets: _normalizeShaderFrameBudgets(
        shaderFrameBudgets ?? this.shaderFrameBudgets,
      ),
      showPerfHud: showPerfHud ?? this.showPerfHud,
      gpuDriverPreference: gpuDriverPreference ?? this.gpuDriverPreference,
      maxShaderFps: _resolveOptionalField<int>(
        clear: clearMaxShaderFps,
        next: maxShaderFps ?? this.maxShaderFps,
        normalize: _normalizeMaxShaderFps,
      ),
      localCliShaderPolicy: localCliShaderPolicy ?? this.localCliShaderPolicy,
      remoteCliShaderPolicy:
          remoteCliShaderPolicy ?? this.remoteCliShaderPolicy,
      cliFullPaneShaderMode:
          cliFullPaneShaderMode ?? this.cliFullPaneShaderMode,
      trustedCliShaderHashes: _normalizeHashes(
        trustedCliShaderHashes ?? this.trustedCliShaderHashes,
      ),
      metaKeyMode: metaKeyMode ?? this.metaKeyMode,
      passthroughShortcuts: _normalizePassthroughShortcuts(
        passthroughShortcuts ?? this.passthroughShortcuts,
      ),
      kittyTempFileMedium: kittyTempFileMedium ?? this.kittyTempFileMedium,
      kittyFileMedium: kittyFileMedium ?? this.kittyFileMedium,
      kittySharedMemoryMedium:
          kittySharedMemoryMedium ?? this.kittySharedMemoryMedium,
      kittyGpuCacheImages: (kittyGpuCacheImages ?? this.kittyGpuCacheImages)
          .clamp(minKittyGpuCacheImages, maxKittyGpuCacheImages),
      kittyGpuCacheMiB: (kittyGpuCacheMiB ?? this.kittyGpuCacheMiB).clamp(
        minKittyGpuCacheMiB,
        maxKittyGpuCacheMiB,
      ),
      ptyReadBufferKiB: (ptyReadBufferKiB ?? this.ptyReadBufferKiB).clamp(
        minPtyReadBufferKiB,
        maxPtyReadBufferKiB,
      ),
      scrollbackLines: (scrollbackLines ?? this.scrollbackLines).clamp(
        minScrollbackLines,
        maxScrollbackLines,
      ),
      localClipboardWrite: localClipboardWrite ?? this.localClipboardWrite,
      localClipboardRead: localClipboardRead ?? this.localClipboardRead,
      windowStartupPolicy: windowStartupPolicy ?? this.windowStartupPolicy,
      linuxWindowDecorationMode:
          linuxWindowDecorationMode ?? this.linuxWindowDecorationMode,
      windowsWindowDecorationMode:
          windowsWindowDecorationMode ?? this.windowsWindowDecorationMode,
      lastWindowGeometry: _resolveOptionalField<WindowGeometry>(
        clear: clearLastWindowGeometry,
        next: lastWindowGeometry ?? this.lastWindowGeometry,
        normalize: _normalizeWindowGeometry,
      ),
      customWindowGeometry: _resolveOptionalField<WindowGeometry>(
        clear: clearCustomWindowGeometry,
        next: customWindowGeometry ?? this.customWindowGeometry,
        normalize: _normalizeWindowGeometry,
      ),
      tabColorPalette: _normalizeTabColorPalette(
        clearTabColorPalette ? null : (tabColorPalette ?? _tabColorPalette),
      ),
      tabColorOpacity: _normalizeOpacity(
        tabColorOpacity ?? this.tabColorOpacity,
      ),
      tabAutoColorRules: _normalizeTabAutoColorRules(
        clearTabAutoColorRules
            ? null
            : (tabAutoColorRules ?? _tabAutoColorRules),
      ),
      tabAutoColorMode: tabAutoColorMode ?? this.tabAutoColorMode,
      tabAutoShaderRules: _normalizeTabAutoShaderRules(
        clearTabAutoShaderRules
            ? null
            : (tabAutoShaderRules ?? _tabAutoShaderRules),
      ),
      tabAutoShaderMode: tabAutoShaderMode ?? this.tabAutoShaderMode,
      cachedDarkTheme: clearCachedDarkTheme
          ? null
          : (cachedDarkTheme ?? this.cachedDarkTheme),
      cachedLightTheme: clearCachedLightTheme
          ? null
          : (cachedLightTheme ?? this.cachedLightTheme),
      themeSortMode: themeSortMode ?? this.themeSortMode,
    );
  }

  static T? _resolveOptionalField<T>({
    required bool clear,
    required T? next,
    required T? Function(T? value) normalize,
  }) => clear ? null : normalize(next);

  /// Decodes [FtermPreferences] from JSON string [raw], returning [defaults] on
  /// null or malformed input.
  factory FtermPreferences.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return defaults;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return defaults;
      return _decodePreferencesMap(decoded);
    } on Object {
      return defaults;
    }
  }

  static FtermPreferences _decodePreferencesMap(Map<Object?, Object?> decoded) {
    final parsedFontFamily = switch (decoded['fontFamily']) {
      final String value => sanitizeFontFamily(value),
      _ => null,
    };
    final parsedFontSource = parsedFontFamily == null
        ? FtermFontSource.bundled
        : FtermFontSource.fromWireName(decoded['fontSource']);
    return FtermPreferences(
      audioMuted: decoded['audioMuted'] == true,
      audioVolume: _parseAudioVolume(decoded['audioVolume']),
      autoHideSingleTab: decoded['autoHideSingleTab'] == true,
      macosOptionAsAlt: decoded['macosOptionAsAlt'] == true,
      fontSize: _parseFontSize(decoded['fontSize']),
      fontFamily: parsedFontFamily,
      fontSource: parsedFontSource,
      shellExecutable: _parseOptionalText(decoded['shellExecutable']),
      shellArguments: _parseStringList(decoded['shellArguments'], trim: false),
      loginShell: _parseBool(decoded['loginShell'], fallback: true),
      updateCheckMode: _parseUpdateCheckMode(decoded['updateCheckMode']),
      includePrereleases: decoded['includePrereleases'] == true,
      lastUpdateCheckUtc: _parseUtcDateTime(decoded['lastUpdateCheckUtc']),
      skippedUpdateVersion: _parseOptionalText(decoded['skippedUpdateVersion']),
      lastSeenWhatsNewVersion: _parseOptionalText(
        decoded['lastSeenWhatsNewVersion'],
      ),
      lastReleaseTagEtag: _parseOptionalText(decoded['lastReleaseTagEtag']),
      cachedReleaseTags: _parseStringList(
        decoded['cachedReleaseTags'],
        trim: true,
      ),
      backgroundImagePath: _parseOptionalText(decoded['backgroundImagePath']),
      backgroundShaderPaths: _parseStringList(
        decoded['backgroundShaderPaths'],
        trim: true,
      ),
      foregroundShaderPaths: _parseStringList(
        decoded['foregroundShaderPaths'],
        trim: true,
      ),
      shaderAnimationMode: ShaderAnimationMode.fromWireName(
        decoded['shaderAnimationMode'],
      ),
      shaderBackendOverride: ShaderBackendKind.tryFromWireName(
        decoded['shaderBackendOverride'],
      ),
      customShaderProfileJson: _parseOptionalText(
        decoded['customShaderProfileJson'],
      ),
      shaderFrameBudgets: _parseShaderFrameBudgets(
        decoded['shaderFrameBudgets'],
      ),
      showPerfHud: decoded['showPerfHud'] == true,
      gpuDriverPreference: GpuDriverPreference.fromWireName(
        decoded['gpuDriverPreference'],
      ),
      maxShaderFps: _parseMaxShaderFps(decoded['maxShaderFps']),
      localCliShaderPolicy: CliShaderPolicy.fromWireName(
        decoded['localCliShaderPolicy'],
        fallback: CliShaderPolicy.promptCustomGlsl,
      ),
      remoteCliShaderPolicy: CliShaderPolicy.fromWireName(
        decoded['remoteCliShaderPolicy'],
        fallback: CliShaderPolicy.disabled,
      ),
      cliFullPaneShaderMode: CliFullPaneShaderMode.fromWireName(
        decoded['cliFullPaneShaderMode'],
        fallback: CliFullPaneShaderMode.cliBeforeUser,
      ),
      trustedCliShaderHashes: _parseHashSet(decoded['trustedCliShaderHashes']),
      metaKeyMode: FtermMetaKeyMode.fromWireName(decoded['metaKeyMode']),
      passthroughShortcuts: _parsePassthroughShortcuts(
        decoded['passthroughShortcuts'],
      ),
      kittyTempFileMedium: _parseBool(
        decoded['kittyTempFileMedium'],
        fallback: true,
      ),
      kittyFileMedium: _parseBool(decoded['kittyFileMedium'], fallback: true),
      kittySharedMemoryMedium: _parseBool(
        decoded['kittySharedMemoryMedium'],
        fallback: true,
      ),
      kittyGpuCacheImages: _parseClampedInt(
        decoded['kittyGpuCacheImages'],
        fallback: defaultKittyGpuCacheImages,
        min: minKittyGpuCacheImages,
        max: maxKittyGpuCacheImages,
      ),
      kittyGpuCacheMiB: _parseClampedInt(
        decoded['kittyGpuCacheMiB'],
        fallback: defaultKittyGpuCacheMiB,
        min: minKittyGpuCacheMiB,
        max: maxKittyGpuCacheMiB,
      ),
      ptyReadBufferKiB: _parseClampedInt(
        decoded['ptyReadBufferKiB'],
        fallback: defaultPtyReadBufferKiB,
        min: minPtyReadBufferKiB,
        max: maxPtyReadBufferKiB,
      ),
      scrollbackLines: _parseClampedInt(
        decoded['scrollbackLines'],
        fallback: defaultScrollbackLines,
        min: minScrollbackLines,
        max: maxScrollbackLines,
      ),
      localClipboardWrite: _parseBool(
        decoded['localClipboardWrite'],
        fallback: true,
      ),
      localClipboardRead: _parseBool(
        decoded['localClipboardRead'],
        fallback: false,
      ),
      windowStartupPolicy: WindowStartupPolicy.fromWireName(
        decoded['windowStartupPolicy'],
      ),
      linuxWindowDecorationMode: LinuxWindowDecorationMode.fromWireName(
        decoded['linuxWindowDecorationMode'],
      ),
      windowsWindowDecorationMode: WindowsWindowDecorationMode.fromWireName(
        decoded['windowsWindowDecorationMode'],
      ),
      lastWindowGeometry: WindowGeometry.tryFromJson(
        decoded['lastWindowGeometry'],
      ),
      customWindowGeometry: WindowGeometry.tryFromJson(
        decoded['customWindowGeometry'],
      ),
      tabColorPalette: _parseTabColorPalette(decoded['tabColorPalette']),
      tabColorOpacity: _parseTabColorOpacity(decoded['tabColorOpacity']),
      tabAutoColorRules: _parseTabAutoColorRules(decoded['tabAutoColorRules']),
      tabAutoColorMode: TabAutoColorMode.fromWireName(
        decoded['tabAutoColorMode'],
      ),
      tabAutoShaderRules: _parseTabAutoShaderRules(
        decoded['tabAutoShaderRules'],
      ),
      tabAutoShaderMode: TabAutoMatchMode.fromWireName(
        decoded['tabAutoShaderMode'],
      ),
      cachedDarkTheme: tryDecodeTerminalColorThemeJson(
        decoded['cachedDarkTheme'],
      ),
      cachedLightTheme: tryDecodeTerminalColorThemeJson(
        decoded['cachedLightTheme'],
      ),
      themeSortMode: ThemeSortMode.fromWireName(decoded['themeSortMode']),
    );
  }

  static TabColorPalette? _normalizeTabColorPalette(TabColorPalette? value) {
    if (value == null || value.isEmpty || value == TabColorPalette.defaults) {
      return null;
    }
    return value;
  }

  static TabColorPalette? _parseTabColorPalette(Object? raw) {
    if (raw == null) return null;
    return _normalizeTabColorPalette(TabColorPalette.fromJson(raw));
  }

  static TabAutoColorRules? _normalizeTabAutoColorRules(
    TabAutoColorRules? value,
  ) => (value == null || value.isEmpty) ? null : value;

  static TabAutoColorRules? _parseTabAutoColorRules(Object? raw) {
    if (raw == null) return null;
    return _normalizeTabAutoColorRules(TabAutoColorRules.fromJson(raw));
  }

  static TabAutoShaderRules? _normalizeTabAutoShaderRules(
    TabAutoShaderRules? value,
  ) => (value == null || value.isEmpty) ? null : value;

  static TabAutoShaderRules? _parseTabAutoShaderRules(Object? raw) {
    if (raw == null) return null;
    return _normalizeTabAutoShaderRules(TabAutoShaderRules.fromJson(raw));
  }

  static double _parseTabColorOpacity(Object? raw) => switch (raw) {
    final num value when value.isFinite => _normalizeOpacity(value.toDouble()),
    _ => 1.0,
  };

  static double _normalizeOpacity(double value) =>
      value.isFinite ? value.clamp(0.0, 1.0).toDouble() : 1.0;

  static WindowGeometry? _normalizeWindowGeometry(WindowGeometry? value) =>
      value != null && value.isValid ? value : null;

  static double _parseAudioVolume(Object? raw) => switch (raw) {
    final num value when value.isFinite =>
      value.toDouble().clamp(0.0, 1.0).toDouble(),
    _ => defaultAudioVolume,
  };

  static double? _parseFontSize(Object? raw) => switch (raw) {
    final num value when value.isFinite => _normalizeFontSize(value.toDouble()),
    _ => null,
  };

  static double? _normalizeFontSize(double? value) =>
      value == null || value.isNaN
      ? null
      : value.clamp(minFontSize, maxFontSize).toDouble();

  static int? _parseMaxShaderFps(Object? raw) => switch (raw) {
    final num value when value.isFinite => _normalizeMaxShaderFps(
      value.round(),
    ),
    _ => null,
  };

  static int? _normalizeMaxShaderFps(int? value) =>
      value == null || value <= 0 ? null : value.clamp(15, 240);

  static String? _parseOptionalText(Object? raw) => switch (raw) {
    final String value => _normalizeOptionalText(value),
    _ => null,
  };

  static String? _normalizeOptionalText(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  static UpdateCheckMode _parseUpdateCheckMode(Object? raw) => switch (raw) {
    'daily' => UpdateCheckMode.daily,
    _ => UpdateCheckMode.manual,
  };

  static DateTime? _parseUtcDateTime(Object? raw) => switch (raw) {
    final String value => DateTime.tryParse(value.trim())?.toUtc(),
    _ => null,
  };

  static List<String> _parseStringList(Object? raw, {required bool trim}) =>
      switch (raw) {
        final List<Object?> items =>
          trim
              ? _normalizeTrimmedStrings(_extractStrings(items))
              : _normalizeNonEmptyStrings(_extractStrings(items)),
        _ => const [],
      };

  static List<String> _extractStrings(List<Object?> items) => <String>[
    for (final item in items)
      if (item case final String value) value,
  ];

  static List<String> _normalizeNonEmptyStrings(List<String> values) {
    final filtered = <String>[
      for (final item in values)
        if (item.isNotEmpty) item,
    ];
    return filtered.isEmpty ? const [] : List<String>.unmodifiable(filtered);
  }

  static List<String> _normalizeTrimmedStrings(List<String> values) {
    final filtered = <String>[
      for (final item in values)
        if (item.trim() case final trimmed when trimmed.isNotEmpty) trimmed,
    ];
    return filtered.isEmpty ? const [] : List<String>.unmodifiable(filtered);
  }

  static Map<String, ShaderFrameBudget> _parseShaderFrameBudgets(Object? raw) {
    if (raw is! Map<Object?, Object?>) {
      return const <String, ShaderFrameBudget>{};
    }
    final parsed = <String, ShaderFrameBudget>{
      for (final MapEntry(:key, :value) in raw.entries)
        if (key case final String rawKey when rawKey.trim().isNotEmpty)
          rawKey.trim(): ?ShaderFrameBudget.tryParseWireValue(value),
    };
    return parsed.isEmpty
        ? const <String, ShaderFrameBudget>{}
        : Map<String, ShaderFrameBudget>.unmodifiable(parsed);
  }

  static Map<String, ShaderFrameBudget> _normalizeShaderFrameBudgets(
    Map<String, ShaderFrameBudget> budgets,
  ) {
    if (budgets.isEmpty) return const <String, ShaderFrameBudget>{};
    final normalized = <String, ShaderFrameBudget>{
      for (final MapEntry(:key, :value) in budgets.entries)
        if (key.trim() case final cleanKey when cleanKey.isNotEmpty)
          cleanKey: value,
    };
    return normalized.isEmpty
        ? const <String, ShaderFrameBudget>{}
        : Map<String, ShaderFrameBudget>.unmodifiable(normalized);
  }

  static final RegExp _sha256Pattern = RegExp(r'^[a-fA-F0-9]{64}$');

  static Set<String> _parseHashSet(Object? raw) => switch (raw) {
    final List<Object?> items => _normalizeHashes(_extractStrings(items)),
    _ => const <String>{},
  };

  static Set<String> _normalizeHashes(Iterable<String> hashes) {
    final normalized = <String>{
      for (final item in hashes)
        if (item.trim().toLowerCase() case final clean
            when _sha256Pattern.hasMatch(clean))
          clean,
    };
    return normalized.isEmpty
        ? const <String>{}
        : Set<String>.unmodifiable(normalized);
  }

  static List<KeyChord> _parsePassthroughShortcuts(Object? raw) {
    if (raw is! List<Object?>) return const [];
    final chords = KeyChord.parseAll(_extractStrings(raw)).chords;
    return chords.isEmpty ? const [] : List<KeyChord>.unmodifiable(chords);
  }

  static List<KeyChord> _normalizePassthroughShortcuts(List<KeyChord> chords) {
    if (chords.isEmpty) return const [];
    final seen = <KeyChord>{};
    final unique = <KeyChord>[
      for (final chord in chords)
        if (seen.add(chord)) chord,
    ];
    return List<KeyChord>.unmodifiable(unique);
  }

  static bool _parseBool(Object? raw, {required bool fallback}) =>
      switch (raw) {
        final bool value => value,
        _ => fallback,
      };

  static int _parseClampedInt(
    Object? raw, {
    required int fallback,
    required int min,
    required int max,
  }) => switch (raw) {
    final num n when n.isFinite => n.round().clamp(min, max),
    _ => fallback,
  };

  DateTime? get _normalizedCheckUtc => lastUpdateCheckUtc?.toUtc();

  /// Serializes this preference set as a JSON object string.
  String toJsonString() {
    final cleanFontFamily = sanitizeFontFamily(fontFamily);
    final wireFontSource = cleanFontFamily == null || fontSource == .bundled
        ? null
        : fontSource.wireName;
    return jsonEncode(<String, Object?>{
      'audioMuted': audioMuted,
      'audioVolume': audioVolume,
      'autoHideSingleTab': autoHideSingleTab,
      'macosOptionAsAlt': macosOptionAsAlt,
      'fontSize': ?fontSize,
      'fontFamily': ?cleanFontFamily,
      'fontSource': ?wireFontSource,
      'shellExecutable': ?shellExecutable,
      if (shellArguments.isNotEmpty) 'shellArguments': shellArguments,
      'loginShell': loginShell,
      'updateCheckMode': updateCheckMode.name,
      'includePrereleases': includePrereleases,
      'lastUpdateCheckUtc': ?_normalizedCheckUtc?.toIso8601String(),
      'skippedUpdateVersion': ?skippedUpdateVersion,
      'lastSeenWhatsNewVersion': ?lastSeenWhatsNewVersion,
      'lastReleaseTagEtag': ?lastReleaseTagEtag,
      if (cachedReleaseTags.isNotEmpty) 'cachedReleaseTags': cachedReleaseTags,
      'backgroundImagePath': ?backgroundImagePath,
      if (backgroundShaderPaths.isNotEmpty)
        'backgroundShaderPaths': backgroundShaderPaths,
      if (foregroundShaderPaths.isNotEmpty)
        'foregroundShaderPaths': foregroundShaderPaths,
      'shaderAnimationMode': shaderAnimationMode.wireName,
      'shaderBackendOverride': ?shaderBackendOverride?.wireName,
      'customShaderProfileJson': ?customShaderProfileJson,
      'shaderFrameBudgets': ?_encodeShaderFrameBudgets(),
      if (showPerfHud) 'showPerfHud': true,
      if (gpuDriverPreference != GpuDriverPreference.auto)
        'gpuDriverPreference': gpuDriverPreference.wireName,
      'maxShaderFps': ?maxShaderFps,
      'localCliShaderPolicy': localCliShaderPolicy.wireName,
      'remoteCliShaderPolicy': remoteCliShaderPolicy.wireName,
      'cliFullPaneShaderMode': cliFullPaneShaderMode.wireName,
      if (trustedCliShaderHashes.isNotEmpty)
        'trustedCliShaderHashes': [...trustedCliShaderHashes]..sort(),
      'metaKeyMode': metaKeyMode.wireName,
      'passthroughShortcuts': [
        for (final chord in passthroughShortcuts) chord.toCanonicalString(),
      ],
      'kittyTempFileMedium': kittyTempFileMedium,
      'kittyFileMedium': kittyFileMedium,
      'kittySharedMemoryMedium': kittySharedMemoryMedium,
      if (kittyGpuCacheImages != defaultKittyGpuCacheImages)
        'kittyGpuCacheImages': effectiveKittyGpuCacheImages,
      if (kittyGpuCacheMiB != defaultKittyGpuCacheMiB)
        'kittyGpuCacheMiB': kittyGpuCacheMiB.clamp(
          minKittyGpuCacheMiB,
          maxKittyGpuCacheMiB,
        ),
      if (ptyReadBufferKiB != defaultPtyReadBufferKiB)
        'ptyReadBufferKiB': ptyReadBufferKiB.clamp(
          minPtyReadBufferKiB,
          maxPtyReadBufferKiB,
        ),
      if (effectiveScrollbackLines != defaultScrollbackLines)
        'scrollbackLines': effectiveScrollbackLines,
      'localClipboardWrite': localClipboardWrite,
      'localClipboardRead': localClipboardRead,
      if (windowStartupPolicy != WindowStartupPolicy.rememberLast)
        'windowStartupPolicy': windowStartupPolicy.wireName,
      if (linuxWindowDecorationMode != LinuxWindowDecorationMode.integrated)
        'linuxWindowDecorationMode': linuxWindowDecorationMode.wireName,
      if (windowsWindowDecorationMode != WindowsWindowDecorationMode.integrated)
        'windowsWindowDecorationMode': windowsWindowDecorationMode.wireName,
      'lastWindowGeometry': ?lastWindowGeometry?.toJson(),
      'customWindowGeometry': ?customWindowGeometry?.toJson(),
      ..._tabColorJsonEntries(),
      ..._tabShaderJsonEntries(),
      ..._themeJsonEntries(),
    });
  }

  Map<String, String>? _encodeShaderFrameBudgets() {
    if (shaderFrameBudgets.isEmpty) return null;
    return <String, String>{
      for (final MapEntry(:key, :value) in shaderFrameBudgets.entries)
        key: value.wireValue,
    };
  }

  Map<String, Object?> _tabColorJsonEntries() => <String, Object?>{
    if (tabColorPalette != TabColorPalette.defaults)
      'tabColorPalette': tabColorPalette.toJsonMap(),
    if (tabColorOpacity < 1.0)
      'tabColorOpacity': _normalizeOpacity(tabColorOpacity),
    if (!tabAutoColorRules.isEmpty)
      'tabAutoColorRules': tabAutoColorRules.toJsonMap(),
    if (tabAutoColorMode != TabAutoColorMode.live)
      'tabAutoColorMode': tabAutoColorMode.wireName,
  };

  Map<String, Object?> _tabShaderJsonEntries() => <String, Object?>{
    if (tabAutoShaderRules.isNotEmpty)
      'tabAutoShaderRules': tabAutoShaderRules.toJsonList(),
    if (tabAutoShaderMode != TabAutoMatchMode.live)
      'tabAutoShaderMode': tabAutoShaderMode.wireName,
  };

  Map<String, Object?> _themeJsonEntries() => <String, Object?>{
    if (cachedDarkTheme case final dark?)
      'cachedDarkTheme': encodeTerminalColorThemeJson(dark),
    if (cachedLightTheme case final light?)
      'cachedLightTheme': encodeTerminalColorThemeJson(light),
    if (themeSortMode != .visualGroups) 'themeSortMode': themeSortMode.wireName,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is FtermPreferences &&
          other.audioMuted == audioMuted &&
          other.audioVolume == audioVolume &&
          other.autoHideSingleTab == autoHideSingleTab &&
          other.macosOptionAsAlt == macosOptionAsAlt &&
          other.fontSize == fontSize &&
          other.fontFamily == fontFamily &&
          other.fontSource == fontSource &&
          other.shellExecutable == shellExecutable &&
          listEquals(other.shellArguments, shellArguments) &&
          other.loginShell == loginShell &&
          other.updateCheckMode == updateCheckMode &&
          other.includePrereleases == includePrereleases &&
          other._normalizedCheckUtc == _normalizedCheckUtc &&
          other.skippedUpdateVersion == skippedUpdateVersion &&
          other.lastSeenWhatsNewVersion == lastSeenWhatsNewVersion &&
          other.lastReleaseTagEtag == lastReleaseTagEtag &&
          listEquals(other.cachedReleaseTags, cachedReleaseTags) &&
          other.backgroundImagePath == backgroundImagePath &&
          listEquals(other.backgroundShaderPaths, backgroundShaderPaths) &&
          listEquals(other.foregroundShaderPaths, foregroundShaderPaths) &&
          other.shaderAnimationMode == shaderAnimationMode &&
          other.shaderBackendOverride == shaderBackendOverride &&
          other.customShaderProfileJson == customShaderProfileJson &&
          mapEquals(other.shaderFrameBudgets, shaderFrameBudgets) &&
          other.showPerfHud == showPerfHud &&
          other.gpuDriverPreference == gpuDriverPreference &&
          other.maxShaderFps == maxShaderFps &&
          other.localCliShaderPolicy == localCliShaderPolicy &&
          other.remoteCliShaderPolicy == remoteCliShaderPolicy &&
          other.cliFullPaneShaderMode == cliFullPaneShaderMode &&
          setEquals(other.trustedCliShaderHashes, trustedCliShaderHashes) &&
          other.metaKeyMode == metaKeyMode &&
          listEquals(other.passthroughShortcuts, passthroughShortcuts) &&
          other.kittyTempFileMedium == kittyTempFileMedium &&
          other.kittyFileMedium == kittyFileMedium &&
          other.kittySharedMemoryMedium == kittySharedMemoryMedium &&
          other.kittyGpuCacheImages == kittyGpuCacheImages &&
          other.kittyGpuCacheMiB == kittyGpuCacheMiB &&
          other.ptyReadBufferKiB == ptyReadBufferKiB &&
          other.scrollbackLines == scrollbackLines &&
          other.localClipboardWrite == localClipboardWrite &&
          other.localClipboardRead == localClipboardRead &&
          other.windowStartupPolicy == windowStartupPolicy &&
          other.linuxWindowDecorationMode == linuxWindowDecorationMode &&
          other.windowsWindowDecorationMode == windowsWindowDecorationMode &&
          other.lastWindowGeometry == lastWindowGeometry &&
          other.customWindowGeometry == customWindowGeometry &&
          other.tabColorPalette == tabColorPalette &&
          other.tabColorOpacity == tabColorOpacity &&
          other.tabAutoColorRules == tabAutoColorRules &&
          other.tabAutoColorMode == tabAutoColorMode &&
          other.tabAutoShaderRules == tabAutoShaderRules &&
          other.tabAutoShaderMode == tabAutoShaderMode &&
          other.cachedDarkTheme == cachedDarkTheme &&
          other.cachedLightTheme == cachedLightTheme &&
          other.themeSortMode == themeSortMode;

  @override
  int get hashCode => Object.hashAll(<Object?>[
    audioMuted,
    audioVolume,
    autoHideSingleTab,
    macosOptionAsAlt,
    fontSize,
    fontFamily,
    fontSource,
    shellExecutable,
    Object.hashAll(shellArguments),
    loginShell,
    updateCheckMode,
    includePrereleases,
    _normalizedCheckUtc,
    skippedUpdateVersion,
    lastSeenWhatsNewVersion,
    lastReleaseTagEtag,
    Object.hashAll(cachedReleaseTags),
    backgroundImagePath,
    Object.hashAll(backgroundShaderPaths),
    Object.hashAll(foregroundShaderPaths),
    shaderAnimationMode,
    shaderBackendOverride,
    customShaderProfileJson,
    Object.hashAllUnordered(<int>[
      for (final MapEntry(:key, :value) in shaderFrameBudgets.entries)
        Object.hash(key, value),
    ]),
    showPerfHud,
    gpuDriverPreference,
    maxShaderFps,
    localCliShaderPolicy,
    remoteCliShaderPolicy,
    cliFullPaneShaderMode,
    Object.hashAllUnordered(trustedCliShaderHashes),
    metaKeyMode,
    Object.hashAll(passthroughShortcuts),
    kittyTempFileMedium,
    kittyFileMedium,
    kittySharedMemoryMedium,
    kittyGpuCacheImages,
    kittyGpuCacheMiB,
    ptyReadBufferKiB,
    scrollbackLines,
    localClipboardWrite,
    localClipboardRead,
    windowStartupPolicy,
    linuxWindowDecorationMode,
    windowsWindowDecorationMode,
    lastWindowGeometry,
    customWindowGeometry,
    tabColorPalette,
    tabColorOpacity,
    tabAutoColorRules,
    tabAutoColorMode,
    tabAutoShaderRules,
    tabAutoShaderMode,
    cachedDarkTheme,
    cachedLightTheme,
    themeSortMode,
  ]);
}

/// Relay connection credentials persisted in `0600` desktop storage (or
/// tab-scoped `window.sessionStorage` on Web, scoped to the matching relay URL)
/// when the user connects to a relay from the UI or configures caster sharing.
@immutable
final class RelayCredentials {
  /// Empty credentials placeholder.
  static const RelayCredentials empty = RelayCredentials();

  /// Saved `/v1/client` WebSocket URL string, if configured.
  final String serverUrl;

  /// Saved viewer bearer token.
  final String clientToken;

  /// Saved caster bearer token used when publishing local shells.
  final String casterToken;

  /// Saved Cloud Run IAP service account email (`gcloud` signing mode).
  final String iapServiceAccount;

  /// Saved Cloud Run IAP service account JSON key file path (local signing mode).
  final String iapKeyFilePath;

  /// Optional custom `gcloud` executable path override for IAP signing.
  final String gcloudPath;

  /// Optional extra environment variables passed to the `gcloud` IAP signing
  /// subprocess (e.g. `CLOUDSDK_CONTEXT_AWARE_*` or `HTTPS_PROXY`).
  final Map<String, String> gcloudEnvironment;

  /// Saved custom PEM CA certificate path for desktop `wss://` connections.
  final String tlsCaPath;

  /// Whether relay auto-connection is explicitly disabled while preserving
  /// saved relay settings.
  final bool disabled;

  /// Creates an immutable [RelayCredentials] value.
  ///
  /// Callers supplying a non-empty [gcloudEnvironment] must pass an unmodifiable
  /// or never-mutated map with keys satisfying
  /// [EnvironmentOverrides.isValidName] and values satisfying
  /// [EnvironmentOverrides.isValidValue].
  const RelayCredentials({
    this.serverUrl = '',
    this.clientToken = '',
    this.casterToken = '',
    this.iapServiceAccount = '',
    this.iapKeyFilePath = '',
    this.gcloudPath = '',
    this.gcloudEnvironment = const <String, String>{},
    this.tlsCaPath = '',
    this.disabled = false,
  });

  /// Whether any saved relay URL, token, IAP, or TLS CA setting is populated.
  bool get hasConfiguration =>
      serverUrl.isNotEmpty ||
      clientToken.isNotEmpty ||
      casterToken.isNotEmpty ||
      iapServiceAccount.isNotEmpty ||
      iapKeyFilePath.isNotEmpty ||
      gcloudPath.isNotEmpty ||
      gcloudEnvironment.isNotEmpty ||
      tlsCaPath.isNotEmpty;

  /// Whether all credential fields are empty and [disabled] is `false`.
  bool get isEmpty => !hasConfiguration && !disabled;

  /// Returns a copy with [disabled] updated.
  RelayCredentials copyWith({bool? disabled}) => RelayCredentials(
    serverUrl: serverUrl,
    clientToken: clientToken,
    casterToken: casterToken,
    iapServiceAccount: iapServiceAccount,
    iapKeyFilePath: iapKeyFilePath,
    gcloudPath: gcloudPath,
    gcloudEnvironment: gcloudEnvironment,
    tlsCaPath: tlsCaPath,
    disabled: disabled ?? this.disabled,
  );

  /// Decodes [RelayCredentials] from JSON string [raw], returning [empty] when
  /// missing or malformed.
  factory RelayCredentials.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return empty;
      return RelayCredentials(
        serverUrl: _readString(decoded['serverUrl']),
        clientToken: _readString(decoded['clientToken']),
        casterToken: _readString(decoded['casterToken']),
        iapServiceAccount: _readString(decoded['iapServiceAccount']),
        iapKeyFilePath: _readString(decoded['iapKeyFilePath']),
        gcloudPath: _readString(decoded['gcloudPath']),
        gcloudEnvironment: _readEnvironmentMap(decoded['gcloudEnvironment']),
        tlsCaPath: _readString(decoded['tlsCaPath']),
        disabled: decoded['disabled'] == true,
      );
    } on Object {
      return empty;
    }
  }

  static String _readString(Object? raw) => raw is String ? raw : '';

  static Map<String, String> _readEnvironmentMap(Object? raw) {
    if (raw is! Map<Object?, Object?> || raw.isEmpty) {
      return const <String, String>{};
    }
    final parsed = <String, String>{};
    for (final MapEntry(:key, :value) in raw.entries) {
      if (key is! String || value is! String) continue;
      if (!EnvironmentOverrides.isValidName(key) ||
          !EnvironmentOverrides.isValidValue(value)) {
        continue;
      }
      parsed[key] = value;
    }
    return parsed.isEmpty
        ? const <String, String>{}
        : Map<String, String>.unmodifiable(parsed);
  }

  /// Serializes these relay credentials as a JSON object string.
  String toJsonString() {
    final validEnv = _readEnvironmentMap(gcloudEnvironment);
    return jsonEncode(<String, Object?>{
      'serverUrl': serverUrl,
      'clientToken': clientToken,
      'casterToken': casterToken,
      if (iapServiceAccount.isNotEmpty) 'iapServiceAccount': iapServiceAccount,
      if (iapKeyFilePath.isNotEmpty) 'iapKeyFilePath': iapKeyFilePath,
      if (gcloudPath.isNotEmpty) 'gcloudPath': gcloudPath,
      if (validEnv.isNotEmpty) 'gcloudEnvironment': validEnv,
      if (tlsCaPath.isNotEmpty) 'tlsCaPath': tlsCaPath,
      if (disabled) 'disabled': true,
    });
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is RelayCredentials &&
          other.serverUrl == serverUrl &&
          other.clientToken == clientToken &&
          other.casterToken == casterToken &&
          other.iapServiceAccount == iapServiceAccount &&
          other.iapKeyFilePath == iapKeyFilePath &&
          other.gcloudPath == gcloudPath &&
          mapEquals(other.gcloudEnvironment, gcloudEnvironment) &&
          other.tlsCaPath == tlsCaPath &&
          other.disabled == disabled;

  @override
  int get hashCode => Object.hash(
    serverUrl,
    clientToken,
    casterToken,
    iapServiceAccount,
    iapKeyFilePath,
    gcloudPath,
    Object.hashAllUnordered([
      for (final MapEntry(:key, :value) in gcloudEnvironment.entries)
        Object.hash(key, value),
    ]),
    tlsCaPath,
    disabled,
  );
}

/// Writes [entries] in one coalesced batch when [storage] supports
/// [BatchSettingsStorage], falling back to sequential [SettingsStorage.setItem].
void saveStoredBatch(SettingsStorage storage, Map<String, String> entries) {
  if (entries.isEmpty) return;
  if (entries.length == 1) {
    final entry = entries.entries.first;
    storage.setItem(entry.key, entry.value);
    return;
  }
  if (storage case final BatchSettingsStorage batch) {
    batch.setItems(entries);
    return;
  }
  for (final MapEntry(:key, :value) in entries.entries) {
    storage.setItem(key, value);
  }
}

/// Loads [CastWorkspaceSettings] from [storage] (falling back to
/// [defaultDockPosition] when no stored settings exist or JSON is malformed).
CastWorkspaceSettings loadStoredSettings(
  SettingsStorage storage, {
  DockPosition defaultDockPosition = .top,
}) => CastWorkspaceSettings.fromJsonString(
  storage.getItem(castSettingsStorageKey),
  defaultDockPosition: defaultDockPosition,
);

/// Writes [settings] as JSON to [storage] under [castSettingsStorageKey].
void saveStoredSettings(
  SettingsStorage storage,
  CastWorkspaceSettings settings,
) => storage.setItem(castSettingsStorageKey, settings.toJsonString());

/// Loads [FtermPreferences] from [storage].
FtermPreferences loadStoredPreferences(SettingsStorage storage) =>
    FtermPreferences.fromJsonString(
      storage.getItem(ftermPreferencesStorageKey),
    );

/// Writes [preferences] as JSON to [storage].
void saveStoredPreferences(
  SettingsStorage storage,
  FtermPreferences preferences,
) => storage.setItem(ftermPreferencesStorageKey, preferences.toJsonString());

/// Loads [RelayCredentials] from [storage].
RelayCredentials loadStoredRelayCredentials(SettingsStorage storage) =>
    RelayCredentials.fromJsonString(
      storage.getItem(ftermRelayCredentialsStorageKey),
    );

/// Writes [credentials] as JSON to [storage] (`0600` POSIX file on desktop,
/// tab-scoped `window.sessionStorage` on Web).
void saveStoredRelayCredentials(
  SettingsStorage storage,
  RelayCredentials credentials,
) => storage.setItem(
  ftermRelayCredentialsStorageKey,
  credentials.toJsonString(),
);

/// Loads the `v2` [RelayConnectionsStore] from [storage].
///
/// Only when `fterm.relay_connections.v2` is absent (`null`) does this migrate
/// a legacy `fterm.relay_credentials.v1` record into a single profile. Corrupt
/// or empty `v2` payloads never fall back to `v1`.
RelayConnectionsStore loadStoredRelayConnections(SettingsStorage storage) {
  final rawV2 = storage.getItem(ftermRelayConnectionsStorageKey);
  if (rawV2 != null) {
    return RelayConnectionsStore.fromJsonString(rawV2);
  }
  final legacy = loadStoredRelayCredentials(storage);
  final hasRelayTarget =
      legacy.serverUrl.trim().isNotEmpty ||
      legacy.clientToken.isNotEmpty ||
      legacy.casterToken.isNotEmpty ||
      legacy.iapServiceAccount.isNotEmpty ||
      legacy.iapKeyFilePath.isNotEmpty ||
      legacy.tlsCaPath.isNotEmpty;
  if (!hasRelayTarget) return RelayConnectionsStore.empty;
  final rawUrl = legacy.serverUrl.trim().isNotEmpty
      ? legacy.serverUrl.trim()
      : defaultClientServerUrl;
  final Uri parsedUri;
  try {
    parsedUri = Uri.parse(rawUrl);
  } on FormatException {
    return RelayConnectionsStore.empty;
  }
  if (!parsedUri.hasScheme || parsedUri.host.isEmpty) {
    return RelayConnectionsStore.empty;
  }
  final RelayConnectionProfile normalized;
  try {
    normalized = RelayConnectionProfile(
      id: migratedDefaultRelayConnectionId,
      name: '',
      serverUrl: rawUrl,
      clientToken: legacy.clientToken,
      casterToken: legacy.casterToken,
      iap: RelayIapConfig(
        serviceAccount: legacy.iapServiceAccount,
        keyFilePath: legacy.iapKeyFilePath,
        gcloudPath: legacy.gcloudPath,
        gcloudEnvironment: legacy.gcloudEnvironment,
      ),
      tlsCaPath: legacy.tlsCaPath,
      autoConnect: !legacy.disabled,
    ).normalized();
  } on FormatException {
    return RelayConnectionsStore.empty;
  }
  return RelayConnectionsStore(
    connections: List<RelayConnectionProfile>.unmodifiable([normalized]),
    defaultShareConnectionId: normalized.isShareCapable ? normalized.id : null,
  );
}

/// Writes [store] as `v2` JSON to [storage] (`0600` POSIX file on desktop,
/// tab-scoped `window.sessionStorage` on Web).
void saveStoredRelayConnections(
  SettingsStorage storage,
  RelayConnectionsStore store,
) => storage.setItem(ftermRelayConnectionsStorageKey, store.toJsonString());

/// Overwrites legacy `fterm.relay_credentials.v1` with [RelayCredentials.empty].
void clearLegacyRelayCredentials(SettingsStorage storage) =>
    saveStoredRelayCredentials(storage, RelayCredentials.empty);

/// [RelayConnectionsPersistence] adapter backed by [SettingsStorage].
final class SettingsStorageRelayPersistence
    implements RelayConnectionsPersistence {
  final SettingsStorage _storage;

  /// Creates a persistence adapter over [_storage].
  const SettingsStorageRelayPersistence(this._storage);

  @override
  RelayConnectionsStore load() => loadStoredRelayConnections(_storage);

  @override
  void save(RelayConnectionsStore store) =>
      saveStoredRelayConnections(_storage, store);

  @override
  void clearLegacyCredentials() => clearLegacyRelayCredentials(_storage);
}

final class _LeafBudget {
  int remaining;

  _LeafBudget(this.remaining);

  bool consumeLeaf() {
    if (remaining <= 0) return false;
    remaining -= 1;
    return true;
  }
}

/// Serializable binary split-tree node persisted for Web workspace resume.
sealed class WebResumeSplitNode {
  static const int _maxDecodeDepth = 32;

  /// Maximum total leaf panes permitted when decoding a single tab split tree.
  static const int maxDecodedLeaves = 32;

  /// Creates an immutable resume split node.
  const WebResumeSplitNode();

  /// In-order list of remote session identifiers referenced by leaf panes.
  List<String> get sessionIds {
    final ids = <String>[];
    _collectSessionIds(this, ids);
    return List<String>.unmodifiable(ids);
  }

  /// Serializes this node as a JSON-compatible map.
  Map<String, Object?> toJsonMap();

  /// Decodes a [WebResumeSplitNode] from untrusted JSON [raw], returning `null`
  /// when malformed, exceeding maximum nesting depth, or exceeding
  /// [maxDecodedLeaves] total leaves.
  static WebResumeSplitNode? tryFromJson(Object? raw) =>
      _tryFromJson(raw, depth: 0, budget: _LeafBudget(maxDecodedLeaves));

  static WebResumeSplitNode? _tryFromJson(
    Object? raw, {
    required int depth,
    required _LeafBudget budget,
  }) {
    if (depth > _maxDecodeDepth || raw is! Map<Object?, Object?>) return null;
    return switch (raw['type']) {
      'leaf' => _decodeLeaf(raw['sessionId'], budget),
      'split' => _decodeSplit(raw, depth, budget),
      _ => null,
    };
  }

  static WebResumePaneLeaf? _decodeLeaf(
    Object? rawSessionId,
    _LeafBudget budget,
  ) {
    if (!budget.consumeLeaf() || rawSessionId is! String) return null;
    final trimmed = rawSessionId.trim();
    return trimmed.isEmpty ? null : WebResumePaneLeaf(trimmed);
  }

  static WebResumeSplitBranch? _decodeSplit(
    Map<Object?, Object?> raw,
    int depth,
    _LeafBudget budget,
  ) {
    final axis = switch (raw['axis']) {
      'horizontal' => SplitAxis.horizontal,
      'vertical' => SplitAxis.vertical,
      _ => null,
    };
    if (axis == null) return null;
    final first = _tryFromJson(raw['first'], depth: depth + 1, budget: budget);
    if (first == null) return null;
    final second = _tryFromJson(
      raw['second'],
      depth: depth + 1,
      budget: budget,
    );
    if (second == null) return null;
    final ratioRaw = raw['ratio'];
    final ratio = ratioRaw is num && ratioRaw.isFinite
        ? SplitTreeNode.clampRatio(ratioRaw.toDouble())
        : 0.5;
    return WebResumeSplitBranch(
      axis: axis,
      ratio: ratio,
      first: first,
      second: second,
    );
  }

  static void _collectSessionIds(WebResumeSplitNode node, List<String> out) {
    switch (node) {
      case WebResumePaneLeaf(:final sessionId):
        out.add(sessionId);
      case WebResumeSplitBranch(:final first, :final second):
        _collectSessionIds(first, out);
        _collectSessionIds(second, out);
    }
  }
}

/// Leaf pane entry in a [WebTabResumeState] referencing a remote [sessionId].
final class WebResumePaneLeaf extends WebResumeSplitNode {
  /// Remote relay session identifier displayed in this pane.
  final String sessionId;

  /// Creates an immutable leaf entry for [sessionId].
  const WebResumePaneLeaf(this.sessionId);

  @override
  Map<String, Object?> toJsonMap() => <String, Object?>{
    'type': 'leaf',
    'sessionId': sessionId,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebResumePaneLeaf && other.sessionId == sessionId;

  @override
  int get hashCode => sessionId.hashCode;
}

/// Binary split container in a [WebTabResumeState].
final class WebResumeSplitBranch extends WebResumeSplitNode {
  /// Division axis (`horizontal` = left|right, `vertical` = top/bottom).
  final SplitAxis axis;

  /// Fraction of space allocated to [first] in `[0.1, 0.9]`.
  final double ratio;

  /// Left or top child subtree.
  final WebResumeSplitNode first;

  /// Right or bottom child subtree.
  final WebResumeSplitNode second;

  /// Creates an immutable split branch with clamped [ratio].
  WebResumeSplitBranch({
    required this.axis,
    double ratio = 0.5,
    required this.first,
    required this.second,
  }) : ratio = SplitTreeNode.clampRatio(ratio);

  @override
  Map<String, Object?> toJsonMap() => <String, Object?>{
    'type': 'split',
    'axis': axis.name,
    'ratio': ratio,
    'first': first.toJsonMap(),
    'second': second.toJsonMap(),
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebResumeSplitBranch &&
          other.axis == axis &&
          other.ratio == ratio &&
          other.first == first &&
          other.second == second;

  @override
  int get hashCode => Object.hash(axis, ratio, first, second);
}

/// Persisted Web workspace tab layout state captured across same-tab reloads.
final class WebTabResumeState {
  /// Root split-tree layout node for this tab.
  final WebResumeSplitNode root;

  /// Zero-based index of the focused leaf pane within [root].
  final int focusedLeafIndex;

  /// Optional user-pinned custom tab title.
  final String? pinnedTitle;

  /// Optional palette color / group name assigned to this tab.
  final String? colorName;

  /// Optional fallback or direct packed ARGB color assigned to this tab.
  final int? customColorArgb;

  /// Whether the user explicitly cleared this tab's color to suppress auto-color.
  final bool colorExplicitlyCleared;

  /// Optional manually pinned shader specification for this tab.
  final TabShaderSpec? pinnedShader;

  /// Whether the user explicitly cleared this tab's shader to suppress
  /// auto-shader rules.
  final bool shaderExplicitlyCleared;

  /// Creates an immutable [WebTabResumeState].
  const WebTabResumeState({
    required this.root,
    this.focusedLeafIndex = 0,
    this.pinnedTitle,
    this.colorName,
    this.customColorArgb,
    this.colorExplicitlyCleared = false,
    this.pinnedShader,
    this.shaderExplicitlyCleared = false,
  });

  /// Ordered remote session identifiers referenced by this tab's leaf panes.
  List<String> get sessionIds => root.sessionIds;

  /// Decodes a [WebTabResumeState] from untrusted JSON [raw], returning `null`
  /// when malformed.
  static WebTabResumeState? tryFromJson(Object? raw) {
    if (raw is! Map<Object?, Object?>) return null;
    final root = WebResumeSplitNode.tryFromJson(raw['root']);
    if (root == null) return null;
    final focusRaw = raw['focusedLeafIndex'];
    final focusIdx = focusRaw is num && focusRaw.isFinite
        ? focusRaw.toInt().clamp(0, root.sessionIds.length - 1)
        : 0;
    final pinnedRaw = raw['pinnedTitle'];
    final pinned = pinnedRaw is String && pinnedRaw.trim().isNotEmpty
        ? pinnedRaw.trim()
        : null;
    final colorNameRaw = raw['colorName'];
    final colorName = colorNameRaw is String
        ? TabColorPalette.normalizeName(colorNameRaw)
        : null;
    final customColorRaw = raw['customColor'];
    final customColorArgb = customColorRaw is String
        ? TabColorPalette.tryParseHexColor(customColorRaw)
        : null;
    final pinnedShader = TabShaderSpec.tryFromJson(raw['pinnedShader']);
    return WebTabResumeState(
      root: root,
      focusedLeafIndex: focusIdx,
      pinnedTitle: pinned,
      colorName: colorName,
      customColorArgb: customColorArgb,
      colorExplicitlyCleared: raw['colorExplicitlyCleared'] == true,
      pinnedShader: pinnedShader,
      shaderExplicitlyCleared: raw['shaderExplicitlyCleared'] == true,
    );
  }

  /// Serializes this tab state as a JSON-compatible map.
  Map<String, Object?> toJsonMap() => <String, Object?>{
    'root': root.toJsonMap(),
    if (focusedLeafIndex != 0) 'focusedLeafIndex': focusedLeafIndex,
    'pinnedTitle': ?pinnedTitle,
    'colorName': ?colorName,
    if (customColorArgb case final argb?)
      'customColor': TabColorPalette.formatHexColor(argb),
    if (colorExplicitlyCleared) 'colorExplicitlyCleared': true,
    'pinnedShader': ?pinnedShader?.toJsonMap(),
    if (shaderExplicitlyCleared) 'shaderExplicitlyCleared': true,
  };

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebTabResumeState &&
          other.root == root &&
          other.focusedLeafIndex == focusedLeafIndex &&
          other.pinnedTitle == pinnedTitle &&
          other.colorName == colorName &&
          other.customColorArgb == customColorArgb &&
          other.colorExplicitlyCleared == colorExplicitlyCleared &&
          other.pinnedShader == pinnedShader &&
          other.shaderExplicitlyCleared == shaderExplicitlyCleared;

  @override
  int get hashCode => Object.hash(
    root,
    focusedLeafIndex,
    pinnedTitle,
    colorName,
    customColorArgb,
    colorExplicitlyCleared,
    pinnedShader,
    shaderExplicitlyCleared,
  );
}

/// Tab-scoped snapshot of open remote sessions, split trees, active tab, and
/// dismissed remote sessions persisted in `window.sessionStorage` on Web.
final class WebWorkspaceResumeSnapshot {
  /// Empty snapshot placeholder.
  static const WebWorkspaceResumeSnapshot empty = WebWorkspaceResumeSnapshot();

  /// Maximum number of tabs decoded from an untrusted resume snapshot.
  static const int maxDecodedTabs = 64;

  /// Relay `/v1/client` WebSocket URL string this snapshot was captured from.
  final String serverUrl;

  /// Ordered open tabs and their binary split layouts.
  final List<WebTabResumeState> tabs;

  /// Active tab index (`0` when [tabs] is empty).
  final int activeTabIndex;

  /// Remote session identifiers explicitly closed by the user.
  final Set<String> dismissedSessionIds;

  /// Creates an immutable [WebWorkspaceResumeSnapshot].
  const WebWorkspaceResumeSnapshot({
    this.serverUrl = '',
    this.tabs = const <WebTabResumeState>[],
    this.activeTabIndex = 0,
    this.dismissedSessionIds = const <String>{},
  });

  /// Whether no tabs or dismissed sessions are recorded.
  bool get isEmpty => tabs.isEmpty && dismissedSessionIds.isEmpty;

  /// Decodes [WebWorkspaceResumeSnapshot] from JSON string [raw], returning
  /// [empty] when missing or malformed.
  factory WebWorkspaceResumeSnapshot.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) return empty;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<Object?, Object?>) return empty;
      return _decodeSnapshotMap(decoded);
    } on Object {
      return empty;
    }
  }

  static WebWorkspaceResumeSnapshot _decodeSnapshotMap(
    Map<Object?, Object?> decoded,
  ) {
    final parsedTabs = _parseTabs(decoded['tabs']);
    final dismissed = _parseDismissedIds(decoded['dismissedSessionIds']);
    if (parsedTabs.isEmpty && dismissed.isEmpty) return empty;
    final serverUrl = switch (decoded['serverUrl']) {
      final String value => value.trim(),
      _ => '',
    };
    return WebWorkspaceResumeSnapshot(
      serverUrl: serverUrl,
      tabs: List<WebTabResumeState>.unmodifiable(parsedTabs),
      activeTabIndex: _parseActiveTabIndex(
        decoded['activeTabIndex'],
        parsedTabs.length,
      ),
      dismissedSessionIds: Set<String>.unmodifiable(dismissed),
    );
  }

  static List<WebTabResumeState> _parseTabs(Object? raw) {
    if (raw is! List<Object?>) return const <WebTabResumeState>[];
    final parsed = <WebTabResumeState>[];
    for (final entry in raw) {
      if (parsed.length >= maxDecodedTabs) break;
      final tab = WebTabResumeState.tryFromJson(entry);
      if (tab != null) {
        parsed.add(tab);
      }
    }
    return parsed;
  }

  static Set<String> _parseDismissedIds(Object? raw) => switch (raw) {
    final List<Object?> items => <String>{
      for (final entry in items)
        if (entry is String && entry.trim().isNotEmpty) entry.trim(),
    },
    _ => const <String>{},
  };

  static int _parseActiveTabIndex(Object? raw, int tabCount) {
    if (tabCount <= 0) return 0;
    return raw is num && raw.isFinite ? raw.toInt().clamp(0, tabCount - 1) : 0;
  }

  /// Serializes this snapshot as a JSON object string.
  String toJsonString() => jsonEncode(<String, Object?>{
    if (serverUrl.isNotEmpty) 'serverUrl': serverUrl,
    'tabs': [for (final tab in tabs) tab.toJsonMap()],
    'activeTabIndex': tabs.isEmpty
        ? 0
        : activeTabIndex.clamp(0, tabs.length - 1),
    if (dismissedSessionIds.isNotEmpty)
      'dismissedSessionIds': [...dismissedSessionIds]..sort(),
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is WebWorkspaceResumeSnapshot &&
          other.serverUrl == serverUrl &&
          listEquals(other.tabs, tabs) &&
          other.activeTabIndex == activeTabIndex &&
          setEquals(other.dismissedSessionIds, dismissedSessionIds);

  @override
  int get hashCode => Object.hash(
    serverUrl,
    Object.hashAll(tabs),
    activeTabIndex,
    Object.hashAllUnordered(dismissedSessionIds),
  );
}

/// Loads [WebWorkspaceResumeSnapshot] from [storage] (`window.sessionStorage`
/// on Web; returns [WebWorkspaceResumeSnapshot.empty] on desktop/missing data).
WebWorkspaceResumeSnapshot loadWebWorkspaceResumeSnapshot(
  SettingsStorage storage,
) => WebWorkspaceResumeSnapshot.fromJsonString(
  storage.getItem(ftermWebWorkspaceResumeStorageKey),
);

/// Writes [snapshot] as JSON to [storage] under
/// [ftermWebWorkspaceResumeStorageKey].
void saveWebWorkspaceResumeSnapshot(
  SettingsStorage storage,
  WebWorkspaceResumeSnapshot snapshot,
) =>
    storage.setItem(ftermWebWorkspaceResumeStorageKey, snapshot.toJsonString());

/// Coalesces rapid [CastWorkspaceSettings] and [FtermPreferences] mutations:
/// persists immediately when idle, or coalesces rapid updates into one trailing
/// write per [cooldown] window.
final class ThrottledSettingsSaver {
  final SettingsStorage _storage;

  /// Minimum interval between consecutive throttled writes.
  final Duration cooldown;

  late final _ThrottledWriteChannel<CastWorkspaceSettings> _settingsChannel =
      _ThrottledWriteChannel<CastWorkspaceSettings>(
        (next) => saveStoredSettings(_storage, next),
        cooldown,
      );
  late final _ThrottledWriteChannel<FtermPreferences> _preferencesChannel =
      _ThrottledWriteChannel<FtermPreferences>(
        (next) => saveStoredPreferences(_storage, next),
        cooldown,
      );
  bool _disposed = false;

  /// Creates a throttled settings saver writing to [_storage].
  ThrottledSettingsSaver(
    this._storage, {
    this.cooldown = const Duration(milliseconds: 200),
  });

  /// Persists [next] workspace settings immediately when idle, or queues it as
  /// the latest trailing value when a cooldown window is active.
  void save(CastWorkspaceSettings next) {
    if (_disposed) return;
    _settingsChannel.save(next);
  }

  /// Persists [next] preferences immediately when idle, or queues it as the
  /// latest trailing value when a cooldown window is active.
  void savePreferences(FtermPreferences next) {
    if (_disposed) return;
    _preferencesChannel.save(next);
  }

  /// Cancels any pending trailing writes and clears active cooldown windows.
  void cancelPending() {
    _settingsChannel.cancelPending();
    _preferencesChannel.cancelPending();
  }

  /// Cancels active cooldown timers and writes pending updates synchronously
  /// while leaving this saver active for subsequent saves, coalescing multiple
  /// dirty channels into one write.
  void flush() {
    final pendingSettings = _settingsChannel.takePending();
    final pendingPreferences = _preferencesChannel.takePending();
    final batch = <String, String>{
      if (pendingSettings != null)
        castSettingsStorageKey: pendingSettings.toJsonString(),
      if (pendingPreferences != null)
        ftermPreferencesStorageKey: pendingPreferences.toJsonString(),
    };
    if (batch.isNotEmpty) {
      saveStoredBatch(_storage, batch);
    }
  }

  /// Flushes pending writes and awaits any in-flight async storage flush.
  Future<void> flushAsync() async {
    flush();
    if (_storage case final BatchSettingsStorage batch) {
      await batch.flush();
    }
  }

  /// Cancels active timers and flushes any pending updates synchronously.
  void dispose() {
    _disposed = true;
    flush();
  }
}

final class _ThrottledWriteChannel<T> {
  final void Function(T value) _write;
  final Duration _cooldown;
  Timer? _cooldownTimer;
  T? _pending;

  _ThrottledWriteChannel(this._write, this._cooldown);

  void save(T next) {
    if (_cooldownTimer == null) {
      _write(next);
      _pending = null;
      _cooldownTimer = Timer(_cooldown, _onCooldownDone);
    } else {
      _pending = next;
    }
  }

  void _onCooldownDone() {
    _cooldownTimer = null;
    final latest = _pending;
    _pending = null;
    if (latest == null) return;
    _write(latest);
    _cooldownTimer = Timer(_cooldown, _onCooldownDone);
  }

  void cancelPending() {
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    _pending = null;
  }

  T? takePending() {
    _cooldownTimer?.cancel();
    _cooldownTimer = null;
    final pending = _pending;
    _pending = null;
    return pending;
  }
}
