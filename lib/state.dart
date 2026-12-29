import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show ScrollController;
import 'package:material_ui/material_ui.dart' show ThemeMode;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'core/burn.dart';
import 'core/clouds.dart';
import 'core/editor.dart';
import 'core/local_fs.dart';
import 'core/native.dart';
import 'core/natural.dart';
import 'core/oauth.dart';
import 'core/peer.dart';
import 'core/rename.dart';
import 'core/search.dart';
import 'core/share/handoff.dart';
import 'core/transfer.dart';
import 'core/trash.dart';
import 'core/unpack.dart';
import 'core/vfs.dart';
import 'cloudshare.dart';
import 'core/lan_names.dart';
import 'pick/request.dart';
import 'updates.dart';
import 'ui/editor_text.dart';
import 'ui/update_text.dart';
import 'i18n.dart';

enum SortKey { name, size, modified, type }

late AppState app;

const folderType = '/';

/// What the list is filtered by: the extension, [folderType], or nothing for a
/// file without one. The dot in "Minutes 8 Jun. 65" starts no extension.
String fileType(Entry e) {
  if (e.isDir) return folderType;
  final x = e.ext;
  return x.length > 12 || x.contains(' ') ? '' : x;
}

/// What a pane is for while another program chooses files in it.
class Picking {
  Picking(this.request, this.open);
  final PickRequest request;

  /// Takes the file that was double-clicked.
  final void Function(Entry) open;
}

/// One side of a tab: a folder being looked at.
class Pane extends ChangeNotifier {
  Pane(this.conn, this.path);
  ConnSpec? conn;

  /// Set in the window where another program chooses files.
  Picking? picking;

  /// Empty path = the start page with drives and places.
  String path;
  List<Entry> _all = [];
  List<Entry> entries = [];
  bool loading = false;
  String? error;
  String filter = '';

  /// The only type of file shown (see [fileType]); null shows all.
  String? type;

  /// The types in this folder and how many there are of each: folders first,
  /// then the most common, and files without a type last.
  List<(String, int)> types = [];
  final selected = <String>{};
  int cursor = -1;
  int _anchor = -1;
  final scroll = ScrollController();
  final _back = <(ConnSpec?, String)>[], _fwd = <(ConnSpec?, String)>[];
  int _load = 0;
  bool _released = false;
  StreamSubscription<FileSystemEvent>? _watch;
  String? _watched;
  Timer? _soon;

  bool get isHome => conn == null && path.isEmpty;
  bool get canBack => _back.isNotEmpty;
  bool get canForward => _fwd.isNotEmpty;
  Vfs get vfs => app.vfs(conn);
  bool sameFs(Pane o) => conn?.id == o.conn?.id;

  String get title => isHome ? tr('thisDevice') : app.folderName(conn, path);

  List<Entry> get selection => [for (final e in entries) if (selected.contains(e.path)) e];

  Future<void> go(ConnSpec? c, String to, {bool history = true, String? select}) async {
    if (history && (c?.id != conn?.id || to != path)) {
      _back.add((conn, path));
      _fwd.clear();
    }
    final moved = c?.id != conn?.id || to != path;
    conn = c;
    path = to;
    if (moved) {
      filter = '';
      type = null;
      types = [];
      selected.clear();
      cursor = _anchor = -1;
      _all = entries = [];
      if (scroll.hasClients) scroll.jumpTo(0);
    }
    app.saveSoon();
    app.touch();
    await refresh(select: select);
  }

  Future<void> back() async {
    if (_back.isEmpty) return;
    _fwd.add((conn, path));
    final (c, to) = _back.removeLast();
    await go(c, to, history: false);
  }

  Future<void> forward() async {
    if (_fwd.isEmpty) return;
    _back.add((conn, path));
    final (c, to) = _fwd.removeLast();
    await go(c, to, history: false);
  }

  Future<void> up() async {
    if (isHome) return;
    final from = path;
    if (conn != null && (path == '/' || path.isEmpty)) return go(null, '');
    final parent = vfs.parent(path);
    if (conn == null && (parent == path || app.volumes.any((v) => v.path == path))) return go(null, '');
    await go(conn, parent, select: from);
  }

  Future<void> refresh({String? select, bool quiet = false}) async {
    final id = ++_load;
    // Looking before reading: what changes meanwhile leads to another refresh.
    _soon?.cancel();
    _soon = null;
    _startWatch();
    if (isHome) {
      loading = false;
      error = null;
      await app.loadPlaces();
      notifyListeners();
      return;
    }
    if (!quiet) {
      loading = true;
      error = null;
      notifyListeners();
    }
    try {
      final path0 = path;
      final list = conn == null ? await compute(LocalVfs.listSync, path0) : await vfs.list(path0);
      if (id != _load) return;
      _all = list;
      error = null;
      _apply();
      selected.removeWhere((s) => !entries.any((e) => e.path == s));
      if (select != null) selectPath(select);
      if (conn != null) app.visited(conn!);
    } catch (e) {
      if (id != _load) return;
      _all = entries = [];
      types = [];
      error = describeError(e);
    }
    loading = false;
    notifyListeners();
  }

  /// Watches the folder shown now; one that is watched already stays so.
  void _startWatch() {
    if (_watch != null && conn == null && _watched == path) return;
    unawaited(_watch?.cancel());
    _watch = null;
    if (conn != null || isHome || _released) return;
    final at = _watched = path;
    final since = Stopwatch()..start();
    try {
      _watch = Directory(at).watch().listen((e) {
        if (!e.path.endsWith('.ingunpart')) _refreshSoon();
      }, onError: (Object _) {}, onDone: () {
        // The system gave up, for example after too many changes at once. Where
        // it does so at once, asking again would never end.
        if (_watched != at) return;
        _watch = null;
        if (since.elapsedMilliseconds > 2000) _refreshSoon();
      });
    } catch (_) {}
  }

  /// Bursts (an unpacking archive) become one refresh.
  void _refreshSoon() => _soon ??= Timer(const Duration(milliseconds: 400), () {
        _soon = null;
        if (!isHome && conn == null) refresh(quiet: true);
      });

  void _apply() {
    final f = filter.toLowerCase();
    final out = [
      for (final e in _all)
        if ((app.showHidden || !e.hidden || (picking?.request.showsHidden ?? false)) && (picking?.request.shows(e) ?? true) && !e.name.endsWith('.ingunpart') && (f.isEmpty || e.name.toLowerCase().contains(f))) e
    ];
    final count = <String, int>{};
    for (final e in out) {
      final t = fileType(e);
      count[t] = (count[t] ?? 0) + 1;
    }
    types = [for (final x in count.entries) (x.key, x.value)]..sort((a, b) {
        if (a.$1 == folderType || b.$1 == folderType) return a.$1 == folderType ? -1 : 1;
        if (a.$1.isEmpty || b.$1.isEmpty) return a.$1.isEmpty ? 1 : -1;
        return a.$2 != b.$2 ? b.$2.compareTo(a.$2) : a.$1.compareTo(b.$1);
      });
    // The last file of the chosen type is gone: nothing would be left to see.
    if (!count.containsKey(type)) type = null;
    if (type != null) out.removeWhere((e) => fileType(e) != type);
    final dir = app.sortDesc ? -1 : 1;
    out.sort((a, b) {
      if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
      final r = switch (app.sort) {
        SortKey.name => 0,
        SortKey.size => a.size.compareTo(b.size),
        SortKey.modified => a.modified.compareTo(b.modified),
        SortKey.type => a.ext.compareTo(b.ext),
      };
      return dir * (r != 0 ? r : naturalCompare(a.name, b.name));
    });
    entries = out;
  }

  /// Stops looking at the folder, so that its drive can be unplugged.
  Future<void> release() async {
    _released = true;
    _soon?.cancel();
    _soon = null;
    final w = _watch;
    _watch = null;
    await w?.cancel();
  }

  void resume() {
    _released = false;
    if (!isHome && _watch == null) _startWatch();
  }

  void reapply() {
    _apply();
    notifyListeners();
  }

  void setFilter(String f) {
    filter = f;
    reapply();
  }

  /// Shows one type of file only, or all with null.
  void setType(String? t) {
    if (t == type) return;
    type = t;
    _apply();
    // Nothing out of sight may stay selected.
    final shown = {for (final e in entries) e.path};
    selected.removeWhere((s) => !shown.contains(s));
    cursor = _anchor = -1;
    if (scroll.hasClients) scroll.jumpTo(0);
    notifyListeners();
  }

  void selectPath(String path) {
    // A new folder, for example, has to be seen also while only PDFs are shown.
    if (type != null && !entries.any((e) => e.path == path) && _all.any((e) => e.path == path)) {
      type = null;
      _apply();
    }
    final i = entries.indexWhere((e) => e.path == path);
    if (i >= 0) click(i);
  }

  void click(int i, {bool toggle = false, bool range = false}) {
    if (i < 0 || i >= entries.length) return;
    final path = entries[i].path;
    if (range && _anchor >= 0) {
      selected.clear();
      final a = _anchor.clamp(0, entries.length - 1);
      for (var k = a < i ? a : i; k <= (a < i ? i : a); k++) {
        selected.add(entries[k].path);
      }
    } else if (toggle) {
      if (!selected.remove(path)) selected.add(path);
      _anchor = i;
    } else {
      selected
        ..clear()
        ..add(path);
      _anchor = i;
    }
    cursor = i;
    notifyListeners();
  }

  /// What a rectangle drawn with the mouse touches, added to [before].
  void selectBand(Iterable<int> touched, Set<String> before) {
    final now = {...before, for (final i in touched) if (i < entries.length) entries[i].path};
    if (now.length == selected.length && selected.containsAll(now)) return;
    selected
      ..clear()
      ..addAll(now);
    if (touched.isNotEmpty) {
      _anchor = touched.first;
      cursor = touched.last;
    }
    notifyListeners();
  }

  void selectAll() {
    selected.addAll(entries.map((e) => e.path));
    notifyListeners();
  }

  void clearSelection() {
    if (selected.isEmpty) return;
    selected.clear();
    notifyListeners();
  }

  @override
  void dispose() {
    _load++;
    _watch?.cancel();
    _soon?.cancel();
    scroll.dispose();
    super.dispose();
  }
}

class TabModel {
  TabModel(this.left, this.right, {this.dual = false, this.active = 0});
  final Pane left, right;
  bool dual;
  int active;
  Pane get pane => dual && active == 1 ? right : left;
  Pane get other => active == 1 ? left : right;

  void dispose() {
    left.dispose();
    right.dispose();
  }
}

class Workspace {
  Workspace(this.name, this.tabs, [this.active = 0]);
  String name;
  final List<TabModel> tabs;
  int active;
  TabModel get tab => tabs[active.clamp(0, tabs.length - 1)];
}

/// A finished action that can be taken back.
class Undoable {
  Undoable(this.label, this.undo, this.redo);
  final String label;
  final Future<void> Function() undo, redo;
}

/// A folder kept in the sidebar, on this device or on a saved connection.
class Pin {
  const Pin(this.conn, this.path);
  final ConnSpec? conn;
  final String path;
}

class FileClip {
  FileClip(this.entries, this.conn, this.cut);
  final List<Entry> entries;
  final ConnSpec? conn;
  final bool cut;
}

class AppState extends ChangeNotifier {
  AppState(this.dataDir);
  final String dataDir;

  // Settings
  ThemeMode theme = ThemeMode.system;
  double textScale = 1;
  bool bold = false;
  String? language;
  bool showHidden = false, grid = false, preview = false, sidebar = true;
  /// Part of the window the preview takes.
  double previewPart = 0.24;
  SortKey sort = SortKey.name;
  bool sortDesc = false;

  final connections = <ConnSpec>[];
  final workspaces = <Workspace>[];
  int workspace = 0;
  Workspace get ws => workspaces[workspace.clamp(0, workspaces.length - 1)];
  TabModel get tab => ws.tab;
  Pane get pane => tab.pane;

  List<Volume> volumes = [];
  Map<String, String> places = {};

  /// Cloud drives whose own programs keep a folder on this device.
  List<CloudFolder> clouds = [];
  final search = SearchService();
  FileClip? clip;
  final pins = <Pin>[];

  final jobs = <TransferJob>[];
  final _undo = <Undoable>[], _redo = <Undoable>[];
  Undoable? get nextUndo => _undo.lastOrNull;
  Undoable? get nextRedo => _redo.lastOrNull;
  bool _historyBusy = false;

  PeerServer? server;
  String shareFolder = '';
  String shareCode = '';
  bool shareReadOnly = true;

  /// Text opens in IngUn Text Editor, and the menus create files with it.
  bool editor = false;

  /// Whether [e] opens there by itself, unless it turns out not to be text.
  bool editorFirst(Entry e) => editor && editorOpens(e) && !openers.containsKey(e.ext);

  /// Programs chosen here by file extension; the rest open as the system does.
  /// An empty one is the system's choice where IngUn Text Editor would open it.
  final openers = <String, String>{};

  /// Opens a file on this device in the program chosen for its type, or in
  /// [id] this once; an empty [id] is the system's own choice, [editorId] is
  /// IngUn Text Editor.
  Future<bool> openFile(String path, [String? id]) async {
    if (id == editorId) return Handoff.edit(path);
    final e = Entry(path, p.basename(path), false, 0, 0);
    if (id == null && editorFirst(e) && await looksLikeText(path) && await Handoff.edit(path)) return true;
    final own = id ?? openers[e.ext] ?? '';
    if (own.isNotEmpty && await Native.openIn(path, own)) return true;
    // A program that was removed since must not leave its files unopenable.
    return id != null && id.isNotEmpty ? false : Native.openFile(path);
  }

  /// Lets Windows and macOS check files from other devices before they run.
  bool markForeign = true;
  int sharePort = 42042;
  String deviceName = '';

  final share = CloudShare();

  /// New versions of the app itself.
  final updates = Updates();

  /// CloudShare was opened once, and with that switched on.
  bool shareSeen = false;

  /// The person's own names for devices found by the network scan.
  final lanNames = LanNames();

  /// Messages for the snack bar.
  final messages = StreamController<String>.broadcast();
  void say(String s) => messages.add(s);
  void touch() => notifyListeners();

  final _vfs = <String, Vfs>{};
  Vfs vfs(ConnSpec? c) => _vfs.putIfAbsent(c?.id ?? '', () => Vfs.open(c));

  String get lang => language ?? systemLanguage();

  static Future<AppState> load() async {
    final dir = (await getApplicationSupportDirectory()).path;
    final a = AppState(dir);
    app = a;
    CloudKeys.onNew = (id, key) => unawaited(a._newKey(id, key));
    await a._read();
    await a.loadPlaces();
    Unpack.program = await Native.sevenZip();
    Unpack.decode = (names) => Native.decodeNames(names, a.lang);
    if (Unpack.supported) unawaited(a._waste.clear().catchError((Object e) => debugPrint('unpacking: $e')));
    if (a.workspaces.isEmpty) a.workspaces.add(Workspace('IngUn', [a.freshTab()]));
    return a;
  }

  TabModel freshTab([ConnSpec? c, String path = '']) => TabModel(Pane(c, path), Pane(null, ''));

  Future<void> loadPlaces() async {
    places = Native.knownFolders();
    volumes = await Native.volumes();
    if (Platform.isAndroid && volumes.isNotEmpty) {
      final r = volumes.first.path;
      for (final (k, n) in [('downloads', 'Download'), ('pictures', 'Pictures'), ('camera', 'DCIM'), ('documents', 'Documents'), ('music', 'Music'), ('videos', 'Movies')]) {
        final d = p.join(r, n);
        if (Directory(d).existsSync()) places[k] = d;
      }
    }
    Trash.volumes = [for (final v in volumes) v.path];
    unawaited(_loadClouds());
    if (_searching) {
      final (roots, slow) = _searchDrives();
      search.drives(roots, slow: slow);
    }
    notifyListeners();
  }

  bool _lookingForClouds = false;

  /// Apart from the rest: a cloud drive may take its time to answer.
  Future<void> _loadClouds() async {
    if (_lookingForClouds || Platform.isAndroid || Platform.environment.containsKey('FLUTTER_TEST')) return;
    _lookingForClouds = true;
    try {
      clouds = await compute(_findClouds, [for (final v in volumes) if (!v.network) (v.path, v.label)]);
      notifyListeners();
    } catch (e) {
      debugPrint('cloud drives: $e');
    } finally {
      _lookingForClouds = false;
    }
  }

  static List<CloudFolder> _findClouds(List<(String, String)> drives) =>
      findClouds(system: Platform.operatingSystem, env: Platform.environment, drives: drives, registry: Platform.isWindows ? Handoff.registryText : null);

  void startServices() {
    if (share.on && volumes.isNotEmpty) unawaited(share.start());
    if (_searching || volumes.isEmpty) return;
    _searching = true;
    final (roots, slow) = _searchDrives();
    unawaited(search.start(roots, p.join(dataDir, 'names'), slow: slow));
    if (searchServers) connections.where(_searches).forEach(search.server);
    // The list of versions before 1.5.
    unawaited(File(p.join(dataDir, 'names.idx')).delete().then((_) {}, onError: (Object _) {}));
  }

  bool _searching = false;

  /// Whether the search also finds what is on saved connections. Their folders
  /// are read once they are opened.
  bool searchServers = true;

  void setSearchServers(bool on) {
    change(() => searchServers = on);
    for (final c in connections) {
      on && _searches(c) ? search.server(c, visit: connected(c)) : search.leave(c.id, forget: true);
    }
  }

  /// Google, Microsoft and Dropbox limit how often an app may ask, too low to
  /// read a whole drive just for its names.
  static bool _searches(ConnSpec c) => !c.kind.signsIn;

  /// A folder on a server was opened.
  void visited(ConnSpec c) {
    if (searchServers && _searches(c) && connections.any((x) => x.id == c.id)) search.server(c, visit: true);
  }

  /// The drives to search, and those among them that may be slow to answer.
  (List<String>, Set<String>) _searchDrives() {
    final here = [for (final v in volumes) if (!ejecting.contains(v.path)) v];
    final roots = Platform.isMacOS || Platform.isLinux
        // The system disk itself holds little a person looks for by name.
        ? [?places['home'], ?places['applications'], for (final v in here) if (v.path != '/') v.path]
        : [for (final v in here) if (v.total > 0 || v.network || Platform.isAndroid) v.path];
    return (roots, {for (final v in here) if (v.network) v.path});
  }

  /// What a folder is called where only its name is shown.
  String folderName(ConnSpec? conn, String path) {
    if (conn != null && (path == '/' || path.isEmpty)) return conn.label;
    final cloud = conn == null ? clouds.where((c) => c.path == path).firstOrNull : null;
    if (cloud != null) return cloud.label;
    final v = volumes.where((v) => v.path == path && conn == null).firstOrNull;
    if (v != null) return v.label;
    final b = conn == null ? p.basename(path) : path.split('/').where((s) => s.isNotEmpty).last;
    return b.isEmpty ? path : b;
  }

  // ---- pinned folders

  static p.Context _paths(ConnSpec? c) => c == null ? p.context : p.posix;

  int _pinAt(ConnSpec? c, String path) => pins.indexWhere((x) => x.conn?.id == c?.id && _paths(c).equals(x.path, path));
  bool isPinned(ConnSpec? c, String path) => _pinAt(c, path) >= 0;

  /// A folder on a connection that is not saved could not be opened again.
  bool canPin(ConnSpec? c) => c == null || connections.any((x) => x.id == c.id);

  /// Pins folders below the ones already there; false if all of them were.
  bool pin(ConnSpec? c, Iterable<String> paths) {
    if (!canPin(c)) return false;
    final before = pins.length;
    for (final x in paths) {
      if (!isPinned(c, x)) pins.add(Pin(c, x));
    }
    if (pins.length == before) return false;
    saveSoon();
    notifyListeners();
    return true;
  }

  void unpin(ConnSpec? c, String path) {
    final i = _pinAt(c, path);
    if (i >= 0) change(() => pins.removeAt(i));
  }

  void movePin(int from, int to) => change(() => pins.insert(to, pins.removeAt(from)));

  /// Keeps pins on folders that this app renamed or moved, and on those inside.
  void _repin(List<(String, String)> pairs, ConnSpec? from, ConnSpec? to) {
    if (!canPin(to)) return;
    final a = _paths(from), b = _paths(to);
    var changed = false;
    for (var i = 0; i < pins.length; i++) {
      final x = pins[i];
      if (x.conn?.id != from?.id) continue;
      for (final (old, now) in pairs) {
        if (!a.equals(old, x.path) && !a.isWithin(old, x.path)) continue;
        final rest = a.relative(x.path, from: old);
        pins[i] = Pin(to, rest == '.' ? now : b.joinAll([now, ...a.split(rest)]));
        changed = true;
        break;
      }
    }
    if (changed) {
      _dropTwins();
      saveSoon();
      notifyListeners();
    }
  }

  /// One pin a folder: a folder may take the place of another that was pinned.
  void _dropTwins() {
    final all = [...pins];
    pins.clear();
    for (final x in all) {
      if (!isPinned(x.conn, x.path)) pins.add(x);
    }
  }

  // ---- persistence

  File get _file => File(p.join(dataDir, 'ingun.json'));
  Timer? _saving;
  void saveSoon() {
    _saving?.cancel();
    _saving = Timer(const Duration(milliseconds: 600), save);
  }

  /// Encrypted passwords by connection id, so saving does not re-encrypt.
  final _secrets = <String, (String, String)>{};

  /// Another program's file dialog: the settings belong to the app's own
  /// window, which may be open at the same time.
  bool guest = false;

  Future<void> save() async {
    if (guest) return;
    Map<String, Object?> pane(Pane x) => {'c': x.conn?.id, 'p': x.path};
    final j = {
      'theme': theme.name, 'textScale': textScale, 'bold': bold, 'language': language, 'hidden': showHidden,
      'grid': grid, 'preview': preview, 'previewPart': previewPart, 'sidebar': sidebar, 'sort': sort.name, 'desc': sortDesc,
      'share': {'folder': shareFolder, 'downloadOnly': shareReadOnly, 'port': sharePort}, 'markForeign': markForeign, 'searchServers': searchServers, 'openWith': openers, 'textEditor': editor,
      'lanNames': lanNames.toJson(),
      'cloudShare': {'on': share.on, 'seen': shareSeen},
      'connections': [
        for (final c in connections) {...c.toJson(), 'secret': _secrets[c.id]?.$1 ?? '', 'proxySecret': _secrets[c.id]?.$2 ?? ''}
      ],
      'pins': [for (final x in pins) {'c': x.conn?.id, 'p': x.path}],
      'workspace': workspace,
      'workspaces': [
        for (final w in workspaces)
          {
            'name': w.name, 'active': w.active,
            'tabs': [for (final t in w.tabs) {'l': pane(t.left), 'r': pane(t.right), 'dual': t.dual}],
          }
      ],
    };
    try {
      final t = File('${_file.path}.tmp');
      await t.writeAsString(jsonEncode(j), flush: true);
      await t.rename(_file.path);
    } catch (e) {
      debugPrint('save: $e');
    }
  }

  /// A cloud drive replaced the key that opens it.
  Future<void> _newKey(String id, String key) async {
    for (final c in [...connections, for (final x in pins) ?x.conn, for (final x in _panes) ?x.conn]) {
      if (c.id == id) c.password = key;
    }
    if (!connections.any((c) => c.id == id)) return;
    _secrets[id] = (await Native.protect(key), _secrets[id]?.$2 ?? '');
    saveSoon();
  }

  Future<void> _read() async {
    Map<String, dynamic> j;
    try {
      j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
    } catch (_) {
      return;
    }
    try {
      theme = ThemeMode.values.byName(j['theme'] as String);
      textScale = (j['textScale'] as num).toDouble().clamp(0.8, 1.6);
      bold = j['bold'] as bool;
      language = j['language'] as String?;
      showHidden = j['hidden'] as bool;
      grid = j['grid'] as bool;
      preview = j['preview'] as bool;
      previewPart = (j['previewPart'] as num? ?? 0.24).toDouble();
      sidebar = j['sidebar'] as bool;
      sort = SortKey.values.byName(j['sort'] as String);
      sortDesc = j['desc'] as bool;
      final sh = j['share'] as Map<String, dynamic>;
      shareFolder = sh['folder'] as String;
      // Up to 1.1 this was saved as "readOnly" and off unless chosen.
      shareReadOnly = sh['downloadOnly'] as bool? ?? true;
      markForeign = j['markForeign'] as bool? ?? true;
      searchServers = j['searchServers'] as bool? ?? true;
      sharePort = sh['port'] as int;
      editor = j['textEditor'] as bool? ?? false;
      openers.addAll((j['openWith'] as Map<String, dynamic>? ?? const {}).cast<String, String>());
      lanNames.read(j['lanNames']);
      final near = j['cloudShare'] as Map<String, dynamic>? ?? const {};
      share.on = near['on'] == true;
      shareSeen = near['seen'] == true;
      for (final c in (j['connections'] as List).cast<Map<String, dynamic>>()) {
        final s = ConnSpec.fromJson(c);
        _secrets[s.id] = (c['secret'] as String, c['proxySecret'] as String);
        s.password = await Native.unprotect(c['secret'] as String);
        s.proxyPassword = await Native.unprotect(c['proxySecret'] as String);
        connections.add(s);
      }
      for (final x in (j['pins'] as List? ?? const []).cast<Map<String, dynamic>>()) {
        final c = connections.where((c) => c.id == x['c']).firstOrNull;
        if (x['c'] == null || c != null) pins.add(Pin(c, x['p'] as String));
      }
      _dropTwins();
      Pane pane(Map<String, dynamic> x) {
        final id = x['c'] as String?;
        final c = connections.where((c) => c.id == id).firstOrNull;
        return id != null && c == null ? Pane(null, '') : Pane(c, x['p'] as String);
      }

      for (final w in (j['workspaces'] as List).cast<Map<String, dynamic>>()) {
        final tabs = [
          for (final t in (w['tabs'] as List).cast<Map<String, dynamic>>())
            TabModel(pane(t['l'] as Map<String, dynamic>), pane(t['r'] as Map<String, dynamic>), dual: t['dual'] as bool)
        ];
        if (tabs.isNotEmpty) workspaces.add(Workspace(w['name'] as String, tabs, w['active'] as int));
      }
      workspace = j['workspace'] as int;
    } catch (e) {
      debugPrint('settings partly unreadable: $e');
    }
  }

  void change(void Function() f) {
    f();
    saveSoon();
    notifyListeners();
  }

  void setView(void Function() f) {
    f();
    for (final w in workspaces) {
      for (final t in w.tabs) {
        t.left.reapply();
        t.right.reapply();
      }
    }
    saveSoon();
    notifyListeners();
  }

  // ---- tabs

  void openTab([ConnSpec? c, String path = '']) {
    final t = freshTab(c, path);
    ws.tabs.add(t);
    ws.active = ws.tabs.length - 1;
    unawaited(t.left.refresh());
    saveSoon();
    notifyListeners();
  }

  /// What another program asked to see: a folder, or the one a file is in.
  void openPath(String path) => openTab(null, path.isNotEmpty && FileSystemEntity.isFileSync(path) ? p.dirname(path) : path);

  void showTab(int i) {
    if (i < 0 || i >= ws.tabs.length) return;
    ws.active = i;
    refreshVisible();
    saveSoon();
    notifyListeners();
  }

  void closeTab(int i) {
    final t = ws.tabs.removeAt(i);
    if (ws.tabs.isEmpty) ws.tabs.add(freshTab());
    if (ws.active >= i && ws.active > 0) ws.active--;
    refreshVisible();
    saveSoon();
    notifyListeners();
    // The widgets showing it are gone after this frame.
    Timer(const Duration(seconds: 1), t.dispose);
  }

  void moveTab(int from, int to) {
    final cur = ws.tab;
    final t = ws.tabs.removeAt(from);
    ws.tabs.insert(to, t);
    ws.active = ws.tabs.indexOf(cur);
    saveSoon();
    notifyListeners();
  }

  void showWorkspace(int i) {
    workspace = i;
    refreshVisible();
    saveSoon();
    notifyListeners();
  }

  void addWorkspace(String name) {
    workspaces.add(Workspace(name, [freshTab()]));
    showWorkspace(workspaces.length - 1);
  }

  void removeWorkspace(int i) {
    if (workspaces.length < 2) return;
    final w = workspaces.removeAt(i);
    workspace = workspace.clamp(0, workspaces.length - 1);
    showWorkspace(workspace);
    Timer(const Duration(seconds: 1), () {
      for (final t in w.tabs) {
        t.dispose();
      }
    });
  }

  void activate(int side) {
    if (tab.active == side) return;
    tab.active = side;
    notifyListeners();
  }

  void toggleDual() {
    final t = tab;
    t.dual = !t.dual;
    if (t.dual) {
      if (t.right.isHome && !t.left.isHome) {
        unawaited(t.right.go(t.left.conn, t.left.path, history: false));
      } else {
        unawaited(t.right.refresh(quiet: true));
      }
    } else {
      t.active = 0;
    }
    saveSoon();
    notifyListeners();
  }

  void refreshVisible() {
    unawaited(tab.left.refresh(quiet: tab.left.entries.isNotEmpty));
    if (tab.dual) unawaited(tab.right.refresh(quiet: tab.right.entries.isNotEmpty));
  }

  void refreshWhere(ConnSpec? c, Set<String> dirs) {
    for (final x in [tab.left, if (tab.dual) tab.right]) {
      if (x.conn?.id == c?.id && dirs.contains(x.path)) unawaited(x.refresh(quiet: true));
    }
  }

  // ---- connections

  Future<void> saveConnection(ConnSpec c) async {
    final i = connections.indexWhere((x) => x.id == c.id);
    i < 0 ? connections.add(c) : connections[i] = c;
    // Pins and open folders must not go on with the old address or password.
    for (var k = 0; k < pins.length; k++) {
      if (pins[k].conn?.id == c.id) pins[k] = Pin(c, pins[k].path);
    }
    for (final x in _panes) {
      if (x.conn?.id == c.id) x.conn = c;
    }
    _secrets[c.id] = (await Native.protect(c.password), await Native.protect(c.proxyPassword));
    unawaited(_vfs.remove(c.id)?.close());
    if (searchServers && _searches(c)) search.server(c);
    saveSoon();
    notifyListeners();
  }

  Iterable<Pane> get _panes => [for (final w in workspaces) for (final t in w.tabs) ...[t.left, t.right]];

  /// Whether a saved connection is open now.
  bool connected(ConnSpec c) => _vfs.containsKey(c.id);

  /// Closes a connection but keeps it in the list. False while files are
  /// being copied over it.
  Future<bool> disconnect(ConnSpec c) async {
    if (jobs.any((j) => j.active && (j.spec.from?.id == c.id || j.spec.to?.id == c.id))) return false;
    final v = _vfs.remove(c.id);
    search.leave(c.id);
    for (final x in _panes) {
      if (x.conn?.id == c.id) unawaited(x.go(null, ''));
    }
    notifyListeners();
    await v?.close();
    return true;
  }

  // ---- drives

  /// Paths of drives that are being ejected.
  final ejecting = <String>{};

  /// Runs [work] while this app keeps its hands off [leaving], the drives of
  /// one disk. Null = files are being copied there, or it is leaving already.
  Future<T?> _lettingGo<T>(List<String> leaving, Future<T> Function() work, {required bool Function(T) gone, bool Function(T)? later}) async {
    bool on(String path) => leaving.any((r) => p.equals(r, path) || p.isWithin(r, path));
    if (jobs.any((j) => j.active && ((j.spec.from == null && j.spec.sources.any((e) => on(e.path))) || (j.spec.to == null && on(j.spec.destDir))))) {
      return null;
    }
    ejecting.addAll(leaving);
    notifyListeners();
    final panes = [for (final x in _panes) if (x.conn == null && !x.isHome && on(x.path)) x];
    await Future.wait([for (final x in panes) x.release(), search.release(leaving)]);
    // Windows starts programs inside the folder they were opened from.
    if (on(Directory.current.path)) Directory.current = dataDir;
    final r = await work();
    ejecting.removeAll(leaving);
    if (gone(r)) {
      for (final x in panes) {
        if (on(x.path)) unawaited(x.go(null, ''));
      }
      await loadPlaces();
    } else {
      search.resume(leaving);
    }
    for (final x in panes) {
      if (!(later?.call(r) ?? false)) x.resume();
    }
    notifyListeners();
    return r;
  }

  /// Ejects a drive or disconnects a network drive. Everything on the same
  /// disk leaves with it, and this app lets go of all of it first.
  Future<EjectResult> eject(Volume v, {bool force = false}) async {
    if (ejecting.contains(v.path)) return const EjectResult(EjectState.busy);
    final leaving = [for (final x in volumes) if (x.path == v.path || (v.disk.isNotEmpty && x.disk == v.disk)) x.path];
    return await _lettingGo(leaving, () async {
          try {
            return await Native.eject(v, force: force);
          } catch (e) {
            return EjectResult(EjectState.failed, why: describeError(e));
          }
        },
            gone: (r) => r.state == EjectState.ok,
            // On Android the drive is still to be ejected by hand; see [volumesChanged].
            later: (r) => r.state == EjectState.system) ??
        const EjectResult(EjectState.copying);
  }

  /// The disc or drive that is being written.
  BurnJob? burning;

  /// Writes something, one at a time. [over]: drives that it replaces. Null =
  /// files are still being copied there.
  Future<(BurnState, String)?> burn(BurnJob job, Future<(BurnState, String)> Function() work, {List<String> over = const []}) async {
    burning = job;
    var shown = -1;
    void tell() {
      final percent = (job.part * 100).round();
      if (percent == shown) return;
      shown = percent;
      unawaited(Native.transferNotice(job.title, percent));
    }

    job.addListener(tell);
    tell();
    try {
      return await _lettingGo(over, work, gone: (_) => job.touched);
    } finally {
      job.removeListener(tell);
      burning = null;
      notice();
      notifyListeners();
    }
  }

  /// Drives came or went. Tabs that showed one that is gone return to the start page.
  Future<void> volumesChanged() async {
    final before = {for (final v in volumes) v.path};
    await loadPlaces();
    final now = {for (final v in volumes) v.path};
    for (final x in _panes) {
      if (x.conn != null || x.isHome) continue;
      if (before.difference(now).any((r) => p.equals(r, x.path) || p.isWithin(r, x.path))) {
        await x.release();
        x._released = false;
        unawaited(x.go(null, ''));
      } else if (x._released && !ejecting.any((r) => p.equals(r, x.path) || p.isWithin(r, x.path))) {
        x.resume();
      }
    }
  }

  void removeConnection(ConnSpec c) {
    connections.removeWhere((x) => x.id == c.id);
    pins.removeWhere((x) => x.conn?.id == c.id);
    search.leave(c.id, forget: true);
    _secrets.remove(c.id);
    unawaited(_vfs.remove(c.id)?.close());
    for (final w in workspaces) {
      for (final t in w.tabs) {
        for (final x in [t.left, t.right]) {
          if (x.conn?.id == c.id) unawaited(x.go(null, '', history: false));
        }
      }
    }
    saveSoon();
    notifyListeners();
  }

  Future<void> startSharing() async {
    if (shareFolder.isEmpty) shareFolder = places['downloads'] ?? places['home'] ?? volumes.first.path;
    shareCode = PeerServer.newCode();
    if (deviceName.isEmpty) deviceName = await Native.deviceName();
    final s = PeerServer(root: shareFolder, code: shareCode, deviceName: deviceName, port: sharePort, readOnly: shareReadOnly, mark: markForeign);
    try {
      await s.start();
      server = s;
      notice();
    } catch (e) {
      say(describeError(e));
    }
    saveSoon();
    notifyListeners();
  }

  Future<void> stopSharing() async {
    await server?.stop();
    server = null;
    notice();
    notifyListeners();
  }

  // ---- transfers

  int get activeJobs => jobs.where((j) => j.active).length;

  /// Queues a copy or move. Two run at once; more would only fight over
  /// the same disk or link.
  Future<JobResult> transfer(List<Entry> src, ConnSpec? from, ConnSpec? to, String dest,
      {required bool move, Conflict conflict = Conflict.keepBoth, List<String>? names, bool record = true}) async {
    final job = TransferJob(
        JobSpec(sources: src, from: from, to: to, destDir: dest, move: move, conflict: conflict, names: names, mark: markForeign,
            parallel: from == null && to == null ? 4 : 3),
        '${src.length == 1 ? src.first.name : tr('items', ['${src.length}'])} → ${to?.label ?? ''}${to == null ? p.basename(dest) : ''}');
    jobs.add(job);
    job.onChange = () {
      notifyListeners();
      notice();
    };
    notifyListeners();
    _pump();
    final r = await job.done.future;
    _pump();
    for (final (_, b) in r.pairs) {
      search.touched(b, to?.id ?? '');
    }
    refreshWhere(to, {dest});
    if (move) {
      for (final e in src) {
        search.touched(e.path, from?.id ?? '');
      }
      _repin(r.pairs, from, to);
    }
    if (move) refreshWhere(from, {for (final e in src) vfs(from).parent(e.path)});
    if (r.errors.isNotEmpty) say(r.errors.first);
    if (record && r.clean && r.pairs.isNotEmpty) _recordTransfer(r.pairs, from, to, move);
    return r;
  }

  late final _waste = UnpackWaste(dataDir);

  /// Unpacks an archive on this device into the folder [into]. Shown and
  /// queued like a copy; what went wrong is in the job and is left to the caller.
  Future<UnpackJob> unpack(String archive, String into, Contents contents, {String password = '', bool ownFolder = true}) async {
    final job = UnpackJob(archive, into, contents, password: password, ownFolder: ownFolder, keepWaste: _waste.keep);
    jobs.add(job);
    job.onChange = () {
      notifyListeners();
      notice();
    };
    notifyListeners();
    _pump();
    final r = await job.done.future;
    _pump();
    for (final (_, b) in r.pairs) {
      search.touched(b);
    }
    refreshWhere(null, {into});
    if (r.pairs.isNotEmpty) _recordNew(job.title, r.pairs);
    return job;
  }

  void _pump() {
    var running = jobs.where((j) => j.state == JobState.running || j.state == JobState.paused).length;
    for (final j in jobs.where((j) => j.state == JobState.queued).toList()) {
      if (running >= 2) break;
      running++;
      unawaited(j.run());
    }
  }

  void clearFinished() {
    jobs.removeWhere((j) => !j.active);
    notifyListeners();
  }

  /// Drops what was kept for a connection that will not come back.
  void forget(ConnSpec c) => _vfs.remove(c.id)?.close();

  /// Someone is signing in with the browser. Android soon stops apps that are
  /// out of sight unless they show a notice.
  String? signingIn;

  int _lastNotice = 0;
  void notice() {
    if (!Platform.isAndroid) return;
    final act = jobs.where((j) => j.active).toList();
    final now = DateTime.now().millisecondsSinceEpoch;
    if (act.isNotEmpty && now - _lastNotice < 1000) return;
    // Quick copies need no notification, nor the question for permission.
    if (act.isNotEmpty && act.every((j) => j.age.inMilliseconds < 1500)) return;
    _lastNotice = now;
    final inn = share.incoming;
    if (act.isEmpty && inn != null) {
      unawaited(Native.transferNotice(tr('csReceiving', [inn.offer.from]), inn.offer.bytes == 0 ? 0 : (inn.bytes * 100 ~/ inn.offer.bytes).clamp(0, 100)));
    } else if (act.isEmpty && updates.downloading) {
      unawaited(Native.transferNotice(tn('downloading', ['${updates.found?.version}']), (updates.part * 100).floor()));
    } else if (act.isEmpty) {
      unawaited(Native.transferNotice(signingIn ?? (server == null ? null : tr('ipTransfer'))));
    } else {
      final pr = act.first.progress;
      unawaited(Native.transferNotice(act.first.title, pr.totalBytes == 0 ? 0 : pr.bytes * 100 ~/ pr.totalBytes));
    }
  }

  // ---- undoable actions

  void _record(Undoable u) {
    _undo.add(u);
    if (_undo.length > 100) _undo.removeAt(0);
    _redo.clear();
    notifyListeners();
  }

  Future<void> _history(List<Undoable> from, List<Undoable> to, Future<void> Function(Undoable) f, String word) async {
    if (_historyBusy) return;
    final u = from.lastOrNull;
    if (u == null) {
      say(tr('nothingToUndo'));
      return;
    }
    _historyBusy = true;
    from.removeLast();
    try {
      await f(u);
      to.add(u);
      say('$word: ${u.label}');
    } catch (e) {
      say(describeError(e));
    }
    _historyBusy = false;
    refreshVisible();
    notifyListeners();
  }

  Future<void> undo() => _history(_undo, _redo, (u) => u.undo(), tr('undo'));
  Future<void> redo() => _history(_redo, _undo, (u) => u.redo(), tr('redo'));

  void _recordNew(String label, List<(String, String)> pairs) {
    var binned = <Trashed>[];
    _record(Undoable(label, () async {
      binned = await Trash.put([for (final x in pairs) x.$2]);
    }, () async {
      for (final t in binned) {
        await Trash.restore(t);
      }
    }));
  }

  void _recordTransfer(List<(String, String)> pairs, ConnSpec? from, ConnSpec? to, bool move) {
    // Copies on a server are left to the person: deleting there is final.
    if (to != null || from != null) return;
    if (!move) return _recordNew('${tr('copy')} (${pairs.length})', pairs);
    Future<void> shift(List<(String, String)> list) async {
      final groups = <String, List<(Entry, String)>>{};
      for (final (a, b) in list) {
        final e = await LocalVfs().stat(a);
        if (e == null) throw VfsException('File not found: $a');
        if (await LocalVfs().stat(b) != null) throw VfsException('Already exists: $b');
        (groups[p.dirname(b)] ??= []).add((e, p.basename(b)));
      }
      for (final g in groups.entries) {
        final r = await transfer([for (final x in g.value) x.$1], null, null, g.key,
            move: true, names: [for (final x in g.value) x.$2], record: false);
        if (r.errors.isNotEmpty) throw VfsException(r.errors.first);
      }
    }

    _record(Undoable('${tr('move')} (${pairs.length})', () => shift([for (final (a, b) in pairs) (b, a)]), () => shift(pairs)));
  }

  Future<bool> rename(Pane at, List<(String, String)> pairs) async {
    final conn = at.conn;
    Future<void> run(List<(String, String)> x) async {
      await renameAll(vfs(conn), x);
      for (final (_, b) in x) {
        search.touched(b, conn?.id ?? '');
      }
      _repin(x, conn, conn);
    }

    try {
      await run(pairs);
    } catch (e) {
      say(describeError(e));
      return false;
    }
    _record(Undoable('${tr('rename')} (${pairs.length})', () => run([for (final (a, b) in pairs) (b, a)]), () => run(pairs)));
    await at.refresh(quiet: true, select: pairs.first.$2);
    return true;
  }

  Future<void> newFolder(Pane at, String name) async {
    final conn = at.conn;
    final path = at.vfs.join(at.path, name);
    try {
      if (await at.vfs.stat(path) != null) throw VfsException('Already exists: $name');
      await at.vfs.mkdir(path);
      search.touched(path, conn?.id ?? '');
      _record(Undoable('${tr('newFolder')} $name', () async {
        final v = vfs(conn);
        if ((await v.list(path)).isNotEmpty) throw VfsException('Folder is no longer empty');
        await v.delete(Entry(path, name, true, 0, 0));
      }, () => vfs(conn).mkdir(path)));
      await at.refresh(quiet: true, select: path);
    } catch (e) {
      say(describeError(e));
    }
  }

  /// Makes an empty file on this device and returns its path, or null after
  /// telling the person why not.
  Future<String?> newFile(Pane at, String name) async {
    final path = at.vfs.join(at.path, name);
    Future<void> make() => File(longPath(path)).create(exclusive: true);
    try {
      if (await at.vfs.stat(path) != null) throw VfsException('Already exists: $name');
      await make();
      search.touched(path, '');
      _record(Undoable('${tx('newFile')} $name', () async {
        // What was written in it since must not vanish.
        if (await File(longPath(path)).length() > 0) throw VfsException('File is no longer empty');
        await File(longPath(path)).delete();
      }, make));
      await at.refresh(quiet: true, select: path);
      return path;
    } catch (e) {
      say(describeError(e));
      return null;
    }
  }

  /// Local items go to the bin; [forever] and servers delete for good, which
  /// the UI confirms first. Returns what went wrong, after telling the person.
  Future<String?> delete(Pane at, List<Entry> items, {bool forever = false}) async {
    final conn = at.conn;
    String? error;
    try {
      if (conn == null && !forever) {
        final paths = [for (final e in items) e.path];
        var binned = await Trash.put(paths);
        if (binned.length == paths.length) {
          _record(Undoable('${tr('delete')} (${paths.length})', () async {
            for (final t in binned) {
              await Trash.restore(t);
            }
          }, () async => binned = await Trash.put(paths)));
        }
      } else if (conn == null) {
        await compute(_deleteAll, items);
      } else {
        for (final e in items) {
          await vfs(conn).delete(e);
        }
      }
    } catch (e) {
      error = describeError(e);
      say(error);
    }
    for (final e in items) {
      search.touched(e.path, conn?.id ?? '');
    }
    at.selected.clear();
    await at.refresh(quiet: true);
    return error;
  }

  void setClip(Pane from, bool cut) {
    final s = from.selection;
    if (s.isEmpty) return;
    clip = FileClip(s, from.conn, cut);
    if (from.conn == null) unawaited(Native.setClipboardFiles([for (final e in s) e.path], cut));
    notifyListeners();
  }
}

// Top level, so only the list itself crosses into the other isolate.
Future<void> _deleteAll(List<Entry> items) async {
  for (final e in items) {
    await LocalVfs().delete(e);
  }
}

String systemLanguage() {
  for (final l in PlatformDispatcher.instance.locales) {
    final m = matchLanguage(l);
    if (m != null) return m;
  }
  return 'en';
}
