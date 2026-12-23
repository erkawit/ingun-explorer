import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// A temporary Wi-Fi network between two devices.
class TempNet {
  TempNet(this.ssid, this.password);
  final String ssid, password;
  Map<String, Object?> toJson() => {'ssid': ssid, 'pass': password};
  static TempNet? parse(Object? j) =>
      j is Map && j['ssid'] is String && j['pass'] is String ? TempNet(j['ssid'] as String, j['pass'] as String) : null;
}

enum RadioState { off, on, denied, missing }

/// What CloudShare needs from the hardware. Tests use a stand-in.
abstract class Radio {
  /// Devices running CloudShare, as the system names them; repeats while near.
  void Function(String radio)? onSeen;
  void Function(RadioState)? onState;

  /// A nearby device asks something over Bluetooth.
  Future<Map<String, Object?>> Function(Map<String, dynamic>)? onCall;

  /// With [ask] the system may show its permission questions.
  Future<RadioState> start({required bool visible, required bool ask});
  Future<void> stop();

  /// Asks a nearby device something over Bluetooth.
  Future<Map<String, dynamic>> call(String radio, Map<String, Object?> message);

  /// How well this device can open a Wi-Fi network itself; 0 = not at all.
  int get hosting;
  Future<TempNet?> host();
  Future<bool> join(TempNet net);

  /// Opens [net] by exactly that name and password, so that a person can pass
  /// it on. Only Android does this.
  Future<bool> open(TempNet net);

  /// Undoes [host], [open] and [join].
  Future<void> leave();

  /// Between two Apple devices: a direct link without any network. Returns a
  /// local port that leads to the other one.
  Future<int?> tunnel(String name);

  /// Tells the system which local port incoming direct links lead to.
  Future<void> expose(String name, int port);
}

/// The other half is Radio.kt, Radio.swift and radio.cpp.
class NativeRadio extends Radio {
  NativeRadio() {
    _ch.setMethodCallHandler((c) async {
      final a = (c.arguments as Map?) ?? const {};
      switch (c.method) {
        case 'seen':
          onSeen?.call(a['radio'] as String);
        case 'state':
          onState?.call(_state(a['state']));
        case 'call':
          try {
            final j = jsonDecode(utf8.decode(a['data'] as Uint8List)) as Map<String, dynamic>;
            return utf8.encode(jsonEncode(await onCall!(j)));
          } catch (_) {
            return utf8.encode('{}');
          }
      }
      return null;
    });
  }

  static const _ch = MethodChannel('ingun/radio');
  static bool get supported => Platform.isWindows || Platform.isAndroid || _apple;
  static final bool _apple = Platform.isMacOS || Platform.isIOS;

  static RadioState _state(Object? s) => RadioState.values.asNameMap()[s] ?? RadioState.missing;

  Future<T?> _ask<T>(String m, [Map<String, Object?>? a]) async {
    if (!supported) return null;
    try {
      return await _ch.invokeMethod<T>(m, a);
    } on MissingPluginException {
      return null;
    } on PlatformException catch (e) {
      debugPrint('radio $m: ${e.message}');
      return null;
    }
  }

  @override
  Future<RadioState> start({required bool visible, required bool ask}) async => _state(await _ask<String>('start', {'visible': visible, 'ask': ask}));
  @override
  Future<void> stop() => _ask('stop');

  /// One conversation at a time; radios do poorly with more.
  Future<void> _last = Future.value();
  @override
  Future<Map<String, dynamic>> call(String radio, Map<String, Object?> message) {
    final f = _last.then((_) async {
      final r = await _ch
          .invokeMethod<Uint8List>('call', {'radio': radio, 'data': utf8.encode(jsonEncode(message))}).timeout(const Duration(seconds: 25));
      return jsonDecode(utf8.decode(r!)) as Map<String, dynamic>;
    });
    _last = f.then((_) {}, onError: (_) {});
    return f;
  }

  @override
  int get hosting => Platform.isAndroid ? 2 : Platform.isWindows ? 1 : 0;
  @override
  Future<TempNet?> host() async => TempNet.parse(await _ask<Map<Object?, Object?>>('host'));
  @override
  Future<bool> join(TempNet net) async => await _ask<bool>('join', net.toJson()) ?? false;
  @override
  Future<bool> open(TempNet net) async => Platform.isAndroid && (await _ask<bool>('open', net.toJson()) ?? false);
  @override
  Future<void> leave() => _ask('leave');
  @override
  Future<int?> tunnel(String name) async => _apple ? await _ask<int>('tunnel', {'name': name}) : null;
  @override
  Future<void> expose(String name, int port) async {
    if (_apple) await _ask<void>('expose', {'name': name, 'port': port});
  }
}
