import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dbus/dbus.dart';
import 'package:flutter/foundation.dart';
import 'package:pointycastle/export.dart';

import 'system.dart';

/// Keeps passwords with a random key that lies in the person's keyring: GNOME
/// Keyring, KWallet, KeePassXC or another one that speaks the Secret Service.
class LinuxSecrets {
  LinuxSecrets([DBusClient? bus]) : _bus = bus ?? Linux.session;
  final DBusClient _bus;
  static const _name = 'org.freedesktop.secrets', _service = 'org.freedesktop.Secret.Service';
  static final _root = DBusObjectPath('/org/freedesktop/secrets');
  static final _attributes = DBusDict(DBusSignature('s'), DBusSignature('s'),
      {const DBusString('application'): const DBusString(Linux.id), const DBusString('use'): const DBusString('connections')});

  Future<Uint8List>? _key;

  /// Null when there is no keyring, or the person did not unlock it.
  Future<Uint8List?> seal(Uint8List data) => _with((key) {
        final r = Random.secure(), iv = Uint8List.fromList(List.generate(12, (_) => r.nextInt(256)));
        return Uint8List.fromList([...iv, ..._gcm(true, key, iv, data)]);
      });
  Future<Uint8List?> open(Uint8List data) => _with((key) => _gcm(false, key, Uint8List.sublistView(data, 0, 12), Uint8List.sublistView(data, 12)));

  static Uint8List _gcm(bool seal, Uint8List key, Uint8List iv, Uint8List data) =>
      (GCMBlockCipher(AESEngine())..init(seal, AEADParameters(KeyParameter(key), 128, iv, Uint8List(0)))).process(data);

  Future<Uint8List?> _with(Uint8List Function(Uint8List key) work) async {
    try {
      return work(await (_key ??= _find()));
    } catch (e) {
      _key = null;
      debugPrint('keyring: $e');
      return null;
    }
  }

  Future<List<DBusValue>> _ask(DBusObjectPath at, String interface, String method, List<DBusValue> values) async =>
      (await _bus.callMethod(destination: _name, path: at, interface: interface, name: method, values: values)).returnValues;

  /// Some answers come only after the person has typed a password.
  Future<DBusValue?> _prompt(DBusObjectPath prompt) async {
    if (prompt.value == '/') return null;
    final done = DBusSignalStream(_bus, sender: _name, path: prompt, interface: 'org.freedesktop.Secret.Prompt', name: 'Completed').first;
    await _ask(prompt, 'org.freedesktop.Secret.Prompt', 'Prompt', const [DBusString('')]);
    final s = await done.timeout(const Duration(minutes: 5));
    if (s.values[0].asBoolean()) throw StateError('not unlocked');
    return s.values[1].asVariant();
  }

  Future<void> _unlock(DBusObjectPath what) async {
    final r = await _ask(_root, _service, 'Unlock', [DBusArray.objectPath([what])]);
    await _prompt(r[1].asObjectPath());
  }

  Future<Uint8List> _find() async {
    final session = (await _ask(_root, _service, 'OpenSession', const [DBusString('plain'), DBusVariant(DBusString(''))]))[1].asObjectPath();
    final found = await _ask(_root, _service, 'SearchItems', [_attributes]);
    final open = found[0].asObjectPathArray(), locked = found[1].asObjectPathArray();
    final item = open.followedBy(locked).firstOrNull;
    if (item != null) {
      if (open.isEmpty) await _unlock(item);
      final secret = (await _ask(item, 'org.freedesktop.Secret.Item', 'GetSecret', [session])).first.asStruct();
      return base64.decode(utf8.decode(secret[2].asByteArray().toList()));
    }
    var at = (await _ask(_root, _service, 'ReadAlias', const [DBusString('default')])).first.asObjectPath();
    if (at.value == '/') {
      final r = await _ask(_root, _service, 'CreateCollection', [
        DBusDict.stringVariant({'org.freedesktop.Secret.Collection.Label': const DBusString('Login')}),
        const DBusString('default'),
      ]);
      at = r[0].asObjectPath();
      if (at.value == '/') at = (await _prompt(r[1].asObjectPath()))!.asObjectPath();
    } else {
      await _unlock(at);
    }
    final r = Random.secure(), key = Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)));
    final made = await _ask(at, 'org.freedesktop.Secret.Collection', 'CreateItem', [
      DBusDict.stringVariant({
        'org.freedesktop.Secret.Item.Label': const DBusString('IngUn Explorer'),
        'org.freedesktop.Secret.Item.Attributes': _attributes,
      }),
      DBusStruct([session, DBusArray.byte(const []), DBusArray.byte(utf8.encode(base64.encode(key))), const DBusString('text/plain')]),
      const DBusBoolean(false),
    ]);
    await _prompt(made[1].asObjectPath());
    return key;
  }
}
