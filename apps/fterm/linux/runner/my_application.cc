#include "my_application.h"

#include <flutter_linux/flutter_linux.h>
#include <pango/pangocairo.h>
#ifdef GDK_WINDOWING_X11
#include <gdk/gdkx.h>
#endif

#include <algorithm>
#include <cmath>
#include <optional>
#include <string>

#include "flutter/generated_plugin_registrant.h"

struct _MyApplication {
  GtkApplication parent_instance;
  char** dart_entrypoint_arguments;
  GtkWindow* window;
  FlMethodChannel* window_channel;
  guint configure_debounce_id;
  guint programmatic_guard_id;
  gboolean is_maximized;
  gboolean is_minimized;
  gboolean always_on_top;
  gboolean applying_programmatic_bounds;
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

gboolean OnWindowStateEvent(GtkWidget* /*widget*/, GdkEventWindowState* event,
                            gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gboolean next_maximized =
      (event->new_window_state & GDK_WINDOW_STATE_MAXIMIZED) != 0;
  const gboolean next_minimized =
      (event->new_window_state & GDK_WINDOW_STATE_ICONIFIED) != 0;
  const bool max_changed = (next_maximized != self->is_maximized);
  self->is_maximized = next_maximized;
  self->is_minimized = next_minimized;
  if (max_changed && !next_minimized) {
    ScheduleWindowBoundsNotification(self);
  }
  return FALSE;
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

void OnWindowMethodCall(FlMethodChannel* /*channel*/, FlMethodCall* method_call,
                        gpointer user_data) {
  MyApplication* self = MY_APPLICATION(user_data);
  const gchar* method = fl_method_call_get_name(method_call);
  g_autoptr(FlMethodResponse) response = nullptr;

  if (g_strcmp0(method, "getBounds") == 0) {
    g_autoptr(FlValue) bounds = QueryWindowBounds(self);
    response = FL_METHOD_RESPONSE(fl_method_success_response_new(bounds));
  } else if (g_strcmp0(method, "setBounds") == 0) {
    FlValue* args = fl_method_call_get_args(method_call);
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
    FlValue* args = fl_method_call_get_args(method_call);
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

  // Use a header bar when running in GNOME as this is the common style used
  // by applications and is the setup most users will be using (e.g. Ubuntu
  // desktop).
  // If running on X and not using GNOME then just use a traditional title bar
  // in case the window manager does more exotic layout, e.g. tiling.
  // If running on Wayland assume the header bar will work (may need changing
  // if future cases occur).
  gboolean use_header_bar = TRUE;
#ifdef GDK_WINDOWING_X11
  GdkScreen* screen = gtk_window_get_screen(window);
  if (GDK_IS_X11_SCREEN(screen)) {
    const gchar* wm_name = gdk_x11_screen_get_window_manager_name(screen);
    if (g_strcmp0(wm_name, "GNOME Shell") != 0) {
      use_header_bar = FALSE;
    }
  }
#endif
  if (use_header_bar) {
    GtkHeaderBar* header_bar = GTK_HEADER_BAR(gtk_header_bar_new());
    gtk_widget_show(GTK_WIDGET(header_bar));
    gtk_header_bar_set_title(header_bar, "fterm");
    gtk_header_bar_set_show_close_button(header_bar, TRUE);
    gtk_window_set_titlebar(window, GTK_WIDGET(header_bar));
  } else {
    gtk_window_set_title(window, "fterm");
  }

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

  g_signal_connect(window, "configure-event",
                   G_CALLBACK(OnWindowConfigureEvent), self);
  g_signal_connect(window, "window-state-event",
                   G_CALLBACK(OnWindowStateEvent), self);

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
