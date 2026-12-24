/// Active modal overlay shown above the `fterm` terminal workspace.
enum FtermOverlay {
  /// Workspace terminal grid is unobstructed.
  none,

  /// Local shell launcher and remote relay session picker.
  sessionPicker,

  /// Theme, font, tab dock, and audio settings sheet.
  settings,

  /// Live network and audio telemetry overlay.
  stats,

  /// Custom pinned tab title editor with `clearPin` toggle.
  rename,

  /// Keyboard chord and desktop native shortcut reference.
  help,

  /// Application metadata, SVG logo, build date, and open-source licenses link.
  about,

  /// Deduplicated open-source and bundled font license viewer.
  licenses,

  /// Contributors and helpers recognized on the Thanks page.
  thanks,

  /// Guided GitHub feedback and bug-report submission modal.
  feedback,

  /// Drag-and-drop multi-file upload confirmation and progress sheet.
  fileUpload,

  /// Release highlights and interactive live shader preview showcase.
  whatsNew,

  /// Top-anchored VS Code-style Command Palette (`>`, Quick Switcher, `:`, `%`).
  commandPalette,
}

/// Requested transfer modal mode when opening [FtermOverlay.settings] from
/// the Command Palette or Settings actions menu.
enum SettingsTransferMode {
  /// Open the Export Settings & Shaders bundle modal.
  exportBundle,

  /// Open the Import Settings & Shaders bundle modal.
  importBundle,
}

/// Sidebar section selected inside [FtermOverlay.settings].
enum FtermSettingsSection {
  /// Tab bar placement, auto-hide, clipboard, and selection behavior.
  interface,

  /// Appearance mode, color theme presets, and background.
  themes,

  /// Terminal font family, font size, and live typography specimen preview.
  typography,

  /// GPU fragment shader chains, parameters, frame pacing, and CLI shaders.
  shaders,

  /// Meta/Cmd key policy, ignored passthrough chords, and host keys.
  keyboard,

  /// Desktop-only default shell executable, arguments, and login flag.
  shell,

  /// Multi-relay desktop connection profiles (or single-origin Web relay).
  connections,

  /// Graphics adapter, performance HUD, and terminal sound controls.
  system,

  /// Desktop-only loopback HTTP automation driver controls.
  automation,

  /// Desktop-only release check and self-update controls.
  updates,
}
