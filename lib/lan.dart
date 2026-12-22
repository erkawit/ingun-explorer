import 'dart:async';

import 'package:flutter/services.dart';

import 'core/lan_scan.dart';
import 'core/nearby.dart';
import 'state.dart';

/// The scan and its results, kept while the app runs.
final lan = LanScan(loadMakers: () async => (await rootBundle.load('assets/makers.gz')).buffer.asUint8List());

/// Keeps track of which scanned devices can take files through CloudShare now.
/// Hearing from one is not enough: its firewall may still refuse the files, so
/// each has to open its door once before it counts.
class Receivers {
  Receivers(this._changed) {
    _tick = Timer.periodic(const Duration(seconds: 3), (_) => _look());
    lan.addListener(_scanned);
    app.share.addListener(_look);
    _look();
  }
  final void Function() _changed;
  late final Timer _tick;
  final _open = <String, NearbyDevice>{};
  final _trying = <String>{}, _asked = <String>{};
  bool _closed = false;

  /// The CloudShare device at [ip], if it would get the files.
  NearbyDevice? at(String ip) => _open[ip];

  void close() {
    _closed = true;
    _tick.cancel();
    lan.removeListener(_scanned);
    app.share.removeListener(_look);
  }

  /// New ones are asked at once instead of at the next tick.
  void _scanned() {
    final s = app.share.service;
    if (s == null) return;
    for (final d in lan.devices) {
      if (!d.self && _asked.add(d.ip)) s.ask(d.ip);
    }
  }

  void _look() {
    final s = app.share.service;
    if (s == null) {
      _asked.clear();
      if (_open.isNotEmpty) {
        _open.clear();
        _changed();
      }
      return;
    }
    final here = {
      for (final d in app.share.devices)
        for (final a in d.addresses) a: d
    };
    final before = _open.length;
    _open.removeWhere((ip, d) => here[ip]?.fingerprint != d.fingerprint);
    if (_open.length != before) _changed();
    here.forEach((ip, d) {
      lan.heard(ip, d.name, d.system);
      if (_open.containsKey(ip)) {
        _open[ip] = d;
      } else if (_trying.add(ip)) {
        unawaited(_try(ip, d));
      }
    });
    for (final d in lan.devices) {
      if (!d.self) s.ask(d.ip);
    }
  }

  Future<void> _try(String ip, NearbyDevice d) async {
    final only = NearbyDevice(fingerprint: d.fingerprint, name: d.name, system: d.system, port: d.port, addresses: [ip]);
    final ok = await NearbyService.reach(only) != null;
    _trying.remove(ip);
    if (!ok || _closed || app.share.service == null) return;
    _open[ip] = d;
    _changed();
  }
}
