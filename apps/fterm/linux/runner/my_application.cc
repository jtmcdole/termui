#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <glib/gstdio.h>
#include <pango/pangocairo.h>
#include <sys/stat.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif
#ifdef GDK_WINDOWING_WAYLAND
#include <gdk/gdkwayland.h>
#endif

#include <algorithm>
#include <cctype>
#include <cmath>
#include <optional>
#include <string>

#include "config_path.h"
#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  GtkGesture* press_gesture;
  GdkEvent* last_primary_press_event;
  GdkEvent* last_secondary_press_event;
  guint configure_debounce_id;
  guint programmatic_guard_id;
  gboolean is_maximized;
  gboolean is_minimized;
  gboolean is_fullscreen;
  gboolean is_focused;
  gboolean always_on_top;
  gboolean applying_programmatic_bounds;
  gboolean integrated_chrome;
  gboolean native_resize_borders;
};

G_DEFINE_TYPE(MyApplication, my_application, GTK_TYPE_APPLICATION)

namespace {

constexpr gint kMinLogicalWidth = 320;
constexpr gint kMinLogicalHeight = 200;
constexpr guint kConfigureDebounceMs = 250;
constexpr guint kProgrammaticGuardMs = 400;

struct BoundsMutation {
  std::optional<double> x;
  std::optional<double> y;
  std::optional<double> width;
  std::optional<double> height;
  bool is_logical = false;
  std::optional<bool> always_on_top;
  bool focus = false;
  std::optional<bool> maximized;
  bool clamp_to_work_area = false;

  bool has_move() const { return x.has_value() || y.has_value(); }
  bool has_size() const { return width.has_value() || height.has_value(); }
};

struct WindowRect {
  gint x;
  gint y;
  gint width;
  gint height;
};

std::optional<double> TryGetDouble(FlValue* map, const char* key) {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr) {
    return std::nullopt;
  }
  const FlValueType type = fl_value_get_type(val);
  if (type == FL_VALUE_TYPE_FLOAT) {
    const double d = fl_value_get_float(val);
    return std::isfinite(d) ? std::optional<double>(d) : std::nullopt;
  }
  if (type == FL_VALUE_TYPE_INT) {
    return static_cast<double>(fl_value_get_int(val));
  }
  return std::nullopt;
}

std::optional<bool> TryGetBool(FlValue* map, const char* key) {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr || fl_value_get_type(val) != FL_VALUE_TYPE_BOOL) {
    return std::nullopt;
  }
  return fl_value_get_bool(val) != FALSE;
}

std::optional<std::string> TryGetString(FlValue* map, const char* key) {
  FlValue* val = fl_value_lookup_string(map, key);
  if (val == nullptr || fl_value_get_type(val) != FL_VALUE_TYPE_STRING) {
    return std::nullopt;
  }
  const gchar* str = fl_value_get_string(val);
  return str != nullptr ? std::optional<std::string>(str) : std::nullopt;
}

std::optional<double> TryGetPositiveDouble(FlValue* map, const char* key) {
  const auto value = TryGetDouble(map, key);
  return (value.has_value() && *value > 0.0) ? value : std::nullopt;
}

BoundsMutation ParseBoundsMutation(FlValue* args) {
  BoundsMutation mutation;
  mutation.x = TryGetDouble(args, "x");
  mutation.y = TryGetDouble(args, "y");
  mutation.width = TryGetPositiveDouble(args, "width");
  mutation.height = TryGetPositiveDouble(args, "height");
  const auto units = TryGetString(args, "units");
  mutation.is_logical = units.has_value() && *units == "logical";
  mutation.always_on_top = TryGetBool(args, "alwaysOnTop");
  mutation.focus = TryGetBool(args, "focus").value_or(false);
  mutation.maximized = TryGetBool(args, "maximized");
  mutation.clamp_to_work_area =
      TryGetBool(args, "clampToWorkArea").value_or(false);
  return mutation;
}

FlValue* MakeRectValue(double x, double y, double width, double height) {
  FlValue* rect = fl_value_new_map();
  fl_value_set_string_take(rect, "x", fl_value_new_float(x));
  fl_value_set_string_take(rect, "y", fl_value_new_float(y));
  fl_value_set_string_take(rect, "width",
                           fl_value_new_float(std::max(0.0, width)));
  fl_value_set_string_take(rect, "height",
                           fl_value_new_float(std::max(0.0, height)));
  return rect;
}

FlValue* MakeUnsupportedBounds() {
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "supported", fl_value_new_bool(FALSE));
  return map;
}

double QueryWindowScale(GtkWindow* window) {
  const gint scale = gtk_widget_get_scale_factor(GTK_WIDGET(window));
  return scale > 0 ? static_cast<double>(scale) : 1.0;
}

FlValue* QueryWindowBounds(MyApplication* self) {
  if (self->window == nullptr) {
    return MakeUnsupportedBounds();
  }
  gint x = 0;
  gint y = 0;
  gint width = 0;
  gint height = 0;
  gtk_window_get_position(self->window, &x, &y);
  gtk_window_get_size(self->window, &width, &height);
  const double dpr = QueryWindowScale(self->window);
  const double lx = static_cast<double>(x);
  const double ly = static_cast<double>(y);
  const double lw = static_cast<double>(std::max<gint>(0, width));
  const double lh = static_cast<double>(std::max<gint>(0, height));

  FlValue* result = fl_value_new_map();
  fl_value_set_string_take(result, "supported", fl_value_new_bool(TRUE));
  fl_value_set_string_take(
      result, "physical",
      MakeRectValue(lx * dpr, ly * dpr, lw * dpr, lh * dpr));
  fl_value_set_string_take(result, "logical", MakeRectValue(lx, ly, lw, lh));
  fl_value_set_string_take(result, "dpr", fl_value_new_float(dpr));
  fl_value_set_string_take(result, "alwaysOnTop",
                           fl_value_new_bool(self->always_on_top));
  fl_value_set_string_take(result, "squareCorners", fl_value_new_bool(FALSE));
  fl_value_set_string_take(result, "maximized",
                           fl_value_new_bool(self->is_maximized));
  fl_value_set_string_take(result, "minimized",
                           fl_value_new_bool(self->is_minimized));
  return result;
}

GdkMonitor* ResolveTargetMonitor(GtkWindow* window, const WindowRect& rect) {
  GdkDisplay* display = gtk_widget_get_display(GTK_WIDGET(window));
  if (display == nullptr) {
    return nullptr;
  }
  const gint cx = rect.x + std::max<gint>(1, rect.width) / 2;
  const gint cy = rect.y + std::max<gint>(1, rect.height) / 2;
  GdkMonitor* monitor = gdk_display_get_monitor_at_point(display, cx, cy);
  if (monitor != nullptr) {
    return monitor;
  }
  monitor = gdk_display_get_primary_monitor(display);
  if (monitor != nullptr) {
    return monitor;
  }
  return gdk_display_get_n_monitors(display) > 0
             ? gdk_display_get_monitor(display, 0)
             : nullptr;
}

WindowRect ClampToMonitorWorkarea(GtkWindow* window, WindowRect rect) {
  GdkMonitor* monitor = ResolveTargetMonitor(window, rect);
  if (monitor == nullptr) {
    rect.width = std::max(rect.width, kMinLogicalWidth);
    rect.height = std::max(rect.height, kMinLogicalHeight);
    return rect;
  }
  GdkRectangle work{};
  gdk_monitor_get_workarea(monitor, &work);
  if (work.width <= 0 || work.height <= 0) {
    return rect;
  }
  const gint min_w = std::min(kMinLogicalWidth, work.width);
  const gint min_h = std::min(kMinLogicalHeight, work.height);
  rect.width = std::clamp(rect.width, min_w, work.width);
  rect.height = std::clamp(rect.height, min_h, work.height);
  rect.x = std::clamp(rect.x, work.x, work.x + work.width - rect.width);
  rect.y = std::clamp(rect.y, work.y, work.y + work.height - rect.height);
  return rect;
}

gint ResolveLogicalCoord(const std::optional<double>& value, gint fallback,
                         double scale) {
  return value.has_value() ? static_cast<gint>(std::llround(*value / scale))
                           : fallback;
}

WindowRect ResolveTargetGeometry(GtkWindow* window,
                                 const BoundsMutation& mutation, double scale) {
  WindowRect current{0, 0, 1280, 720};
  gtk_window_get_position(window, &current.x, &current.y);
  gtk_window_get_size(window, &current.width, &current.height);
  WindowRect target{
      ResolveLogicalCoord(mutation.x, current.x, scale),
      ResolveLogicalCoord(mutation.y, current.y, scale),
      std::max<gint>(1, ResolveLogicalCoord(mutation.width, current.width, scale)),
      std::max<gint>(1, ResolveLogicalCoord(mutation.height, current.height, scale)),
  };
  return mutation.clamp_to_work_area ? ClampToMonitorWorkarea(window, target)
                                     : target;
}

gboolean ClearProgrammaticGuardTimeout(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->programmatic_guard_id = 0;
  self->applying_programmatic_bounds = FALSE;
  return G_SOURCE_REMOVE;
}

void BeginProgrammaticBoundsGuard(MyApplication* self) {
  self->applying_programmatic_bounds = TRUE;
  if (self->configure_debounce_id != 0) {
    g_source_remove(self->configure_debounce_id);
    self->configure_debounce_id = 0;
  }
  if (self->programmatic_guard_id != 0) {
    g_source_remove(self->programmatic_guard_id);
  }
  self->programmatic_guard_id = g_timeout_add(
      kProgrammaticGuardMs, ClearProgrammaticGuardTimeout, self);
}

void PrepareWindowForMutation(MyApplication* self,
                              const BoundsMutation& mutation) {
  if (mutation.always_on_top.has_value()) {
    self->always_on_top = *mutation.always_on_top ? TRUE : FALSE;
    gtk_window_set_keep_above(self->window, self->always_on_top);
  }
  const bool needs_unminimize = mutation.has_move() || mutation.has_size() ||
                                mutation.focus ||
                                mutation.maximized.has_value();
  if (self->is_minimized && needs_unminimize) {
    gtk_window_deiconify(self->window);
  }
  const bool unmaximize_requested =
      mutation.maximized.has_value() && !*mutation.maximized;
  if (self->is_maximized &&
      (mutation.has_move() || mutation.has_size() || unmaximize_requested)) {
    gtk_window_unmaximize(self->window);
    self->is_maximized = FALSE;
  }
}

void ApplyMoveResize(GtkWindow* window, const BoundsMutation& mutation,
                     double scale) {
  if (!mutation.has_move() && !mutation.has_size()) {
    return;
  }
  const WindowRect target = ResolveTargetGeometry(window, mutation, scale);
  if (mutation.has_size()) {
    gtk_window_set_default_size(window, target.width, target.height);
    gtk_window_resize(window, target.width, target.height);
  }
  if (mutation.has_move()) {
    gtk_window_move(window, target.x, target.y);
  }
}

void ApplyMaximizeState(MyApplication* self, const BoundsMutation& mutation) {
  if (!mutation.maximized.has_value()) {
    return;
  }
  if (*mutation.maximized) {
    gtk_window_maximize(self->window);
    self->is_maximized = TRUE;
  } else if (self->is_maximized) {
    gtk_window_unmaximize(self->window);
    self->is_maximized = FALSE;
  }
}

FlValue* ApplyWindowBounds(MyApplication* self, FlValue* args) {
  if (self->window == nullptr) {
    return MakeUnsupportedBounds();
  }
  BeginProgrammaticBoundsGuard(self);
  const BoundsMutation mutation = ParseBoundsMutation(args);
  const double scale =
      mutation.is_logical ? 1.0 : QueryWindowScale(self->window);

  PrepareWindowForMutation(self, mutation);
  ApplyMoveResize(self->window, mutation, scale);
  ApplyMaximizeState(self, mutation);
  if (mutation.focus) {
    gtk_window_present(self->window);
  }
  return QueryWindowBounds(self);
}

gboolean OnConfigureDebounceTimeout(gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  self->configure_debounce_id = 0;
  if (self->window_channel != nullptr && !self->applying_programmatic_bounds &&
      !self->is_minimized) {
    g_autoptr(FlValue) arg = fl_value_new_bool(FALSE);
    fl_method_channel_invoke_method(self->window_channel,
                                    "windowSizeMoveChanged", arg, nullptr,
                                    nullptr, nullptr);
  }
  return G_SOURCE_REMOVE;
}

void ScheduleWindowBoundsNotification(MyApplication* self) {
  if (self->applying_programmatic_bounds || self->is_minimized ||
      self->window_channel == nullptr) {
    return;
  }
  if (self->configure_debounce_id != 0) {
    g_source_remove(self->configure_debounce_id);
  }
  self->configure_debounce_id = g_timeout_add(
      kConfigureDebounceMs, OnConfigureDebounceTimeout, self);
}

gboolean OnWindowConfigureEvent(GtkWidget* /*widget*/,
                                GdkEventConfigure* /*event*/,
                                gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  ScheduleWindowBoundsNotification(self);
  return FALSE;
}

void NotifyWindowStateChanged(MyApplication* self) {
  if (self->window_channel == nullptr) {
    return;
  }
  g_autoptr(FlValue) payload = fl_value_new_map();
  fl_value_set_string_take(payload, "maximized",
                           fl_value_new_bool(self->is_maximized));
  fl_value_set_string_take(payload, "fullscreen",
                           fl_value_new_bool(self->is_fullscreen));
  fl_value_set_string_take(payload, "focused",
                           fl_value_new_bool(self->is_focused));
  fl_method_channel_invoke_method(self->window_channel, "windowStateChanged",
                                  payload, nullptr, nullptr, nullptr);
}

gboolean OnWindowStateEvent(GtkWidget* /*widget*/, GdkEventWindowState* event,
                            gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gboolean next_maximized =
      (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  const gboolean next_minimized =
      (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0;
  const gboolean next_fullscreen =
      (event->new_window_state & GDK_WINDOW_STATE_FULLSCREEN) != 0;
  const bool max_changed = (next_maximized != self->is_maximized);
  const bool max_event_changed =
      (event->changed_mask & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  const bool fs_changed = (next_fullscreen != self->is_fullscreen);
  const bool fs_event_changed =
      (event->changed_mask & GDK_WINDOW_STATE_FULLSCREEN) != 0;
  self->is_maximized = next_maximized;
  self->is_minimized = next_minimized;
  self->is_fullscreen = next_fullscreen;
  if (max_changed || max_event_changed || fs_changed || fs_event_changed) {
    NotifyWindowStateChanged(self);
    if (max_changed && !next_minimized) {
      ScheduleWindowBoundsNotification(self);
    }
  }
  return FALSE;
}

enum class LinuxDecorationMode {
  kCsdHybrid,
  kBorderless,
  kSystem,
};

bool SkipJsonWhitespace(const std::string& json, size_t* cursor) {
  while (*cursor < json.size() &&
         std::isspace(static_cast<unsigned char>(json[*cursor]))) {
    ++(*cursor);
  }
  return *cursor < json.size();
}

std::optional<std::string> ParseJsonString(const std::string& json,
                                           size_t* cursor) {
  if (*cursor >= json.size() || json[*cursor] != '"') {
    return std::nullopt;
  }
  ++(*cursor);
  std::string out;
  while (*cursor < json.size()) {
    const char ch = json[(*cursor)++];
    if (ch == '"') {
      return out;
    }
    if (ch == '\\') {
      if (*cursor >= json.size()) {
        return std::nullopt;
      }
      const char esc = json[(*cursor)++];
      switch (esc) {
        case '"':
        case '\\':
        case '/':
          out.push_back(esc);
          break;
        case 'n':
          out.push_back('\n');
          break;
        case 'r':
          out.push_back('\r');
          break;
        case 't':
          out.push_back('\t');
          break;
        case 'b':
          out.push_back('\b');
          break;
        case 'f':
          out.push_back('\f');
          break;
        default:
          out.push_back(esc);
          break;
      }
      continue;
    }
    out.push_back(ch);
  }
  return std::nullopt;
}

bool SkipJsonContainer(const std::string& json, size_t* cursor, char open,
                       char close) {
  if (*cursor >= json.size() || json[*cursor] != open) {
    return false;
  }
  int depth = 0;
  while (*cursor < json.size()) {
    const char ch = json[*cursor];
    if (ch == '"') {
      if (!ParseJsonString(json, cursor).has_value()) {
        return false;
      }
      continue;
    }
    ++(*cursor);
    if (ch == open) {
      ++depth;
    } else if (ch == close && --depth == 0) {
      return true;
    }
  }
  return false;
}

bool SkipJsonValue(const std::string& json, size_t* cursor) {
  if (!SkipJsonWhitespace(json, cursor)) {
    return false;
  }
  const char ch = json[*cursor];
  if (ch == '"') {
    return ParseJsonString(json, cursor).has_value();
  }
  if (ch == '{') {
    return SkipJsonContainer(json, cursor, '{', '}');
  }
  if (ch == '[') {
    return SkipJsonContainer(json, cursor, '[', ']');
  }
  const size_t start = *cursor;
  while (*cursor < json.size()) {
    const char c = json[*cursor];
    if (c == ',' || c == '}' || c == ']' ||
        std::isspace(static_cast<unsigned char>(c))) {
      break;
    }
    ++(*cursor);
  }
  return *cursor > start;
}

std::optional<std::string> FindJsonProperty(const std::string& json,
                                            const char* target_key,
                                            bool allow_object) {
  size_t cursor = 0;
  if (!SkipJsonWhitespace(json, &cursor) || json[cursor] != '{') {
    return std::nullopt;
  }
  ++cursor;
  while (SkipJsonWhitespace(json, &cursor)) {
    if (json[cursor] == '}') {
      return std::nullopt;
    }
    const auto key = ParseJsonString(json, &cursor);
    if (!key.has_value() || !SkipJsonWhitespace(json, &cursor) ||
        json[cursor] != ':') {
      return std::nullopt;
    }
    ++cursor;
    if (!SkipJsonWhitespace(json, &cursor)) {
      return std::nullopt;
    }
    if (*key == target_key) {
      if (json[cursor] == '"') {
        return ParseJsonString(json, &cursor);
      }
      if (allow_object && json[cursor] == '{') {
        const size_t start = cursor;
        if (!SkipJsonContainer(json, &cursor, '{', '}')) {
          return std::nullopt;
        }
        return json.substr(start, cursor - start);
      }
      return std::nullopt;
    }
    if (!SkipJsonValue(json, &cursor)) {
      return std::nullopt;
    }
    if (!SkipJsonWhitespace(json, &cursor)) {
      return std::nullopt;
    }
    if (json[cursor] == ',') {
      ++cursor;
      continue;
    }
    if (json[cursor] == '}') {
      return std::nullopt;
    }
    return std::nullopt;
  }
  return std::nullopt;
}

std::optional<LinuxDecorationMode> ParseDecorationModeToken(
    const std::string& raw, bool allow_env_aliases) {
  size_t start = 0;
  while (start < raw.size() &&
         std::isspace(static_cast<unsigned char>(raw[start]))) {
    ++start;
  }
  size_t end = raw.size();
  while (end > start &&
         std::isspace(static_cast<unsigned char>(raw[end - 1]))) {
    --end;
  }
  const std::string token = raw.substr(start, end - start);
  if (token.empty()) {
    return std::nullopt;
  }
  if (g_ascii_strcasecmp(token.c_str(), "system") == 0 ||
      (allow_env_aliases && g_ascii_strcasecmp(token.c_str(), "csd") == 0)) {
    return LinuxDecorationMode::kSystem;
  }
  if (allow_env_aliases &&
      g_ascii_strcasecmp(token.c_str(), "borderless") == 0) {
    return LinuxDecorationMode::kBorderless;
  }
  if (g_ascii_strcasecmp(token.c_str(), "integrated") == 0 ||
      (allow_env_aliases &&
       g_ascii_strcasecmp(token.c_str(), "csd-hybrid") == 0)) {
    return LinuxDecorationMode::kCsdHybrid;
  }
  return std::nullopt;
}

std::optional<LinuxDecorationMode> ReadPersistedDecorationMode() {
  constexpr gsize kMaxSettingsBytes = 2 * 1024 * 1024;
  const auto config_dir = fterm::ResolveLinuxConfigDir(
      g_getenv("XDG_CONFIG_HOME"), g_getenv("HOME"));
  if (!config_dir.has_value()) {
    return std::nullopt;
  }
  g_autofree gchar* settings_path =
      g_build_filename(config_dir->c_str(), "settings.json", nullptr);
  if (g_file_test(config_dir->c_str(), G_FILE_TEST_IS_SYMLINK)) {
    return std::nullopt;
  }
  GStatBuf st = {};
  if (g_lstat(settings_path, &st) != 0 || !S_ISREG(st.st_mode) ||
      st.st_size <= 0 || static_cast<gsize>(st.st_size) > kMaxSettingsBytes) {
    return std::nullopt;
  }
  g_autofree gchar* contents = nullptr;
  gsize length = 0;
  if (!g_file_get_contents(settings_path, &contents, &length, nullptr) ||
      contents == nullptr || length == 0 || length > kMaxSettingsBytes) {
    return std::nullopt;
  }
  const std::string raw_file(contents, length);
  const auto prefs_json =
      FindJsonProperty(raw_file, "fterm.preferences.v1", /*allow_object=*/true);
  if (!prefs_json.has_value()) {
    return std::nullopt;
  }
  const auto mode_token = FindJsonProperty(
      *prefs_json, "linuxWindowDecorationMode", /*allow_object=*/false);
  if (!mode_token.has_value()) {
    return std::nullopt;
  }
  return ParseDecorationModeToken(*mode_token, /*allow_env_aliases=*/false);
}

LinuxDecorationMode ResolveDecorationMode() {
  const gchar* env_mode = g_getenv("FTERM_LINUX_DECORATIONS");
  if (env_mode != nullptr && env_mode[0] != '\0') {
    const auto parsed =
        ParseDecorationModeToken(env_mode, /*allow_env_aliases=*/true);
    if (parsed.has_value()) {
      return *parsed;
    }
  }
  const auto persisted = ReadPersistedDecorationMode();
  return persisted.value_or(LinuxDecorationMode::kCsdHybrid);
}

bool IsGnomeDesktop() {
  const gchar* desktop = g_getenv("XDG_CURRENT_DESKTOP");
  if (desktop == nullptr || desktop[0] == '\0') {
    return false;
  }
  return g_strstr_len(desktop, -1, "GNOME") != nullptr;
}

void InstallCollapsedTitlebarCss(GtkWindow* window) {
  static constexpr const char* kCollapsedCss =
      "window.fterm-csd-hybrid .fterm-collapsed-titlebar,"
      "window.fterm-csd-hybrid .fterm-collapsed-titlebar:backdrop {"
      "  min-height: 0;"
      "  min-width: 0;"
      "  padding: 0;"
      "  margin: 0;"
      "  border: 0;"
      "  border-width: 0;"
      "  background: transparent;"
      "  background-image: none;"
      "  box-shadow: none;"
      "}"
      "window.fterm-csd-hybrid.csd decoration {"
      "  border-radius: 0;"
      "}";
  g_autoptr(GtkCssProvider) provider = gtk_css_provider_new();
  gtk_css_provider_load_from_data(provider, kCollapsedCss, -1, nullptr);
  GdkScreen* screen = gtk_window_get_screen(window);
  if (screen != nullptr) {
    gtk_style_context_add_provider_for_screen(
        screen, GTK_STYLE_PROVIDER(provider),
        GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);
  }
}

#ifdef GDK_WINDOWING_WAYLAND
void AnnounceWaylandCsd(GtkWidget* widget, gpointer /*user_data*/) {
  GdkWindow* gdk_window = gtk_widget_get_window(widget);
  if (gdk_window != nullptr && GDK_IS_WAYLAND_WINDOW(gdk_window)) {
    // Tell SSD-preferring Wayland compositors (e.g. KDE KWin via
    // org_kde_kwin_server_decoration) not to add a server-side titlebar on top
    // of our Flutter chrome.
    gdk_wayland_window_announce_csd(gdk_window);
  }
}
#endif

void ConfigureWindowDecorations(MyApplication* self, GtkWindow* window) {
  gtk_window_set_title(window, "fterm");
  const LinuxDecorationMode mode = ResolveDecorationMode();
  if (mode == LinuxDecorationMode::kCsdHybrid) {
    gtk_style_context_add_class(gtk_widget_get_style_context(GTK_WIDGET(window)),
                                "fterm-csd-hybrid");
    InstallCollapsedTitlebarCss(window);
    GtkWidget* titlebar = gtk_box_new(GTK_ORIENTATION_HORIZONTAL, 0);
    gtk_style_context_add_class(gtk_widget_get_style_context(titlebar),
                                "fterm-collapsed-titlebar");
    gtk_widget_show(titlebar);
    gtk_window_set_titlebar(window, titlebar);
    self->integrated_chrome = TRUE;
    self->native_resize_borders = TRUE;
#ifdef GDK_WINDOWING_WAYLAND
    g_signal_connect_after(window, "realize", G_CALLBACK(AnnounceWaylandCsd),
                           nullptr);
    g_signal_connect_after(window, "map", G_CALLBACK(AnnounceWaylandCsd),
                           nullptr);
#endif
    return;
  }

  if (mode == LinuxDecorationMode::kBorderless) {
    gtk_window_set_decorated(window, FALSE);
    self->integrated_chrome = TRUE;
    self->native_resize_borders = FALSE;
#ifdef GDK_WINDOWING_WAYLAND
    g_signal_connect_after(window, "realize", G_CALLBACK(AnnounceWaylandCsd),
                           nullptr);
    g_signal_connect_after(window, "map", G_CALLBACK(AnnounceWaylandCsd),
                           nullptr);
#endif
    return;
  }

  self->integrated_chrome = FALSE;
  self->native_resize_borders = TRUE;
  gboolean use_header_bar = IsGnomeDesktop() ? TRUE : FALSE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    use_header_bar = (g_strcmp0(wm_name, "GNOME Shell") == 0) ? TRUE : FALSE;
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "fterm");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  }
}

FlValue* QueryWindowChromeState(MyApplication* self) {
  g_autofree gchar* layout = nullptr;
  GtkSettings* settings = gtk_settings_get_default();
  if (settings != nullptr) {
    g_object_get(settings, "gtk-decoration-layout", &layout, nullptr);
  }
  const gboolean maximized =
      self->window != nullptr
          ? (self->is_maximized || gtk_window_is_maximized(self->window))
          : self->is_maximized;
  const gboolean focused =
      self->window != nullptr ? gtk_window_is_active(self->window) : FALSE;
  self->is_maximized = maximized;
  self->is_focused = focused;
  FlValue* map = fl_value_new_map();
  fl_value_set_string_take(map, "integratedChrome",
                           fl_value_new_bool(self->integrated_chrome));
  fl_value_set_string_take(map, "nativeResizeBorders",
                           fl_value_new_bool(self->native_resize_borders));
  fl_value_set_string_take(map, "maximized", fl_value_new_bool(maximized));
  fl_value_set_string_take(map, "fullscreen",
                           fl_value_new_bool(self->is_fullscreen));
  fl_value_set_string_take(map, "focused", fl_value_new_bool(focused));
  fl_value_set_string_take(
      map, "decorationLayout",
      fl_value_new_string(layout != nullptr ? layout
                                            : ":minimize,maximize,close"));
  return map;
}

void OnWindowGesturePressed(GtkGestureMultiPress* /*gesture*/, gint /*n_press*/,
                            gdouble /*x*/, gdouble /*y*/, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  GdkEvent* event = gtk_get_current_event();
  if (event == nullptr || event->type != GDK_BUTTON_PRESS) {
    g_clear_pointer(&event, gdk_event_free);
    return;
  }
  if (event->button.button == GDK_BUTTON_PRIMARY) {
    g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
    g_clear_pointer(&self->last_secondary_press_event, gdk_event_free);
    self->last_primary_press_event = event;
  } else if (event->button.button == GDK_BUTTON_SECONDARY) {
    g_clear_pointer(&self->last_secondary_press_event, gdk_event_free);
    self->last_secondary_press_event = event;
  } else {
    gdk_event_free(event);
  }
}

void OnWindowGestureReleased(GtkGestureMultiPress* gesture, gint /*n_press*/,
                             gdouble /*x*/, gdouble /*y*/, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const guint button =
      gtk_gesture_single_get_current_button(GTK_GESTURE_SINGLE(gesture));
  if (button == GDK_BUTTON_PRIMARY) {
    g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
  }
}

void OnWindowGestureCancel(GtkGesture* /*gesture*/,
                           GdkEventSequence* /*sequence*/, gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
}

gboolean OnWindowFocusIn(GtkWidget* /*widget*/, GdkEventFocus* /*event*/,
                         gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  if (!self->is_focused) {
    self->is_focused = TRUE;
    NotifyWindowStateChanged(self);
  }
  return FALSE;
}

gboolean OnWindowFocusOut(GtkWidget* /*widget*/, GdkEventFocus* /*event*/,
                          gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
  g_clear_pointer(&self->last_secondary_press_event, gdk_event_free);
  if (self->is_focused) {
    self->is_focused = FALSE;
    NotifyWindowStateChanged(self);
  }
  return FALSE;
}

std::optional<GdkWindowEdge> ParseResizeEdge(FlValue* args) {
  if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
    return std::nullopt;
  }
  const auto edge = TryGetString(args, "edge");
  if (!edge.has_value()) {
    return std::nullopt;
  }
  if (*edge == "n") return GDK_WINDOW_EDGE_NORTH;
  if (*edge == "s") return GDK_WINDOW_EDGE_SOUTH;
  if (*edge == "e") return GDK_WINDOW_EDGE_EAST;
  if (*edge == "w") return GDK_WINDOW_EDGE_WEST;
  if (*edge == "ne") return GDK_WINDOW_EDGE_NORTH_EAST;
  if (*edge == "nw") return GDK_WINDOW_EDGE_NORTH_WEST;
  if (*edge == "se") return GDK_WINDOW_EDGE_SOUTH_EAST;
  if (*edge == "sw") return GDK_WINDOW_EDGE_SOUTH_WEST;
  return std::nullopt;
}

void BeginWindowMove(MyApplication* self) {
  if (self->window == nullptr || self->last_primary_press_event == nullptr) {
    return;
  }
  const GdkEventButton btn = self->last_primary_press_event->button;
  g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
  gtk_window_begin_move_drag(
      self->window, static_cast<gint>(btn.button),
      static_cast<gint>(std::llround(btn.x_root)),
      static_cast<gint>(std::llround(btn.y_root)), btn.time);
}

void BeginWindowResize(MyApplication* self, GdkWindowEdge edge) {
  if (self->window == nullptr || self->is_maximized || self->is_fullscreen ||
      self->last_primary_press_event == nullptr) {
    return;
  }
  const GdkEventButton btn = self->last_primary_press_event->button;
  g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
  gtk_window_begin_resize_drag(
      self->window, edge, static_cast<gint>(btn.button),
      static_cast<gint>(std::llround(btn.x_root)),
      static_cast<gint>(std::llround(btn.y_root)), btn.time);
}

void ToggleWindowMaximize(MyApplication* self) {
  if (self->window == nullptr) {
    return;
  }
  if (self->is_maximized) {
    gtk_window_unmaximize(self->window);
  } else {
    gtk_window_maximize(self->window);
  }
}

void ShowNativeWindowMenu(MyApplication* self) {
  if (self->window == nullptr || self->last_secondary_press_event == nullptr) {
    return;
  }
  GdkWindow* gdk_window = gtk_widget_get_window(GTK_WIDGET(self->window));
  if (gdk_window != nullptr) {
    gdk_window_show_window_menu(gdk_window, self->last_secondary_press_event);
  }
  g_clear_pointer(&self->last_secondary_press_event, gdk_event_free);
}

gboolean StoreClipboardIdle(gpointer user_data) {
  GtkClipboard* clipboard = GTK_CLIPBOARD(user_data);
  gtk_clipboard_store(clipboard);
  g_object_unref(clipboard);
  return G_SOURCE_REMOVE;
}

bool CopyPngToClipboard(const uint8_t* data, size_t length) {
  if (data == nullptr || length == 0) {
    return false;
  }
  GError* error = nullptr;
  GdkPixbufLoader* loader = gdk_pixbuf_loader_new_with_type("png", &error);
  if (loader == nullptr) {
    g_warning("Failed to create PNG pixbuf loader: %s",
              error ? error->message : "unknown error");
    g_clear_error(&error);
    return false;
  }
  const gboolean wrote =
      gdk_pixbuf_loader_write(loader, data, length, &error);
  const gboolean closed =
      gdk_pixbuf_loader_close(loader, wrote ? &error : nullptr);
  bool copied = false;
  if (wrote && closed) {
    GdkPixbuf* pixbuf = gdk_pixbuf_loader_get_pixbuf(loader);
    GtkClipboard* clipboard = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
    if (pixbuf != nullptr && clipboard != nullptr) {
      gtk_clipboard_set_image(clipboard, pixbuf);
      g_idle_add(StoreClipboardIdle, g_object_ref(clipboard));
      copied = true;
    }
  } else if (error != nullptr) {
    g_warning("Failed to decode PNG for clipboard: %s", error->message);
  }
  g_clear_error(&error);
  g_object_unref(loader);
  return copied;
}

void ApplyBundledWindowIcon(GtkWindow* window) {
  g_autofree gchar* exe_path = g_file_read_link("/proc/self/exe", nullptr);
  if (exe_path != nullptr) {
    g_autofree gchar* exe_dir = g_path_get_dirname(exe_path);
    static constexpr const char* kIconSubpaths[] = {
        "share/icons/hicolor/512x512/apps/" APPLICATION_ID ".png",
        "share/icons/hicolor/192x192/apps/" APPLICATION_ID ".png",
        "../share/icons/hicolor/512x512/apps/" APPLICATION_ID ".png",
        "../share/icons/hicolor/192x192/apps/" APPLICATION_ID ".png",
    };
    for (const char* subpath : kIconSubpaths) {
      g_autofree gchar* icon_path = g_build_filename(exe_dir, subpath, nullptr);
      if (g_file_test(icon_path, G_FILE_TEST_IS_REGULAR) &&
          gtk_window_set_icon_from_file(window, icon_path, nullptr)) {
        return;
      }
    }
  }
  gtk_window_set_icon_name(window, APPLICATION_ID);
}

FlValue* QuerySystemFonts() {
  PangoFontMap* font_map = pango_cairo_font_map_get_default();
  if (font_map == nullptr) {
    return nullptr;
  }
  FlValue* list = fl_value_new_list();
  PangoFontFamily** families = nullptr;
  int n_families = 0;
  pango_font_map_list_families(font_map, &families, &n_families);
  if (families != nullptr) {
    for (int i = 0; i < n_families; ++i) {
      PangoFontFamily* family = families[i];
      if (family == nullptr) {
        continue;
      }
      const char* name = pango_font_family_get_name(family);
      if (name == nullptr || name[0] == '\0') {
        continue;
      }
      FlValue* entry = fl_value_new_map();
      fl_value_set_string_take(entry, "family", fl_value_new_string(name));
      fl_value_set_string_take(
          entry, "monospace",
          fl_value_new_bool(pango_font_family_is_monospace(family) != FALSE));
      fl_value_append_take(list, entry);
    }
    g_free(families);
  }
  return list;
}

FlMethodResponse* HandleWindowChromeMethod(MyApplication* self,
                                           const gchar* method,
                                           FlValue* args) {
  if (g_strcmp0(method, "getWindowChromeState") == 0) {
    g_autoptr(FlValue) state = QueryWindowChromeState(self);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(state));
  }
  if (g_strcmp0(method, "startDrag") == 0) {
    BeginWindowMove(self);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (g_strcmp0(method, "startResize") == 0) {
    const auto edge = ParseResizeEdge(args);
    if (!edge.has_value()) {
      return FL_METHOD_RESPONSE(fl_method_error_response_new(
          "INVALID_ARGUMENTS",
          "startResize expects a map with a valid edge string.", nullptr));
    }
    BeginWindowResize(self, *edge);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (g_strcmp0(method, "zoomWindow") == 0) {
    ToggleWindowMaximize(self);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (g_strcmp0(method, "minimizeWindow") == 0) {
    if (self->window != nullptr) {
      gtk_window_iconify(self->window);
    }
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (g_strcmp0(method, "closeWindow") == 0) {
    if (self->window != nullptr) {
      gtk_window_close(self->window);
    }
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  if (g_strcmp0(method, "showWindowMenu") == 0) {
    ShowNativeWindowMenu(self);
    return FL_METHOD_RESPONSE(fl_method_success_response_new(nullptr));
  }
  return nullptr;
}

void OnWindowMethodCall(FlMethodChannel* /*channel*/, FlMethodCall* method_call,
                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  FlValue* args = fl_method_call_get_args(method_call);
  g_autoptr(FlMethodResponse) response =
      HandleWindowChromeMethod(self, method, args);

  if (response != nullptr) {
    // Handled by integrated window chrome methods above.
  } else if (g_strcmp0(method, "getBounds") == 0) {
    g_autoptr(FlValue) bounds = QueryWindowBounds(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(bounds));
  } else if (g_strcmp0(method, "setBounds") == 0) {
    if (args == nullptr || fl_value_get_type(args) != FL_VALUE_TYPE_MAP) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "INVALID_ARGUMENTS",
          "setBounds expects a map of window bounds options.", nullptr));
    } else {
      g_autoptr(FlValue) bounds = ApplyWindowBounds(self, args);
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(bounds));
    }
  } else if (g_strcmp0(method, "revealWindow") == 0) {
    g_autoptr(FlValue) result = fl_value_new_bool(TRUE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "copyPngToClipboard") == 0) {
    bool copied = false;
    if (args != nullptr && fl_value_get_type(args) == FL_VALUE_TYPE_MAP) {
      FlValue* png_val = fl_value_lookup_string(args, "png");
      if (png_val != nullptr &&
          fl_value_get_type(png_val) == FL_VALUE_TYPE_UINT8_LIST) {
        copied = CopyPngToClipboard(fl_value_get_uint8_list(png_val),
                                    fl_value_get_length(png_val));
      }
    }
    g_autoptr(FlValue) result = fl_value_new_bool(copied ? TRUE : FALSE);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(result));
  } else if (g_strcmp0(method, "listSystemFonts") == 0) {
    g_autoptr(FlValue) fonts = QuerySystemFonts();
    if (fonts == nullptr) {
      response = FL_METHOD_RESPONSE(fl_method_error_response_new(
          "FONT_QUERY_FAILED", "PangoCairo font map unavailable.", nullptr));
    } else {
      response = FL_METHOD_RESPONSE(fl_method_success_response_new(fonts));
    }
  } else {
    response = FL_METHOD_RESPONSE(fl_method_not_implemented_response_new());
  }

  g_autoptr(GError) error = nullptr;
  if (!fl_method_call_respond(method_call, response, &error)) {
    g_warning("Failed to respond to fterm/window.%s: %s", method,
              error ? error->message : "unknown error");
  }
}

}  // namespace

// Called when first Flutter frame received.
static void first_frame_cb(MyApplication* self, FlView* view) {
  gtk_widget_show(gtk_widget_get_toplevel(GTK_WIDGET(view)));
}

// Implements GApplication::activate.
static void my_application_activate(GApplication* application) {
  MyApplication* self = MY_APPLICATION(application);
  GtkWindow* window =
      GTK_WINDOW(gtk_application_window_new(GTK_APPLICATION(application)));
  self->window = window;

  ConfigureWindowDecorations(self, window);

  gtk_window_set_default_size(window, 1280, 720);
  ApplyBundledWindowIcon(window);

  g_autoptr(FlDartProject) project = fl_dart_project_new();
  fl_dart_project_set_dart_entrypoint_arguments(
      project, self->dart_entrypoint_arguments);
  fl_dart_project_set_enable_flutter_gpu(project, TRUE);

  FlView* view = fl_view_new(project);
  GdkRGBA background_color;
  // Background defaults to black, override it here if necessary, e.g. #00000000
  // for transparent.
  gdk_rgba_parse(&background_color, "#000000");
  fl_view_set_background_color(view, &background_color);
  gtk_widget_show(GTK_WIDGET(view));
  gtk_container_add(GTK_CONTAINER(window), GTK_WIDGET(view));

  // Show the window when Flutter renders.
  // Requires the view to be realized so we can start rendering.
  g_signal_connect_swapped(view, "first-frame", G_CALLBACK(first_frame_cb),
                           self);
  gtk_widget_realize(GTK_WIDGET(view));

  fl_register_plugins(FL_PLUGIN_REGISTRY(view));

  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  FlEngine* engine = fl_view_get_engine(view);
  self->window_channel = fl_method_channel_new(
      fl_engine_get_binary_messenger(engine), "fterm/window",
      FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(self->window_channel,
                                            OnWindowMethodCall, self, nullptr);

  self->press_gesture = gtk_gesture_multi_press_new(GTK_WIDGET(window));
  gtk_gesture_single_set_button(GTK_GESTURE_SINGLE(self->press_gesture), 0);
  gtk_event_controller_set_propagation_phase(
      GTK_EVENT_CONTROLLER(self->press_gesture), GTK_PHASE_CAPTURE);
  g_signal_connect(self->press_gesture, "pressed",
                   G_CALLBACK(OnWindowGesturePressed), self);
  g_signal_connect(self->press_gesture, "released",
                   G_CALLBACK(OnWindowGestureReleased), self);
  g_signal_connect(self->press_gesture, "cancel",
                   G_CALLBACK(OnWindowGestureCancel), self);

  self->is_focused = FALSE;
  g_signal_connect(window, "configure-event",
                   G_CALLBACK(OnWindowConfigureEvent), self);
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(OnWindowStateEvent), self);
  g_signal_connect(window, "focus-in-event", G_CALLBACK(OnWindowFocusIn), self);
  g_signal_connect(window, "focus-out-event", G_CALLBACK(OnWindowFocusOut),
                   self);

  gtk_widget_grab_focus(GTK_WIDGET(view));
}

// Implements GApplication::local_command_line.
static gboolean my_application_local_command_line(GApplication* application,
                                                  gchar*** arguments,
                                                  int* exit_status) {
  MyApplication* self = MY_APPLICATION(application);
  // Strip out the first argument as it is the binary name.
  self->dart_entrypoint_arguments = g_strdupv(*arguments + 1);

  g_autoptr(GError) error = nullptr;
  if (!g_application_register(application, nullptr, &error)) {
    g_warning("Failed to register: %s", error->message);
    *exit_status = 1;
    return TRUE;
  }

  g_application_activate(application);
  *exit_status = 0;

  return TRUE;
}

// Implements GApplication::startup.
static void my_application_startup(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application startup.

  G_APPLICATION_CLASS(my_application_parent_class)->startup(application);
}

// Implements GApplication::shutdown.
static void my_application_shutdown(GApplication* application) {
  // MyApplication* self = MY_APPLICATION(object);

  // Perform any actions required at application shutdown.

  G_APPLICATION_CLASS(my_application_parent_class)->shutdown(application);
}

// Implements GObject::dispose.
static void my_application_dispose(GObject* object) {
  MyApplication* self = MY_APPLICATION(object);
  if (self->configure_debounce_id != 0) {
    g_source_remove(self->configure_debounce_id);
    self->configure_debounce_id = 0;
  }
  if (self->programmatic_guard_id != 0) {
    g_source_remove(self->programmatic_guard_id);
    self->programmatic_guard_id = 0;
  }
  self->applying_programmatic_bounds = FALSE;
  if (self->window_channel != nullptr) {
    fl_method_channel_set_method_call_handler(self->window_channel, nullptr,
                                              nullptr, nullptr);
    g_clear_object(&self->window_channel);
  }
  g_clear_pointer(&self->last_primary_press_event, gdk_event_free);
  g_clear_pointer(&self->last_secondary_press_event, gdk_event_free);
  g_clear_object(&self->press_gesture);
  self->window = nullptr;
  g_clear_pointer(&self->dart_entrypoint_arguments, g_strfreev);
  G_OBJECT_CLASS(my_application_parent_class)->dispose(object);
}

static void my_application_class_init(MyApplicationClass* klass) {
  G_APPLICATION_CLASS(klass)->activate = my_application_activate;
  G_APPLICATION_CLASS(klass)->local_command_line =
      my_application_local_command_line;
  G_APPLICATION_CLASS(klass)->startup = my_application_startup;
  G_APPLICATION_CLASS(klass)->shutdown = my_application_shutdown;
  G_OBJECT_CLASS(klass)->dispose = my_application_dispose;
}

static void my_application_init(MyApplication* self) {}

MyApplication* my_application_new() {
  // Set the program name to the application ID, which helps various systems
  // like GTK and desktop environments map this running application to its
  // corresponding .desktop file. This ensures better integration by allowing
  // the application to be recognized beyond its binary name.
  g_set_prgname(APPLICATION_ID);

  return MY_APPLICATION(g_object_new(my_application_get_type(),
                                     "application-id", APPLICATION_ID, "flags",
                                     G_APPLICATION_NON_UNIQUE, nullptr));
}
