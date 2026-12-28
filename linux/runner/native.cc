#include "native.h"

#include <gdk/gdkkeysyms.h>
#include <gio/gdesktopappinfo.h>

#include <cstring>
#include <set>
#include <string>
#include <vector>

namespace {

GtkWindow* g_window = nullptr;
GtkWidget* g_view = nullptr;
FlMethodChannel* g_channel = nullptr;

// ---- values

const gchar* Text(FlValue* args, const char* key) {
  FlValue* v = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(args, key) : nullptr;
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_STRING ? fl_value_get_string(v) : "";
}

bool Flag(FlValue* args, const char* key) {
  FlValue* v = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(args, key) : nullptr;
  return v && fl_value_get_type(v) == FL_VALUE_TYPE_BOOL && fl_value_get_bool(v);
}

std::vector<std::string> Texts(FlValue* args, const char* key) {
  std::vector<std::string> out;
  FlValue* v = args && fl_value_get_type(args) == FL_VALUE_TYPE_MAP ? fl_value_lookup_string(args, key) : nullptr;
  if (!v || fl_value_get_type(v) != FL_VALUE_TYPE_LIST) return out;
  for (size_t i = 0; i < fl_value_get_length(v); i++) {
    FlValue* x = fl_value_get_list_value(v, i);
    if (fl_value_get_type(x) == FL_VALUE_TYPE_STRING) out.push_back(fl_value_get_string(x));
  }
  return out;
}

FlValue* TextList(const std::vector<std::string>& all) {
  FlValue* l = fl_value_new_list();
  // Names that are not UTF-8 cannot travel to Dart.
  for (const auto& s : all) {
    if (g_utf8_validate(s.c_str(), -1, nullptr)) fl_value_append_take(l, fl_value_new_string(s.c_str()));
  }
  return l;
}

// ---- lists of files, as programs exchange them

std::vector<std::string> PathsOf(gchar** uris) {
  std::vector<std::string> out;
  for (gchar** u = uris; u && *u; u++) {
    // Also finds where GNOME shows the files of a server or phone.
    g_autoptr(GFile) f = g_file_new_for_uri(*u);
    g_autofree gchar* path = g_file_get_path(f);
    if (path) out.push_back(path);
  }
  return out;
}

struct Files {
  std::vector<std::string> paths;
  bool cut;
};

enum { kUriList, kGnome, kKdeCut, kPlain };

GtkTargetEntry kTargets[] = {
    {const_cast<gchar*>("text/uri-list"), 0, kUriList},
    {const_cast<gchar*>("x-special/gnome-copied-files"), 0, kGnome},
    {const_cast<gchar*>("application/x-kde-cutselection"), 0, kKdeCut},
    {const_cast<gchar*>("UTF8_STRING"), 0, kPlain},
    {const_cast<gchar*>("text/plain;charset=utf-8"), 0, kPlain},
};

void Fill(const Files& files, GtkSelectionData* data, guint info) {
  std::string s;
  if (info == kKdeCut) {
    s = files.cut ? "1" : "0";
  } else if (info == kPlain) {
    for (const auto& p : files.paths) s += (s.empty() ? "" : "\n") + p;
    gtk_selection_data_set_text(data, s.c_str(), static_cast<gint>(s.size()));
    return;
  } else {
    if (info == kGnome) s = files.cut ? "cut" : "copy";
    for (const auto& p : files.paths) {
      g_autofree gchar* uri = g_filename_to_uri(p.c_str(), nullptr, nullptr);
      if (!uri) continue;
      if (info == kGnome) s += std::string("\n") + uri;
      else s += std::string(uri) + "\r\n";
    }
  }
  gtk_selection_data_set(data, gtk_selection_data_get_target(data), 8, reinterpret_cast<const guchar*>(s.data()), static_cast<gint>(s.size()));
}

void SetClipboard(const std::vector<std::string>& paths, bool cut) {
  GtkClipboard* c = gtk_clipboard_get(GDK_SELECTION_CLIPBOARD);
  auto* files = new Files{paths, cut};
  const bool ok = gtk_clipboard_set_with_data(
      c, kTargets, G_N_ELEMENTS(kTargets), [](GtkClipboard*, GtkSelectionData* data, guint info, gpointer p) { Fill(*static_cast<Files*>(p), data, info); },
      [](GtkClipboard*, gpointer p) { delete static_cast<Files*>(p); }, files);
  if (!ok) return;
  // So that they can still be pasted after this app has closed.
  gtk_clipboard_set_can_store(c, nullptr, 0);
}

void GetClipboard(FlMethodCall* call) {
  gtk_clipboard_request_uris(
      gtk_clipboard_get(GDK_SELECTION_CLIPBOARD),
      [](GtkClipboard*, gchar** uris, gpointer p) {
        g_autoptr(FlMethodCall) call = FL_METHOD_CALL(p);
        g_autoptr(FlValue) l = TextList(PathsOf(uris));
        fl_method_call_respond_success(call, l, nullptr);
      },
      g_object_ref(call));
}

// ---- dragging in

struct {
  bool dropped = false, inside = false;
  gint x = 0, y = 0;
} g_drop;

void Send(const char* name, FlValue* args) { fl_method_channel_invoke_method(g_channel, name, args, nullptr, nullptr, nullptr); }

FlValue* Place(gint x, gint y) {
  const gint scale = gtk_widget_get_scale_factor(g_view);
  FlValue* a = fl_value_new_map();
  fl_value_set_string_take(a, "x", fl_value_new_float(x * scale));
  fl_value_set_string_take(a, "y", fl_value_new_float(y * scale));
  return a;
}

// Never "move": we move files ourselves, and the other app would then delete
// the originals a second time.
GdkDragAction Allowed(GdkDragContext* c) {
  const GdkDragAction all = gdk_drag_context_get_actions(c);
  return all & GDK_ACTION_COPY ? GDK_ACTION_COPY : all & GDK_ACTION_LINK ? GDK_ACTION_LINK : static_cast<GdkDragAction>(0);
}

gboolean OnMotion(GtkWidget* w, GdkDragContext* c, gint x, gint y, guint time, gpointer) {
  if (gtk_drag_dest_find_target(w, c, nullptr) == GDK_NONE) return FALSE;
  gdk_drag_status(c, Allowed(c), time);
  g_drop.inside = true;
  g_drop.x = x;
  g_drop.y = y;
  g_autoptr(FlValue) a = Place(x, y);
  Send("dragOver", a);
  return TRUE;
}

void OnLeave(GtkWidget*, GdkDragContext*, guint, gpointer) {
  g_drop.inside = false;
  // This also comes right before a drop.
  g_idle_add(
      [](gpointer) -> gboolean {
        if (!g_drop.dropped && !g_drop.inside) Send("dragLeave", nullptr);
        return G_SOURCE_REMOVE;
      },
      nullptr);
}

gboolean OnDrop(GtkWidget* w, GdkDragContext* c, gint x, gint y, guint time, gpointer) {
  const GdkAtom target = gtk_drag_dest_find_target(w, c, nullptr);
  if (target == GDK_NONE) return FALSE;
  g_drop.dropped = true;
  g_drop.x = x;
  g_drop.y = y;
  gtk_drag_get_data(w, c, target, time);
  return TRUE;
}

void OnReceived(GtkWidget*, GdkDragContext* c, gint, gint, GtkSelectionData* data, guint, guint time, gpointer) {
  if (!g_drop.dropped) return;
  g_drop.dropped = false;
  g_auto(GStrv) uris = gtk_selection_data_get_uris(data);
  const auto paths = PathsOf(uris);
  gtk_drag_finish(c, !paths.empty(), FALSE, time);
  if (paths.empty()) return Send("dragLeave", nullptr);
  g_autoptr(FlValue) a = Place(g_drop.x, g_drop.y);
  fl_value_set_string_take(a, "paths", TextList(paths));
  GdkModifierType keys = static_cast<GdkModifierType>(0);
  gdk_window_get_device_position(gtk_widget_get_window(g_view), gdk_drag_context_get_device(c), nullptr, nullptr, &keys);
  if (keys & GDK_SHIFT_MASK) fl_value_set_string_take(a, "move", fl_value_new_bool(TRUE));
  if (keys & GDK_CONTROL_MASK) fl_value_set_string_take(a, "move", fl_value_new_bool(FALSE));
  Send("dragDrop", a);
}

// ---- dragging out

// The last press of the mouse, which GTK wants to see to begin a drag.
GdkEvent* g_press = nullptr;

// Part of the Flutter view takes these before the view itself hears of them.
gboolean OnPress(GSignalInvocationHint*, guint, const GValue* values, gpointer) {
  const auto* e = static_cast<const GdkEvent*>(g_value_get_boxed(&values[1]));
  if (e->type == GDK_BUTTON_PRESS && e->button.button == 1) {
    if (g_press) gdk_event_free(g_press);
    g_press = gdk_event_copy(e);
  }
  return TRUE;
}

void StartDrag(const std::vector<std::string>& paths) {
  if (paths.empty() || !g_press) return;
  GtkTargetList* targets = gtk_target_list_new(kTargets, 1);
  gtk_target_list_add_text_targets(targets, kPlain);
  auto* files = new Files{paths, false};
  GdkDragContext* c = gtk_drag_begin_with_coordinates(g_view, targets, static_cast<GdkDragAction>(GDK_ACTION_COPY | GDK_ACTION_MOVE | GDK_ACTION_LINK), 1, g_press, -1, -1);
  gtk_target_list_unref(targets);
  if (!c) {
    delete files;
    return;
  }
  g_object_set_data_full(G_OBJECT(c), "ingun-files", files, [](gpointer p) { delete static_cast<Files*>(p); });
  g_autoptr(GFile) f = g_file_new_for_path(paths[0].c_str());
  g_autoptr(GFileInfo) info = g_file_query_info(f, G_FILE_ATTRIBUTE_STANDARD_ICON, G_FILE_QUERY_INFO_NONE, nullptr, nullptr);
  GIcon* icon = info ? g_file_info_get_icon(info) : nullptr;
  if (icon) gtk_drag_set_icon_gicon(c, icon, 0, 0);
}

void OnDragData(GtkWidget*, GdkDragContext* c, GtkSelectionData* data, guint info, guint, gpointer) {
  const auto* files = static_cast<Files*>(g_object_get_data(G_OBJECT(c), "ingun-files"));
  if (files) Fill(*files, data, info);
}

// The drag swallowed the release of the button; Flutter must still hear of it.
void OnDragEnd(GtkWidget* w, GdkDragContext*, gpointer) {
  if (!g_press) return;
  GdkEvent* up = gdk_event_copy(g_press);
  up->type = GDK_BUTTON_RELEASE;
  up->button.time = GDK_CURRENT_TIME;
  up->button.state = GDK_BUTTON1_MASK;
  gtk_main_do_event(up);
  gdk_event_free(up);
}

// ---- other programs

std::string TypeOf(const gchar* path) {
  g_autoptr(GFile) f = g_file_new_for_path(path);
  g_autoptr(GFileInfo) info = g_file_query_info(f, G_FILE_ATTRIBUTE_STANDARD_CONTENT_TYPE, G_FILE_QUERY_INFO_NONE, nullptr, nullptr);
  const gchar* type = info ? g_file_info_get_content_type(info) : nullptr;
  if (type) return type;
  // A file on a server is not here yet, so only its name can be asked about.
  g_autofree gchar* guess = g_content_type_guess(path, nullptr, 0, nullptr);
  return guess ? guess : "application/octet-stream";
}

FlValue* About(GAppInfo* app, const gchar* id) {
  FlValue* m = fl_value_new_map();
  fl_value_set_string_take(m, "id", fl_value_new_string(id));
  fl_value_set_string_take(m, "name", fl_value_new_string(g_app_info_get_display_name(app)));
  GIcon* icon = g_app_info_get_icon(app);
  g_autoptr(GtkIconInfo) found = icon ? gtk_icon_theme_lookup_by_gicon(gtk_icon_theme_get_default(), icon, 64, GTK_ICON_LOOKUP_FORCE_SIZE) : nullptr;
  g_autoptr(GdkPixbuf) picture = found ? gtk_icon_info_load_icon(found, nullptr) : nullptr;
  g_autofree gchar* png = nullptr;
  gsize size = 0;
  if (picture && gdk_pixbuf_save_to_buffer(picture, &png, &size, "png", nullptr, nullptr)) {
    fl_value_set_string_take(m, "icon", fl_value_new_uint8_list(reinterpret_cast<const uint8_t*>(png), size));
  }
  return m;
}

std::string IdOf(GAppInfo* app) {
  const gchar* id = g_app_info_get_id(app);
  return id ? id : "";
}

const char kOwn[] = APPLICATION_ID ".desktop";

GAppInfo* Usual(const std::string& type) { return g_app_info_get_default_for_type(type.c_str(), FALSE); }

FlValue* AppsFor(const gchar* path) {
  const std::string type = TypeOf(path);
  FlValue* out = fl_value_new_list();
  std::set<std::string> seen = {kOwn};
  g_autoptr(GAppInfo) first = Usual(type);
  if (first) {
    seen.insert(IdOf(first));
    fl_value_append_take(out, About(first, ""));
  }
  GList* all = g_app_info_get_all_for_type(type.c_str());
  for (GList* l = all; l; l = l->next) {
    GAppInfo* app = G_APP_INFO(l->data);
    if (!g_app_info_should_show(app) || !seen.insert(IdOf(app)).second) continue;
    fl_value_append_take(out, About(app, IdOf(app).c_str()));
  }
  g_list_free_full(all, g_object_unref);
  return out;
}

FlValue* AppFor(const gchar* path, const gchar* id) {
  g_autoptr(GAppInfo) app = *id ? G_APP_INFO(g_desktop_app_info_new(id)) : Usual(TypeOf(path));
  return app ? About(app, id) : nullptr;
}

GAppLaunchContext* Launching() {
  GdkAppLaunchContext* c = gdk_display_get_app_launch_context(gdk_display_get_default());
  gdk_app_launch_context_set_timestamp(c, gtk_get_current_event_time());
  return G_APP_LAUNCH_CONTEXT(c);
}

bool OpenIn(const gchar* path, const gchar* id) {
  g_autoptr(GDesktopAppInfo) app = g_desktop_app_info_new(id);
  if (!app) return false;
  g_autoptr(GAppLaunchContext) c = Launching();
  g_autoptr(GFile) f = g_file_new_for_path(path);
  g_autoptr(GList) files = g_list_append(nullptr, f);
  g_autoptr(GError) error = nullptr;
  if (g_app_info_launch(G_APP_INFO(app), files, c, &error)) return true;
  g_warning("open: %s", error->message);
  return false;
}

// A file, or an address such as https://.
void Open(const gchar* what, FlMethodCall* call) {
  g_autofree gchar* uri = g_path_is_absolute(what) ? g_filename_to_uri(what, nullptr, nullptr) : g_strdup(what);
  g_autoptr(GAppLaunchContext) c = Launching();
  g_app_info_launch_default_for_uri_async(
      uri ? uri : "", c, nullptr,
      [](GObject*, GAsyncResult* r, gpointer p) {
        g_autoptr(FlMethodCall) call = FL_METHOD_CALL(p);
        g_autoptr(GError) error = nullptr;
        const bool ok = g_app_info_launch_default_for_uri_finish(r, &error);
        if (!ok) g_warning("open: %s", error->message);
        g_autoptr(FlValue) v = fl_value_new_bool(ok);
        fl_method_call_respond_success(call, v, nullptr);
      },
      g_object_ref(call));
}

void PickApp(FlMethodCall* call) {
  GtkWidget* d = gtk_app_chooser_dialog_new_for_content_type(g_window, GTK_DIALOG_MODAL, "application/octet-stream");
  GtkWidget* list = gtk_app_chooser_dialog_get_widget(GTK_APP_CHOOSER_DIALOG(d));
  gtk_app_chooser_widget_set_show_all(GTK_APP_CHOOSER_WIDGET(list), TRUE);
  g_signal_connect(d, "response", G_CALLBACK(+[](GtkDialog* d, gint answer, gpointer p) {
                     g_autoptr(FlMethodCall) call = FL_METHOD_CALL(p);
                     g_autoptr(GAppInfo) app = answer == GTK_RESPONSE_OK ? gtk_app_chooser_get_app_info(GTK_APP_CHOOSER(d)) : nullptr;
                     g_autoptr(FlValue) v = app ? About(app, IdOf(app).c_str()) : nullptr;
                     gtk_widget_destroy(GTK_WIDGET(d));
                     fl_method_call_respond_success(call, v, nullptr);
                   }),
                   g_object_ref(call));
  gtk_widget_show(d);
}

const char kFolder[] = "inode/directory";

// Which program opens folders. With an empty id, any other than this one.
bool SetFolderApp(const gchar* id) {
  g_autoptr(GAppInfo) app = *id ? G_APP_INFO(g_desktop_app_info_new(id)) : nullptr;
  if (!app && g_strcmp0(id, kOwn) != 0) {
    GList* all = g_app_info_get_all_for_type(kFolder);
    for (GList* l = all; l && !app; l = l->next) {
      if (IdOf(G_APP_INFO(l->data)) != kOwn) app = G_APP_INFO(g_object_ref(l->data));
    }
    g_list_free_full(all, g_object_unref);
    // This one was the only one; without a choice it still is.
    if (!app) return true;
  }
  g_autoptr(GError) error = nullptr;
  if (app && g_app_info_set_as_default_for_type(app, kFolder, &error)) return true;
  g_warning("folders: %s", error ? error->message : "the app is not in the menu");
  return false;
}

// Names from old archives, in the code page that is usual for the language.
FlValue* Decode(FlValue* args) {
  const std::string language = Text(args, "language");
  const char* page = language == "th"   ? "CP874"
                     : language == "ja" ? "CP932"
                     : language == "zh" ? "GB18030"
                     : language == "ko" ? "CP949"
                     : language == "ru" ? "CP866"
                                        : "CP850";
  FlValue* names = fl_value_lookup_string(args, "names");
  FlValue* out = fl_value_new_list();
  for (size_t i = 0; names && i < fl_value_get_length(names); i++) {
    FlValue* n = fl_value_get_list_value(names, i);
    const auto* bytes = reinterpret_cast<const gchar*>(fl_value_get_uint8_list(n));
    g_autofree gchar* s = g_convert_with_fallback(bytes, fl_value_get_length(n), "UTF-8", page, "_", nullptr, nullptr, nullptr);
    if (!s) s = g_convert(bytes, fl_value_get_length(n), "UTF-8", "ISO-8859-1", nullptr, nullptr, nullptr);
    fl_value_append_take(out, fl_value_new_string(s ? s : "_"));
  }
  return out;
}

// ---- the window

void TitleBar(bool dark) { g_object_set(gtk_widget_get_settings(GTK_WIDGET(g_window)), "gtk-application-prefer-dark-theme", dark, nullptr); }

void OnCall(FlMethodChannel*, FlMethodCall* call, gpointer) {
  const std::string m = fl_method_call_get_name(call);
  FlValue* a = fl_method_call_get_args(call);
  const gchar* path = Text(a, "path");
  g_autoptr(FlValue) out = nullptr;
  if (m == "open") {
    return Open(path, call);
  } else if (m == "getClipboard") {
    return GetClipboard(call);
  } else if (m == "pickApp") {
    return PickApp(call);
  } else if (m == "setClipboard") {
    SetClipboard(Texts(a, "paths"), Flag(a, "cut"));
  } else if (m == "startDrag") {
    StartDrag(Texts(a, "paths"));
  } else if (m == "appFor") {
    out = AppFor(path, Text(a, "app"));
  } else if (m == "appsFor") {
    out = AppsFor(path);
  } else if (m == "openIn") {
    out = fl_value_new_bool(OpenIn(path, Text(a, "app")));
  } else if (m == "typeOf") {
    out = fl_value_new_string(TypeOf(path).c_str());
  } else if (m == "folderApp") {
    g_autoptr(GAppInfo) app = Usual(kFolder);
    out = fl_value_new_string(app ? IdOf(app).c_str() : "");
  } else if (m == "setFolderApp") {
    out = fl_value_new_bool(SetFolderApp(Text(a, "app")));
  } else if (m == "decodeNames") {
    out = Decode(a);
  } else if (m == "titleBar") {
    TitleBar(Flag(a, "dark"));
  } else if (m == "windowTitle") {
    gtk_window_set_title(g_window, Text(a, "text"));
  } else if (m == "present") {
    gtk_window_maximize(g_window);
    gtk_window_present_with_time(g_window, static_cast<guint32>(g_get_monotonic_time() / 1000));
  } else {
    fl_method_call_respond_not_implemented(call, nullptr);
    return;
  }
  fl_method_call_respond_success(call, out, nullptr);
}

}  // namespace

void native_attach(GtkWindow* window, FlView* view) {
  g_window = window;
  g_view = GTK_WIDGET(view);
  g_autoptr(FlStandardMethodCodec) codec = fl_standard_method_codec_new();
  g_channel = fl_method_channel_new(fl_engine_get_binary_messenger(fl_view_get_engine(view)), "ingun/native", FL_METHOD_CODEC(codec));
  fl_method_channel_set_method_call_handler(g_channel, OnCall, nullptr, nullptr);

  gtk_drag_dest_set(g_view, static_cast<GtkDestDefaults>(0), kTargets, 1, static_cast<GdkDragAction>(GDK_ACTION_COPY | GDK_ACTION_MOVE | GDK_ACTION_LINK));
  g_signal_connect(g_view, "drag-motion", G_CALLBACK(OnMotion), nullptr);
  g_signal_connect(g_view, "drag-leave", G_CALLBACK(OnLeave), nullptr);
  g_signal_connect(g_view, "drag-drop", G_CALLBACK(OnDrop), nullptr);
  g_signal_connect(g_view, "drag-data-received", G_CALLBACK(OnReceived), nullptr);
  g_signal_connect(g_view, "drag-data-get", G_CALLBACK(OnDragData), nullptr);
  g_signal_connect(g_view, "drag-end", G_CALLBACK(OnDragEnd), nullptr);
  // The window sees every event before the view does.
  g_signal_add_emission_hook(g_signal_lookup("button-press-event", GTK_TYPE_WIDGET), 0, OnPress, nullptr, nullptr);
}
