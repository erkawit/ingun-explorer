import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/local_fs.dart';
import '../core/native.dart';
import '../core/natural.dart';
import '../core/office.dart';
import '../core/vfs.dart';
import '../i18n.dart';
import '../state.dart';
import 'office_view.dart';
import 'pdf_view.dart';
import 'share.dart';
import 'theme.dart';

/// Reads text whatever its encoding: UTF-8, UTF-16 with a mark, or Thai
/// Windows files (code page 874).
String decodeText(Uint8List b) {
  if (b.length >= 2 && ((b[0] == 0xFF && b[1] == 0xFE) || (b[0] == 0xFE && b[1] == 0xFF))) {
    final little = b[0] == 0xFF;
    return String.fromCharCodes([
      for (var i = 2; i + 1 < b.length; i += 2) little ? b[i] | b[i + 1] << 8 : b[i] << 8 | b[i + 1]
    ]);
  }
  // A cut at the read limit can split the last character.
  for (var cut = 0; cut < 4 && cut < b.length; cut++) {
    if (cut > 0 && b[b.length - cut] < 0xC2) continue;
    try {
      final s = utf8.decode(Uint8List.sublistView(b, 0, b.length - cut));
      return s.startsWith('\uFEFF') ? s.substring(1) : s;
    } on FormatException {
      continue;
    }
  }
  return String.fromCharCodes([for (final c in b) c >= 0xA1 && c <= 0xFB ? c + 0xD60 : c]);
}

/// Loads a preview without ever pulling a large file into memory.
class PreviewBody extends StatefulWidget {
  const PreviewBody({super.key, required this.entry, required this.conn, this.large = false});
  final Entry entry;
  final ConnSpec? conn;
  final bool large;
  @override
  State<PreviewBody> createState() => _PreviewBodyState();
}

class _PreviewBodyState extends State<PreviewBody> {
  late Future<Widget> _body;

  @override
  void initState() {
    super.initState();
    _body = _load();
  }

  @override
  void didUpdateWidget(PreviewBody old) {
    super.didUpdateWidget(old);
    if (old.entry.path != widget.entry.path || old.entry.modified != widget.entry.modified || old.conn?.id != widget.conn?.id) {
      _drop(_temporary);
      _temporary = null;
      _body = _load();
    }
  }

  Future<Widget> _load() async {
    final e = widget.entry, conn = widget.conn;
    // Skimming with the arrow keys should not start work for every file.
    await Future<void>.delayed(const Duration(milliseconds: 60));
    if (!mounted) return const SizedBox();
    if (e.isDir) {
      if (conn != null) return _icon(e);
      final (n, bytes, more) = await _measure(e.path);
      return Column(mainAxisSize: MainAxisSize.min, children: [
        _icon(e),
        const SizedBox(height: 8),
        Text('${more ? '> ' : ''}${tr('items', ['$n'])}, ${more ? '> ' : ''}${formatSize(bytes)}'),
      ]);
    }
    final px = widget.large ? 2048 : 900;
    if (flutterImageExt.contains(e.ext)) {
      ImageProvider img;
      if (conn == null) {
        img = FileImage(File(longPath(e.path)));
      } else {
        if (e.size > 24 * 1024 * 1024) return _icon(e);
        img = MemoryImage(await _head(e, e.size));
      }
      return InteractiveViewer(
        maxScale: 8,
        child: Image(
            image: ResizeImage(img, width: px, height: px, policy: ResizeImagePolicy.fit),
            fit: BoxFit.contain,
            gaplessPlayback: true,
            errorBuilder: (_, _, _) => _icon(e)),
      );
    }
    if (e.ext == 'pdf') {
      final path = conn == null ? e.path : await _fetch(e);
      final pages = path == null ? null : await Native.pdfPages(path);
      if (pages != null) return PdfView(path: path!, pages: pages);
    }
    if (officeExt.contains(e.ext) && e.size < _mostDocument) {
      try {
        final b = await _head(e, _mostDocument);
        final d = await _parse(b, e.ext);
        return OfficeView(key: ValueKey(e.path), office: d);
      } catch (x) {
        // Damaged, protected or not what its name says; the system may know more.
        debugPrint('preview ${e.ext}: $x');
      }
    }
    if (textExt.contains(e.ext) || (e.ext.isEmpty && e.size < 65536)) {
      final b = await _head(e, 128 * 1024);
      if (!b.take(2000).contains(0) || (b.length > 1 && b[0] >= 0xFE)) {
        return SizedBox(
          width: double.infinity,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(14),
            child: SelectableText('${decodeText(b)}${e.size > b.length ? '\n…' : ''}',
                style: const TextStyle(fontFamily: 'monospace', fontFamilyFallback: ['Consolas', 'Menlo', 'Anuphan'], fontSize: 13, height: 1.45)),
          ),
        );
      }
    }
    if (conn == null) {
      final t = await Native.thumbnail(e.path, widget.large ? 1200 : 600);
      if (t != null) return Image.memory(t, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => _icon(e));
    }
    return Column(mainAxisSize: MainAxisSize.min, children: [
      _icon(e),
      const SizedBox(height: 8),
      Text(tr('noPreview'), style: TextStyle(color: mounted ? Theme.of(context).colorScheme.onSurfaceVariant : null)),
    ]);
  }

  // Static, so that the isolate gets the bytes alone.
  static Future<Office> _parse(Uint8List b, String ext) => Isolate.run(() => readOffice(b, ext, decodeText));

  static const _mostDocument = 60 << 20;
  File? _temporary;

  /// The system reads PDFs from files only, so one on a server is brought here.
  Future<String?> _fetch(Entry e) async {
    if (e.size > _mostDocument) return null;
    final f = File('${Directory.systemTemp.createTempSync('ingun').path}/preview.pdf');
    await f.writeAsBytes(await _head(e, _mostDocument));
    if (!mounted) {
      _drop(f);
      return null;
    }
    _temporary = f;
    return f.path;
  }

  static void _drop(File? f) {
    try {
      f?.parent.deleteSync(recursive: true);
    } on FileSystemException {
      // Still open somewhere; the system clears its temporary folder.
    }
  }

  @override
  void dispose() {
    _drop(_temporary);
    super.dispose();
  }

  Future<Uint8List> _head(Entry e, int max) async {
    final out = BytesBuilder(copy: false);
    final v = Vfs.open(widget.conn);
    try {
      await for (final c in v.read(e.path)) {
        out.add(c);
        if (out.length >= max) break;
      }
    } finally {
      await v.close();
    }
    final b = out.takeBytes();
    return b.length > max ? Uint8List.sublistView(b, 0, max) : b;
  }

  static Future<(int, int, bool)> _measure(String path) => Isolate.run(() {
        var n = 0, bytes = 0;
        final w = Stopwatch()..start();
        final stack = [path];
        while (stack.isNotEmpty) {
          if (w.elapsedMilliseconds > 3000) return (n, bytes, true);
          try {
            for (final e in Directory(longPath(stack.removeLast())).listSync(followLinks: false)) {
              n++;
              if (e is Directory) {
                stack.add(e.path);
              } else {
                bytes += e.statSync().size;
              }
            }
          } catch (_) {}
        }
        return (n, bytes, false);
      });

  Widget _icon(Entry e) => Builder(builder: (context) {
        final (i, c) = iconFor(e, Theme.of(context).colorScheme);
        return Icon(i, size: 96, color: c);
      });

  @override
  Widget build(BuildContext context) => FutureBuilder<Widget>(
        future: _body,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const SizedBox();
          if (s.hasError) return Center(child: Padding(padding: const EdgeInsets.all(16), child: Text(describeError(s.error!), textAlign: TextAlign.center)));
          return Center(child: s.data);
        },
      );
}

class PreviewPane extends StatelessWidget {
  const PreviewPane({super.key, required this.pane});
  final Pane pane;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: pane,
        builder: (context, _) {
          final s = pane.selection;
          final cs = Theme.of(context).colorScheme;
          if (s.isEmpty) return Center(child: Icon(Icons.preview_outlined, size: 48, color: cs.outlineVariant));
          final e = s.last;
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Expanded(child: PreviewBody(entry: e, conn: pane.conn)),
            const Divider(),
            Padding(
              padding: const EdgeInsets.all(14),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(s.length == 1 ? e.name : tr('selected', ['${s.length}']), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                if (!e.isDir || s.length > 1)
                  Text(formatSize(s.fold(0, (a, b) => a + b.size)), style: TextStyle(color: cs.onSurfaceVariant)),
                Text(formatDate(e.modified), style: TextStyle(color: cs.onSurfaceVariant)),
              ]),
            ),
            if (pane.picking == null) ...[const Divider(), ShareBar(pane: pane)],
          ]);
        },
      );
}

/// Full-window look at one file; arrows move on, Space or Esc closes.
Future<void> quickLook(BuildContext context, Pane pane) async {
  if (pane.selection.isEmpty) return;
  var i = pane.entries.indexOf(pane.selection.last);
  await showDialog<void>(
    context: context,
    barrierColor: Colors.black54,
    builder: (c) => StatefulBuilder(builder: (c, set) {
      final e = pane.entries[i.clamp(0, pane.entries.length - 1)];
      void step(int d) {
        final n = i + d;
        if (n < 0 || n >= pane.entries.length) return;
        set(() => i = n);
        pane.click(n);
      }

      final cs = Theme.of(c).colorScheme;
      final small = MediaQuery.sizeOf(c).width < 700;
      return CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.space): () => Navigator.pop(c),
          const SingleActivator(LogicalKeyboardKey.arrowDown): () => step(1),
          const SingleActivator(LogicalKeyboardKey.arrowRight): () => step(1),
          const SingleActivator(LogicalKeyboardKey.arrowUp): () => step(-1),
          const SingleActivator(LogicalKeyboardKey.arrowLeft): () => step(-1),
        },
        child: Focus(
          autofocus: true,
          child: Dialog(
            insetPadding: EdgeInsets.all(small ? 8 : 48),
            clipBehavior: Clip.antiAlias,
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                child: Row(children: [
                  Expanded(child: Text(e.name, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
                  Text(e.isDir ? '' : formatSize(e.size), style: TextStyle(color: cs.onSurfaceVariant)),
                  if (pane.conn == null && !e.isDir)
                    IconButton(tooltip: tr('open'), onPressed: () => app.openFile(e.path), icon: const Icon(Icons.open_in_new, size: 20)),
                  IconButton(tooltip: tr('close'), onPressed: () => Navigator.pop(c), icon: const Icon(Icons.close, size: 20)),
                ]),
              ),
              const Divider(),
              Expanded(child: PreviewBody(entry: e, conn: pane.conn, large: true)),
              const Divider(),
              ShareBar(
                  pane: pane,
                  onDone: (_) {
                    Navigator.pop(c);
                    return context;
                  }),
            ]),
          ),
        ),
      );
    }),
  );
}

/// Small picture for the grid; falls back to the type icon.
class FileThumb extends StatefulWidget {
  const FileThumb({super.key, required this.entry, required this.local, required this.size});
  final Entry entry;
  final bool local;
  final double size;
  @override
  State<FileThumb> createState() => _FileThumbState();
}

class _FileThumbState extends State<FileThumb> {
  static final _cache = <String, Uint8List?>{};
  static int _running = 0;
  Uint8List? _bytes;

  String get _key => '${widget.entry.path}|${widget.entry.modified}';
  bool get _viaSystem =>
      widget.local && !widget.entry.isDir && !flutterImageExt.contains(widget.entry.ext) &&
      (videoExt.contains(widget.entry.ext) || imageExt.contains(widget.entry.ext) || widget.entry.ext == 'pdf' || docExt.contains(widget.entry.ext));

  @override
  void initState() {
    super.initState();
    if (_viaSystem) _fetch();
  }

  Future<void> _fetch() async {
    if (_cache.containsKey(_key)) {
      _bytes = _cache[_key];
      return;
    }
    while (_running >= 3) {
      await Future<void>.delayed(const Duration(milliseconds: 40));
      if (!mounted) return;
    }
    _running++;
    try {
      final b = await Native.thumbnail(widget.entry.path, 192);
      if (_cache.length > 300) _cache.remove(_cache.keys.first);
      _cache[_key] = b;
      if (mounted && b != null) setState(() => _bytes = b);
    } finally {
      _running--;
    }
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.entry;
    final (i, c) = iconFor(e, Theme.of(context).colorScheme);
    final icon = Icon(i, size: widget.size * 0.62, color: c);
    Widget framed(Widget w) => ClipRRect(borderRadius: BorderRadius.circular(6), child: w);
    if (_bytes != null) return framed(Image.memory(_bytes!, fit: BoxFit.contain, gaplessPlayback: true, errorBuilder: (_, _, _) => icon));
    if (widget.local && flutterImageExt.contains(e.ext)) {
      return framed(Image(
          image: ResizeImage(FileImage(File(longPath(e.path))), width: 256, height: 256, policy: ResizeImagePolicy.fit),
          fit: BoxFit.contain,
          gaplessPlayback: true,
          errorBuilder: (_, _, _) => icon));
    }
    return icon;
  }
}

