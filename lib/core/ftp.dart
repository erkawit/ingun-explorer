import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'net.dart';
import 'vfs.dart';

/// Small streaming FTP / FTPS client (passive mode).
class FtpVfs extends Vfs {
  FtpVfs(this.spec) : _dialer = Dialer(spec);
  final ConnSpec spec;
  final Dialer _dialer;

  Socket? _ctl;
  StreamSubscription<String>? _sub;
  final _lines = <String>[];
  Completer<void>? _wake;
  bool _closed = false;
  final bool _utf8 = true;
  bool _mlsd = false;
  bool _epsv = true;
  bool _protP = false;

  /// The control channel handles one command at a time.
  Future<void> _lock = Future.value();
  Future<T> _exclusive<T>(Future<T> Function() f) {
    final done = Completer<void>();
    final prev = _lock;
    _lock = done.future;
    return prev.then((_) => f()).whenComplete(done.complete);
  }

  bool _badCert(X509Certificate c) => spec.allowBadCert;

  void _attach(Socket s) {
    _ctl = s;
    // Events of a socket that was replaced (by TLS or a reconnect) are stale.
    void ended() {
      if (!identical(_ctl, s)) return;
      _closed = true;
      _signal();
    }

    var rest = '';
    _sub = s
        .cast<List<int>>()
        .transform(_utf8 ? const Utf8Decoder(allowMalformed: true) : latin1.decoder)
        .listen((text) {
      if (!identical(_ctl, s)) return;
      final lines = (rest + text).split('\n');
      rest = lines.removeLast();
      _lines.addAll([for (final l in lines) l.endsWith('\r') ? l.substring(0, l.length - 1) : l]);
      // Answers are short; a server that never stops talking is cut off.
      if (rest.length > 1 << 16 || _lines.length > 10000) {
        s.destroy();
        return ended();
      }
      if (lines.isNotEmpty) _signal();
    }, onError: (Object _) => ended(), onDone: ended);
  }

  void _signal() {
    final w = _wake;
    _wake = null;
    w?.complete();
  }

  Future<String> _line() async {
    final mine = _ctl;
    while (_lines.isEmpty || !identical(_ctl, mine)) {
      if (_closed || !identical(_ctl, mine)) {
        throw VfsException('The FTP server closed the connection');
      }
      await (_wake ??= Completer<void>()).future.timeout(const Duration(seconds: 60));
    }
    return _lines.removeAt(0);
  }

  Future<(int, String)> _reply() async {
    final first = await _line();
    final code = int.tryParse(first.length >= 3 ? first.substring(0, 3) : '') ?? 0;
    final text = StringBuffer(first);
    if (first.length > 3 && first[3] == '-') {
      while (true) {
        final l = await _line();
        if (text.length < 1 << 20) text.write('\n$l');
        if (l.startsWith('$code ')) break;
      }
    }
    return (code, text.toString());
  }

  Future<(int, String)> _cmd(String c) async {
    if (c.contains('\r') || c.contains('\n')) throw VfsException('Name contains a line break', permanent: true);
    _ctl!.add([...(_utf8 ? utf8.encode(c) : latin1.encode(c)), 13, 10]);
    return _reply();
  }

  Future<String> _ok(String c, {String? what}) async {
    final (code, text) = await _cmd(c);
    if (code >= 400 || code == 0) throw VfsException(what ?? text, permanent: code >= 500);
    return text;
  }

  Future<void> _ensure() async {
    if (_ctl != null && !_closed) return;
    _closed = false;
    _lines.clear();
    _protP = false;
    var s = await _dialer.connect(spec.host, spec.port);
    if (spec.tls == TlsMode.implicit) {
      s = await SecureSocket.secure(s, host: spec.host, onBadCertificate: _badCert);
    }
    _attach(s);
    try {
      final (hello, text) = await _reply();
      if (hello >= 400) throw VfsException(text);
      if (spec.tls == TlsMode.explicit) {
        await _ok('AUTH TLS');
        _sub!.pause();
        final sec = await SecureSocket.secure(s, host: spec.host, onBadCertificate: _badCert);
        _attach(sec);
      }
      final (u, ut) = await _cmd('USER ${spec.user.isEmpty ? 'anonymous' : spec.user}');
      if (u == 331) {
        await _ok('PASS ${spec.user.isEmpty ? 'anonymous@' : spec.password}', what: 'FTP login failed');
      } else if (u >= 400) {
        throw VfsException(ut, permanent: true);
      }
      final (fc, feat) = await _cmd('FEAT');
      final f = fc < 300 ? feat.toUpperCase() : '';
      _mlsd = f.contains('MLST');
      if (f.contains('UTF8')) await _cmd('OPTS UTF8 ON');
      if (spec.tls != TlsMode.none) {
        await _ok('PBSZ 0');
        await _ok('PROT P');
        _protP = true;
      }
      await _ok('TYPE I');
    } catch (_) {
      _drop();
      rethrow;
    }
  }

  void _drop() {
    _ctl?.destroy();
    _ctl = null;
    _closed = true;
    _signal();
  }

  Future<Socket> _data() async {
    int? port;
    if (_epsv) {
      final (c, t) = await _cmd('EPSV');
      port = c == 229 ? int.tryParse(RegExp(r'\|(\d+)\|').firstMatch(t)?.group(1) ?? '') : null;
      _epsv = port != null;
    }
    if (port == null) {
      final t = await _ok('PASV');
      final m = RegExp(r'(\d+),(\d+),(\d+),(\d+),(\d+),(\d+)').firstMatch(t);
      if (m == null) throw VfsException('Unexpected PASV answer');
      // The advertised address is ignored: behind NAT it is usually wrong,
      // and trusting it would let a server point us at other hosts.
      port = int.parse(m[5]!) * 256 + int.parse(m[6]!);
    }
    return _dialer.connect(spec.host, port);
  }

  Future<Socket> _tlsData(Socket s) async =>
      _protP ? await SecureSocket.secure(s, host: spec.host, onBadCertificate: _badCert) : s;

  /// Runs a download-type command and hands its bytes on.
  Stream<List<int>> _receive(List<String> before, String cmd) async* {
    final done = Completer<void>();
    final prev = _lock;
    _lock = done.future;
    await prev;
    Socket? d;
    var finished = false;
    try {
      await _ensure();
      d = await _data();
      for (final b in before) {
        await _ok(b);
      }
      await _ok(cmd);
      d = await _tlsData(d);
      yield* _protP ? _readTls(d) : d;
      final (code, text) = await _reply();
      finished = true;
      if (code >= 400) throw VfsException(text);
    } finally {
      d?.destroy();
      // An abandoned transfer leaves the control channel mid-reply.
      if (!finished) _drop();
      done.complete();
    }
  }

  /// Some servers end an encrypted download by waiting for our "close_notify",
  /// which Dart never sends, so both sides would wait forever. Once data stops
  /// arriving we close our sending half; the server takes that as the answer.
  /// If data was still due, the final reply or the size check reports it.
  Stream<List<int>> _readTls(Socket d) async* {
    final it = StreamIterator<List<int>>(d);
    var closed = false;
    while (true) {
      bool more;
      try {
        final next = it.moveNext();
        more = closed
            ? await next
            : await next.timeout(Duration(milliseconds: _waitsForGoodbye ? 80 : 800), onTimeout: () async {
                closed = true;
                unawaited(d.close().then((_) {}, onError: (Object _) {}));
                final m = await next.timeout(const Duration(seconds: 30));
                if (!m) _waitsForGoodbye = true;
                return m;
              });
      } on TlsException {
        if (!closed) rethrow;
        _waitsForGoodbye = true;
        return;
      }
      if (!more) return;
      yield it.current;
    }
  }

  // How each server ends encrypted transfers, learned once and shared by all
  // connections to it, so that only the first file pays for finding out.
  static final _goodbye = <String>{}, _silent = <String>{};
  String get _server => '${spec.host}:${spec.port}';
  bool get _waitsForGoodbye => _goodbye.contains(_server);
  set _waitsForGoodbye(bool _) => _goodbye.add(_server);

  static const _months = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];

  @override
  Future<List<Entry>> list(String path) async {
    await _exclusive(_ensure);
    final bytes = <int>[];
    // CWD first: LIST with a path argument breaks on names with spaces.
    await for (final c in _receive(['CWD $path'], _mlsd ? 'MLSD' : 'LIST -a')) {
      bytes.addAll(c);
    }
    final text = _utf8 ? utf8.decode(bytes, allowMalformed: true) : latin1.decode(bytes);
    final out = <Entry>[];
    for (final l in const LineSplitter().convert(text)) {
      final e = _mlsd ? parseMlsd(l, path) : parseList(l, path, DateTime.now());
      if (e != null && e.name != '.' && e.name != '..' && !e.name.contains('/')) out.add(e);
    }
    return out;
  }

  /// The folder this sign-in starts in, which may lie far below the root.
  Future<String> home() => _exclusive(() async {
        await _ensure();
        final (code, text) = await _cmd('PWD');
        final m = RegExp('"((?:[^"]|"")*)"').firstMatch(text);
        final path = m?[1]!.replaceAll('""', '"') ?? '';
        return code == 257 && path.startsWith('/') ? path : '/';
      });

  static Entry? parseMlsd(String l, String dir) {
    final i = l.indexOf(' ');
    if (i < 0) return null;
    final name = l.substring(i + 1);
    final facts = <String, String>{};
    for (final f in l.substring(0, i).split(';')) {
      final eq = f.indexOf('=');
      if (eq > 0) facts[f.substring(0, eq).toLowerCase()] = f.substring(eq + 1);
    }
    final type = (facts['type'] ?? '').toLowerCase();
    if (type == 'cdir' || type == 'pdir') return null;
    return Entry(dir.endsWith('/') ? '$dir$name' : '$dir/$name', name, type == 'dir',
        int.tryParse(facts['size'] ?? '') ?? 0, _stamp(facts['modify'] ?? ''),
        hidden: name.startsWith('.'));
  }

  static int _stamp(String m) {
    if (m.length < 14) return 0;
    int n(int a, int b) => int.tryParse(m.substring(a, b)) ?? 0;
    return DateTime.utc(n(0, 4), n(4, 6), n(6, 8), n(8, 10), n(10, 12), n(12, 14)).millisecondsSinceEpoch;
  }

  static Entry? parseList(String l, String dir, DateTime now) {
    String at(String n) => dir.endsWith('/') ? '$dir$n' : '$dir/$n';
    final u = RegExp(r'^([\-dl])\S{9}\S*\s+\S+\s+\S+\s+(?:\S+\s+)?(\d+)\s+(\w{3})\s+(\d{1,2})\s+(\d{1,2}:\d{2}|\d{4})\s(.+)$')
        .firstMatch(l);
    if (u != null) {
      var name = u[6]!;
      if (u[1] == 'l') name = name.split(' -> ').first;
      final mon = _months.indexOf(u[3]!.toLowerCase()) + 1;
      if (mon == 0) return null;
      DateTime t;
      if (u[5]!.contains(':')) {
        final hm = u[5]!.split(':').map(int.parse).toList();
        t = DateTime(now.year, mon, int.parse(u[4]!), hm[0], hm[1]);
        if (t.isAfter(now.add(const Duration(days: 1)))) {
          t = DateTime(now.year - 1, mon, int.parse(u[4]!), hm[0], hm[1]);
        }
      } else {
        t = DateTime(int.parse(u[5]!), mon, int.parse(u[4]!));
      }
      return Entry(at(name), name, u[1] == 'd', u[1] == 'd' ? 0 : int.parse(u[2]!), t.millisecondsSinceEpoch,
          hidden: name.startsWith('.'));
    }
    final w = RegExp(r'^(\d\d)-(\d\d)-(\d\d(?:\d\d)?)\s+(\d\d):(\d\d)(AM|PM)?\s+(<DIR>|\d+)\s+(.+)$').firstMatch(l);
    if (w == null) return null;
    var h = int.parse(w[4]!);
    if (w[6] == 'PM' && h < 12) h += 12;
    if (w[6] == 'AM' && h == 12) h = 0;
    var y = int.parse(w[3]!);
    if (y < 100) y += y < 70 ? 2000 : 1900;
    final t = DateTime(y, int.parse(w[1]!), int.parse(w[2]!), h, int.parse(w[5]!));
    final d = w[7] == '<DIR>';
    return Entry(at(w[8]!), w[8]!, d, d ? 0 : int.parse(w[7]!), t.millisecondsSinceEpoch);
  }

  @override
  Future<Entry?> stat(String path) async {
    if (path == '/' || path.isEmpty) return const Entry('/', '/', true, 0, 0);
    // SIZE answers for files; anything else is settled by the parent listing.
    final size = await _exclusive(() async {
      await _ensure();
      final (c, t) = await _cmd('SIZE $path');
      return c == 213 ? int.tryParse(t.substring(4).trim()) : null;
    });
    if (size != null) return Entry(path, path.split('/').last, false, size, 0);
    try {
      for (final e in await list(parent(path))) {
        if (e.path == path) return e;
      }
    } on VfsException catch (e) {
      if (!e.permanent) rethrow;
    }
    return null;
  }

  @override
  Stream<List<int>> read(String path, {int start = 0}) =>
      _receive([if (start > 0) 'REST $start'], 'RETR $path');

  /// Set once a server is known not to answer after an encrypted upload.
  bool get _silentAfterTls => _silent.contains(_server);
  set _silentAfterTls(bool _) => _silent.add(_server);

  @override
  Future<void> write(String path, Stream<List<int>> data, {int start = 0, int? length}) => _exclusive(() async {
        await _ensure();
        var d = await _data();
        var clean = false;
        var size = start;
        try {
          if (start > 0) await _ok('REST $start');
          await _ok('STOR $path');
          d = await _tlsData(d);
          if (_protP) d.listen((_) {}, onError: (Object _) {});
          await d.addStream(data.map((c) {
            size += c.length;
            return c;
          }));
          await d.flush();
          await d.close();
          if (_protP) {
            clean = await _confirmTlsUpload(path, size, d);
          } else {
            final (code, text) = await _reply();
            clean = true;
            if (code >= 400) throw VfsException(text);
          }
        } finally {
          d.destroy();
          if (!clean) _drop();
        }
      });

  /// Dart closes TLS sockets without the "close_notify" message. Servers that
  /// insist on it store the whole file but then report an error or stay
  /// silent, so the size they hold decides. Returns whether the control
  /// channel is still usable.
  Future<bool> _confirmTlsUpload(String path, int size, Socket data) async {
    var usable = false;
    try {
      final (code, _) = await _reply().timeout(Duration(milliseconds: _silentAfterTls ? 500 : 5000));
      usable = true;
      if (code < 400) return true;
    } on TimeoutException {
      _silentAfterTls = true;
      data.destroy();
      _drop();
    }
    for (var i = 0; i < 20; i++) {
      await _ensure();
      final (c, t) = await _cmd('SIZE $path');
      if (c == 213 && int.tryParse(t.substring(4).trim()) == size) return true;
      await Future<void>.delayed(const Duration(milliseconds: 250));
    }
    throw VfsException('The server did not confirm the upload${usable ? '' : ' in time'}');
  }

  @override
  Future<void> mkdir(String path) => _exclusive(() async {
        await _ensure();
        final (c, t) = await _cmd('MKD $path');
        if (c >= 400) {
          // Most servers answer 550 for "already there" too.
          final (cd, _) = await _cmd('CWD $path');
          if (cd >= 400) throw VfsException(t, permanent: c >= 500);
        }
      });

  @override
  Future<void> rename(String from, String to) => _exclusive(() async {
        await _ensure();
        await _ok('RNFR $from');
        await _ok('RNTO $to');
      });

  @override
  Future<void> delete(Entry e) async {
    if (!e.isDir) {
      return _exclusive(() async {
        await _ensure();
        await _ok('DELE ${e.path}');
      });
    }
    for (final c in await list(e.path)) {
      await delete(c);
    }
    await _exclusive(() async {
      await _ensure();
      await _cmd('CWD /');
      await _ok('RMD ${e.path}');
    });
  }

  @override
  Future<void> close() async {
    _drop();
    _dialer.close();
  }
}
