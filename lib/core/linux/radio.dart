import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';

import '../radio.dart';
import 'system.dart';

const _bluez = 'org.bluez';
const _serviceId = '6b1f0001-5c1a-4e0f-9d57-1e6a5f0c1d2e';
const _callId = '6b1f0002-5c1a-4e0f-9d57-1e6a5f0c1d2e';
const _answerId = '6b1f0003-5c1a-4e0f-9d57-1e6a5f0c1d2e';

/// The Linux half of radio.dart: Bluetooth through BlueZ and temporary Wi-Fi
/// through NetworkManager, the services behind both on nearly every desktop.
///
/// Messages travel as on the other systems, see Radio.swift: in pieces, each
/// led by a byte telling whether it is the first (1) and the last (2). The
/// answer is then read, and is empty until the other side has one.
class LinuxRadio extends Radio {
  LinuxRadio({DBusClient? bus, this.wifi = true}) : _bus = bus ?? Linux.system;
  final DBusClient _bus;
  final bool wifi;

  DBusObjectPath? _adapter;
  final _subs = <StreamSubscription<Object?>>[];
  final _told = <String, DateTime>{};
  final _exported = <DBusObject>[];
  bool _on = false, _watching = false, _visible = false;

  Future<List<DBusValue>> _ask(DBusObjectPath at, String interface, String method, [List<DBusValue> values = const []]) async =>
      (await _bus.callMethod(destination: _bluez, path: at, interface: interface, name: method, values: values)).returnValues;

  Future<Map<DBusObjectPath, Map<String, Map<String, DBusValue>>>> _objects() async {
    final r = await _ask(DBusObjectPath('/'), 'org.freedesktop.DBus.ObjectManager', 'GetManagedObjects');
    return {
      for (final e in r.first.asDict().entries)
        e.key.asObjectPath(): {for (final i in e.value.asDict().entries) i.key.asString(): i.value.asStringVariantDict()}
    };
  }

  @override
  Future<RadioState> start({required bool visible, required bool ask}) async {
    _visible = visible;
    if (wifi) unawaited(_lookForWifi());
    try {
      // Asking would start the service, which is no use without a radio.
      if (!await _bus.nameHasOwner(_bluez) && !Directory('/sys/class/bluetooth').existsSync()) return RadioState.missing;
      final all = await _objects();
      final a = all.entries.where((e) => e.value.containsKey('$_bluez.Adapter1')).firstOrNull;
      if (a == null) return RadioState.missing;
      _adapter = a.key;
      _watch();
      if (!(a.value['$_bluez.Adapter1']!['Powered']?.asBoolean() ?? false)) return RadioState.off;
      return await _begin();
    } on DBusAccessDeniedException {
      return RadioState.denied;
    } catch (e) {
      debugPrint('bluetooth: $e');
      return RadioState.missing;
    }
  }

  Future<RadioState> _begin() async {
    if (_on) return RadioState.on;
    _on = true;
    try {
      await _ask(_adapter!, '$_bluez.Adapter1', 'SetDiscoveryFilter', [
        DBusDict.stringVariant({'UUIDs': DBusArray.string(const [_serviceId]), 'Transport': const DBusString('le'), 'DuplicateData': const DBusBoolean(true)})
      ]);
      await _ask(_adapter!, '$_bluez.Adapter1', 'StartDiscovery');
    } catch (e) {
      _on = false;
      rethrow;
    }
    // Some radios can only look for others.
    if (_visible) await _show().catchError((Object e) => debugPrint('bluetooth: not visible: $e'));
    return RadioState.on;
  }

  void _watch() {
    if (_watching) return;
    _watching = true;
    _subs.add(DBusSignalStream(_bus, sender: _bluez, interface: 'org.freedesktop.DBus.ObjectManager', name: 'InterfacesAdded').listen((s) {
      final d = s.values[1].asDict()[const DBusString('$_bluez.Device1')]?.asStringVariantDict();
      if (d != null) _seen(s.values[0].asObjectPath(), d);
    }));
    _subs.add(DBusSignalStream(_bus, sender: _bluez, interface: 'org.freedesktop.DBus.Properties', name: 'PropertiesChanged').listen((s) {
      final what = s.values[0].asString(), now = s.values[1].asStringVariantDict();
      if (what == '$_bluez.Adapter1' && s.path == _adapter) {
        final powered = now['Powered']?.asBoolean();
        if (powered == false) {
          _on = false;
          onState?.call(RadioState.off);
        } else if (powered == true) {
          unawaited(_begin().then((x) => onState?.call(x), onError: (Object e) => debugPrint('bluetooth: $e')));
        }
      } else if (what == '$_bluez.Device1' && (now.containsKey('RSSI') || now.containsKey('UUIDs'))) {
        // Being heard again only tells how loud.
        unawaited(_facts(s.path).then((d) => _seen(s.path, d), onError: (Object _) {}));
      }
    }));
  }

  Future<Map<String, DBusValue>> _facts(DBusObjectPath device) async =>
      (await _ask(device, 'org.freedesktop.DBus.Properties', 'GetAll', const [DBusString('$_bluez.Device1')])).first.asStringVariantDict();

  void _seen(DBusObjectPath device, Map<String, DBusValue> d) {
    if (!(d['UUIDs']?.asStringArray().contains(_serviceId) ?? false)) return;
    // Remembered from an earlier day, not heard now.
    if (!d.containsKey('RSSI')) return;
    final now = DateTime.now(), last = _told[device.value];
    if (last != null && now.difference(last).inSeconds < 3) return;
    _told[device.value] = now;
    onSeen?.call(device.value);
  }

  @override
  Future<void> stop() async {
    _hangUp?.cancel();
    await _drop();
    for (final s in _subs) {
      unawaited(s.cancel());
    }
    _subs.clear();
    _watching = false;
    if (_on) {
      await _ask(_adapter!, '$_bluez.Adapter1', 'StopDiscovery').then((_) {}, onError: (Object _) {});
      if (_exported.isNotEmpty) {
        await _ask(_adapter!, '$_bluez.LEAdvertisingManager1', 'UnregisterAdvertisement', [_exported.last.path]).then((_) {}, onError: (Object _) {});
        await _ask(_adapter!, '$_bluez.GattManager1', 'UnregisterApplication', [_exported.first.path]).then((_) {}, onError: (Object _) {});
      }
    }
    for (final o in _exported) {
      await _bus.unregisterObject(o);
    }
    _exported.clear();
    _on = false;
    await leave();
  }

  // ---- being asked

  Future<void> _show() async {
    if (_exported.isEmpty) {
      const at = '/com/ingun/explorer/radio';
      final box = _Mailbox((m) async => await onCall?.call(m) ?? const {});
      _exported.addAll([
        DBusObject(DBusObjectPath(at), isObjectManager: true),
        _Exported('$at/service', '$_bluez.GattService1', {'UUID': const DBusString(_serviceId), 'Primary': const DBusBoolean(true)}),
        _Exported('$at/service/call', '$_bluez.GattCharacteristic1',
            {'UUID': const DBusString(_callId), 'Service': DBusObjectPath('$at/service'), 'Flags': DBusArray.string(const ['write'])}, box.answer),
        _Exported('$at/service/answer', '$_bluez.GattCharacteristic1',
            {'UUID': const DBusString(_answerId), 'Service': DBusObjectPath('$at/service'), 'Flags': DBusArray.string(const ['read'])}, box.answer),
        _Exported('/com/ingun/explorer/advertisement', '$_bluez.LEAdvertisement1',
            {'Type': const DBusString('peripheral'), 'ServiceUUIDs': DBusArray.string(const [_serviceId])}, (_) async => DBusMethodSuccessResponse()),
      ]);
      for (final o in _exported) {
        await _bus.registerObject(o);
      }
    }
    await _ask(_adapter!, '$_bluez.GattManager1', 'RegisterApplication', [_exported.first.path, DBusDict.stringVariant(const {})]);
    await _ask(_adapter!, '$_bluez.LEAdvertisingManager1', 'RegisterAdvertisement', [_exported.last.path, DBusDict.stringVariant(const {})]);
  }

  // ---- asking others

  DBusObjectPath? _linked;
  ({DBusObjectPath call, DBusObjectPath answer, int piece})? _ends;
  Timer? _hangUp;
  Future<void> _last = Future.value();

  /// One conversation at a time; radios do poorly with more.
  @override
  Future<Map<String, dynamic>> call(String radio, Map<String, Object?> message) {
    final f = _last.then((_) => _talk(DBusObjectPath(radio), utf8.encode(jsonEncode(message))).timeout(const Duration(seconds: 25)));
    _last = f.then((_) {}, onError: (Object _) => _drop());
    return f;
  }

  Future<Map<String, dynamic>> _talk(DBusObjectPath device, List<int> data) async {
    _hangUp?.cancel();
    if (_linked != device || !((await _facts(device))['Connected']?.asBoolean() ?? false)) {
      await _drop();
      _linked = device;
      await _ask(device, '$_bluez.Device1', 'Connect');
    }
    final ends = _ends ??= await _find(device);
    for (var at = 0; at < data.length || at == 0; at += ends.piece) {
      final end = min(at + ends.piece, data.length);
      final flags = (at == 0 ? 1 : 0) | (end == data.length ? 2 : 0);
      await _ask(ends.call, '$_bluez.GattCharacteristic1', 'WriteValue', [
        DBusArray.byte([flags, ...data.sublist(at, end)]),
        DBusDict.stringVariant({'type': const DBusString('request')})
      ]);
    }
    for (var i = 0; i < 50; i++) {
      final r = await _ask(ends.answer, '$_bluez.GattCharacteristic1', 'ReadValue', [DBusDict.stringVariant(const {})]);
      final b = r.first.asByteArray().toList();
      if (b.isNotEmpty) {
        // Questions come in rows, so the link stays up for a little while.
        _hangUp = Timer(const Duration(seconds: 6), _drop);
        return jsonDecode(utf8.decode(b)) as Map<String, dynamic>;
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw const SocketException('The device gave no answer');
  }

  Future<({DBusObjectPath call, DBusObjectPath answer, int piece})> _find(DBusObjectPath device) async {
    for (var i = 0; i < 100; i++) {
      if ((await _facts(device))['ServicesResolved']?.asBoolean() ?? false) break;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    DBusObjectPath? call, answer;
    var most = 23;
    for (final e in (await _objects()).entries) {
      final c = e.value['$_bluez.GattCharacteristic1'];
      if (c == null || !e.key.value.startsWith('${device.value}/')) continue;
      if (c['UUID']?.asString() == _answerId) answer = e.key;
      if (c['UUID']?.asString() != _callId) continue;
      call = e.key;
      if (c['MTU'] case final DBusUint16 m) most = m.value;
    }
    if (call == null || answer == null) throw const SocketException('Not a CloudShare device');
    // Three bytes go to Bluetooth itself, and one to our flags.
    return (call: call, answer: answer, piece: min(most - 3, 512) - 1);
  }

  Future<void> _drop() async {
    final d = _linked;
    _linked = _ends = null;
    if (d != null) await _ask(d, '$_bluez.Device1', 'Disconnect').then((_) {}, onError: (Object _) {});
  }

  // ---- temporary Wi-Fi

  String? _net;
  bool _hosts = false;
  @override
  int get hosting => _hosts ? 1 : 0;

  static Future<(bool, String)> _nmcli(List<String> args) async {
    try {
      final r = await Process.run('nmcli', args, environment: {'LC_ALL': 'C'}).timeout(const Duration(seconds: 40));
      return (r.exitCode == 0, '${r.stdout}');
    } on ProcessException {
      return (false, '');
    } on TimeoutException {
      return (false, '');
    }
  }

  Future<void> _lookForWifi() async {
    final (_, all) = await _nmcli(['-t', '-f', 'DEVICE,TYPE,STATE', 'device']);
    for (final l in all.split('\n')) {
      final x = l.split(':');
      if (x.length < 3 || x[1] != 'wifi' || x[2] == 'unavailable') continue;
      final (_, can) = await _nmcli(['-t', '-f', 'WIFI-PROPERTIES.AP', 'device', 'show', x[0]]);
      _hosts = _hosts || can.trim().endsWith(':yes');
    }
  }

  @override
  Future<TempNet?> host() async {
    if (!_hosts) return null;
    final r = Random.secure();
    String some(int n) => List.generate(n, (_) => 'abcdefghjkmnpqrstuvwxyz23456789'[r.nextInt(31)]).join();
    final net = TempNet('DIRECT-IU-IngUn-${some(4)}', some(16));
    await leave();
    _net = net.ssid;
    final (ok, _) = await _nmcli(['--wait', '20', 'device', 'wifi', 'hotspot', 'con-name', net.ssid, 'ssid', net.ssid, 'password', net.password]);
    if (ok) return net;
    await leave();
    return null;
  }

  @override
  Future<bool> join(TempNet net) async {
    await leave();
    _net = net.ssid;
    // The new network takes a few seconds to appear.
    for (var i = 0; i < 5; i++) {
      await _nmcli(['device', 'wifi', 'rescan', 'ssid', net.ssid]);
      final (ok, _) = await _nmcli(['--wait', '20', 'device', 'wifi', 'connect', net.ssid, 'password', net.password, 'name', net.ssid]);
      if (ok) return true;
      await Future<void>.delayed(const Duration(seconds: 2));
    }
    await leave();
    return false;
  }

  /// Without this connection, NetworkManager goes back to the usual one.
  @override
  Future<void> leave() async {
    final n = _net;
    _net = null;
    if (n != null) await _nmcli(['connection', 'delete', 'id', n]);
  }

  // Only Android opens a network with a name that was agreed on, and only two
  // Macs link directly.
  @override
  Future<bool> open(TempNet net) async => false;
  @override
  Future<int?> tunnel(String name) async => null;
  @override
  Future<void> expose(String name, int port) async {}
}

class _Exported extends DBusObject {
  _Exported(String path, this.interface, this.facts, [this.work]) : super(DBusObjectPath(path));
  final String interface;
  final Map<String, DBusValue> facts;
  final Future<DBusMethodResponse> Function(DBusMethodCall)? work;

  @override
  Map<String, Map<String, DBusValue>> get interfacesAndProperties => {interface: facts};
  @override
  Future<DBusMethodResponse> getAllProperties(String interface) async => DBusGetAllPropertiesResponse(interface == this.interface ? facts : const {});
  @override
  Future<DBusMethodResponse> getProperty(String interface, String name) async =>
      facts[name] == null ? DBusMethodErrorResponse.unknownProperty() : DBusGetPropertyResponse(facts[name]!);
  @override
  Future<DBusMethodResponse> handleMethodCall(DBusMethodCall call) async => await work?.call(call) ?? DBusMethodErrorResponse.unknownMethod();
}

/// Puts the pieces of questions together, and holds the answers until they are read.
class _Mailbox {
  _Mailbox(this._handle);
  final Future<Map<String, Object?>> Function(Map<String, dynamic>) _handle;
  final _in = <String, List<int>>{}, _out = <String, List<int>>{};

  Future<DBusMethodResponse> answer(DBusMethodCall call) async {
    final options = call.values.last.asStringVariantDict();
    final who = options['device'] is DBusObjectPath ? options['device']!.asObjectPath().value : '';
    final offset = switch (options['offset']) { final DBusUint16 n => n.value, _ => 0 };
    if (call.name == 'ReadValue') {
      final a = _out[who] ?? const [];
      if (offset > a.length) return DBusMethodErrorResponse('org.bluez.Error.InvalidOffset');
      return DBusMethodSuccessResponse([DBusArray.byte(a.sublist(offset))]);
    }
    if (call.name != 'WriteValue') return DBusMethodErrorResponse.unknownMethod();
    final v = call.values.first.asByteArray().toList();
    if (v.isEmpty) return DBusMethodSuccessResponse();
    if (v.first & 1 != 0) {
      if (_out.length > 50) _out.clear();
      if (_in.length > 50) _in.clear();
      _out.remove(who);
      _in[who] = [];
    }
    final all = _in[who];
    if (all == null) return DBusMethodSuccessResponse();
    all.addAll(v.skip(1));
    if (all.length > 4096) _in.remove(who);
    if (v.first & 2 != 0 && _in.remove(who) != null) unawaited(_think(who, all));
    return DBusMethodSuccessResponse();
  }

  Future<void> _think(String who, List<int> question) async {
    try {
      _out[who] = utf8.encode(jsonEncode(await _handle(jsonDecode(utf8.decode(question)) as Map<String, dynamic>)));
    } catch (_) {
      _out[who] = utf8.encode('{}');
    }
  }
}
