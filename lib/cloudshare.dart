import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'core/device_id.dart';
import 'core/native.dart';
import 'core/nearby.dart';
import 'core/radio.dart';
import 'core/vfs.dart';
import 'i18n.dart';
import 'state.dart';

/// Files on their way to a nearby device, before the transfer itself starts.
class Sending {
  Sending(this.device, this.count);
  final NearbyDevice device;
  final int count;
  String code = '';
  SendStep step = SendStep.asking;
  final _cancel = Completer<void>();
  void cancel() => _cancel.isCompleted ? null : _cancel.complete();
}

/// The app's side of CloudShare: when it runs, and what the windows show.
class CloudShare extends ChangeNotifier {
  /// Kept in the settings; the first use turns it on.
  bool on = false;
  NearbyService? service;
  Offer? offer;
  Sending? sending;
  Incoming? incoming;
  bool _starting = false;
  ServerSocket? _first;

  List<NearbyDevice> get devices => (service?.devices.values.toList() ?? [])..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  Future<void> start({bool ask = false}) async {
    if (_starting) return;
    if (service != null) {
      if (ask) await service!.retryRadio();
      return;
    }
    _starting = true;
    try {
      if (app.deviceName.isEmpty) app.deviceName = await Native.deviceName();
      // With several windows open, only one is found by others.
      try {
        _first = await ServerSocket.bind(InternetAddress.loopbackIPv4, NearbyService.beaconPort + 1);
      } on SocketException {
        _first = null;
      }
      final dir = app.places['downloads'] ?? app.places['home'] ?? app.dataDir;
      final s = NearbyService(
          id: await DeviceId.load(File(p.join(app.dataDir, 'device.json'))),
          name: app.deviceName,
          mark: () => app.markForeign,
          system: Platform.operatingSystem,
          around: Platform.isIOS ? NearbyService.wifiAddresses : null,
          folder: () => dir,
          radio: NativeRadio.supported ? NativeRadio() : null);
      s
        ..onChange = notifyListeners
        ..onOffer = _asked
        ..onIncoming = _arriving;
      service = s;
      await s.start(visible: _first != null, ask: ask);
    } catch (e) {
      app.say(describeError(e));
      await _stop();
    } finally {
      _starting = false;
    }
    notifyListeners();
  }

  Future<void> set(bool v) async {
    app.change(() => on = v);
    if (v) {
      await start(ask: true);
    } else {
      await _stop();
      notifyListeners();
    }
  }

  /// iOS closes an app's connections while it is suspended.
  Future<void> wake() async {
    final s = service;
    if (s == null || _starting || sending != null || incoming != null || offer != null || await answers(s.port)) return;
    if (!identical(s, service)) return;
    await _stop();
    await start();
  }

  /// Whether something still listens on [port] here.
  static Future<bool> answers(int port) async {
    try {
      (await Socket.connect(InternetAddress.loopbackIPv4, port, timeout: const Duration(seconds: 2))).destroy();
      return true;
    } on SocketException {
      return false;
    }
  }

  Future<void> _stop() async {
    sending?.cancel();
    final s = service;
    service = null;
    await s?.stop();
    await _first?.close();
    _first = null;
  }

  // ---- receiving

  void _asked(Offer o) {
    offer = o;
    notifyListeners();
    unawaited(o.gone.then((_) {
      if (identical(offer, o)) offer = null;
      notifyListeners();
    }));
  }

  int _told = 0;
  void _arriving(Incoming i) {
    if (!i.done) {
      incoming = i;
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _told < 200) return;
      _told = now;
    } else {
      if (identical(incoming, i)) incoming = null;
      for (final s in i.saved) {
        app.search.added(s, FileSystemEntity.isDirectorySync(s));
      }
      app.refreshWhere(null, {i.dir.parent.path});
      app.say(i.failed ? tr('csFailed', [i.offer.from]) : tr('csReceived', ['${i.offer.count}', i.offer.from, p.basename(i.dir.parent.path)]));
    }
    app.notice();
    notifyListeners();
  }

  // ---- sending

  Future<void> send(NearbyDevice d, List<Entry> files, ConnSpec? from) async {
    final s = service;
    if (s == null || sending != null || files.isEmpty) return;
    final me = sending = Sending(d, files.length);
    notifyListeners();
    ConnSpec? to;
    try {
      final bytes = await _measure(files, from);
      to = await s.offer(d, count: files.length, first: files.first.name, bytes: bytes, cancelled: me._cancel.future, onCode: (c) {
        me.code = c;
        notifyListeners();
      }, onStep: (x) {
        me.step = x;
        notifyListeners();
      });
    } on Declined {
      if (!me._cancel.isCompleted) app.say(tr('csDeclined', [d.name]));
    } on Unreachable {
      app.say(tr('csUnreachable', [d.name]));
    } catch (e) {
      app.say(e is VfsException ? describeError(e) : tr('csUnreachable', [d.name]));
    }
    sending = null;
    notifyListeners();
    if (to == null) return;
    var ok = false;
    try {
      final r = await app.transfer(files, from, to, '/', move: false, record: false);
      ok = r.errors.isEmpty && !r.cancelled;
    } finally {
      await s.finish(to, complete: ok);
      app.forget(to);
    }
  }

  /// The receiver learns the size before it says yes.
  static Future<int> _measure(List<Entry> files, ConnSpec? from) async {
    if (from == null) {
      final paths = [for (final e in files) e.path];
      return compute(_localSize, paths);
    }
    final v = app.vfs(from);
    var n = 0;
    final left = [...files];
    while (left.isNotEmpty) {
      final e = left.removeLast();
      if (e.isDir) {
        left.addAll(await v.list(e.path));
      } else {
        n += e.size;
      }
    }
    return n;
  }
}

int _localSize(List<String> paths) {
  var n = 0;
  for (final path in paths) {
    if (!FileSystemEntity.isDirectorySync(path)) {
      n += File(path).statSync().size;
      continue;
    }
    final left = [Directory(path)];
    while (left.isNotEmpty) {
      try {
        for (final e in left.removeLast().listSync(followLinks: false)) {
          if (e is Directory) {
            left.add(e);
          } else if (e is File) {
            n += e.statSync().size;
          }
        }
      } on FileSystemException {
        // The transfer itself will name what cannot be read.
      }
    }
  }
  return n;
}
