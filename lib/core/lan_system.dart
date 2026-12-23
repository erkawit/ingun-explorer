import 'dart:async';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:ffi/ffi.dart';

import 'lan_scan.dart';
import 'native.dart';

/// The questions about the network that only the operating system can answer.
class LanSystem {
  const LanSystem();

  /// Android 10 and newer, and iOS, keep hardware addresses from apps.
  static bool get hidesMac => Platform.isAndroid || Platform.isIOS;

  /// Milliseconds until [ip] answers a ping, or null.
  Future<double?> ping(String ip) async {
    if (Platform.isWindows) return _winPing(ip);
    if (Platform.isIOS) return Native.ping(ip);
    try {
      final r = await Process.run(
        Platform.isMacOS ? '/sbin/ping' : (Platform.isAndroid ? '/system/bin/ping' : 'ping'),
        // A Mac counts -W in milliseconds, the others in seconds.
        ['-n', '-c', '1', '-W', ...(Platform.isMacOS ? ['900', '-t', '1'] : ['1']), ip],
        environment: {'LC_ALL': 'C'},
      );
      if (r.exitCode != 0) return null;
      final m = RegExp(r'time[=<]([\d.]+)').firstMatch('${r.stdout}');
      return m == null ? null : double.tryParse(m[1]!);
    } catch (_) {
      return null;
    }
  }

  /// Hardware addresses the system learned lately, by IP.
  Future<Map<String, String>> neighbours() async {
    try {
      if (Platform.isWindows) return _winNeighbours();
      if (Platform.isMacOS) return parseArp('${(await Process.run('/usr/sbin/arp', ['-an'])).stdout}');
      return parseProcArp(await File('/proc/net/arp').readAsString());
    } catch (_) {
      return {};
    }
  }

  /// Leaves out the ones that have gone since. Only Windows can ask again.
  Future<List<String>> confirm(List<String> ips) async {
    if (!Platform.isWindows || ips.isEmpty) return ips;
    final n = (ips.length / 4).ceil();
    final parts = await Future.wait([
      for (var i = 0; i < ips.length; i += n) _confirmPart(ips.sublist(i, i + n > ips.length ? ips.length : i + n)),
    ]);
    return [for (final p in parts) ...p];
  }

  static Future<List<String>> _confirmPart(List<String> ips) => Isolate.run(() => [for (final ip in ips) if (_winArp(ip) != null) ip]);

  Future<String?> ownMac(String ip) async {
    try {
      if (Platform.isWindows) return await Isolate.run(() => _winArp(ip));
      for (final i in await NetworkInterface.list(type: InternetAddressType.IPv4)) {
        if (!i.addresses.any((a) => a.address == ip)) continue;
        if (Platform.isMacOS) {
          final m = RegExp(r'ether ([0-9a-f:]{17})').firstMatch('${(await Process.run('/sbin/ifconfig', [i.name])).stdout}');
          return m?[1]!.toUpperCase();
        }
        final m = (await File('/sys/class/net/${i.name}/address').readAsString()).trim().toUpperCase();
        return m.startsWith('00:00:00:00') ? null : m;
      }
    } catch (_) {}
    return null;
  }
}

/// `? (192.168.1.1) at a4:2b:b0:1:2:3 on en0 ifscope [ethernet]`
Map<String, String> parseArp(String text) => {
      for (final m in RegExp(r'\(([\d.]+)\) at ([0-9a-fA-F]{1,2}(?::[0-9a-fA-F]{1,2}){5})\b').allMatches(text))
        if (_real(m[2]!)) m[1]!: m[2]!.split(':').map((x) => x.padLeft(2, '0')).join(':').toUpperCase()
    };

Map<String, String> parseProcArp(String text) {
  final out = <String, String>{};
  for (final l in text.split('\n').skip(1)) {
    final c = l.trim().split(RegExp(r'\s+'));
    // The third column is 0x0 while nobody has answered.
    if (c.length >= 4 && c[2] != '0x0' && _real(c[3])) out[c[0]] = c[3].toUpperCase();
  }
  return out;
}

/// Neither empty nor a group address.
bool _real(String mac) {
  final p = [for (final x in mac.split(':')) int.tryParse(x, radix: 16) ?? 0];
  return p.length == 6 && p.any((x) => x != 0) && p[0] & 1 == 0;
}

// ---- Windows

final _ip = DynamicLibrary.open('iphlpapi.dll');
final _k32 = DynamicLibrary.open('kernel32.dll');

/// The address the way Windows keeps it: first number in the lowest byte.
int _winAddress(String ip) {
  final p = ip.split('.').map(int.parse).toList();
  return p[0] | p[1] << 8 | p[2] << 16 | p[3] << 24;
}

String _fromWin(int n) => '${n & 255}.${n >> 8 & 255}.${n >> 16 & 255}.${n >> 24 & 255}';

final _icmpOpen = _ip.lookupFunction<IntPtr Function(), int Function()>('IcmpCreateFile');
final _icmpClose = _ip.lookupFunction<Int32 Function(IntPtr), int Function(int)>('IcmpCloseHandle');
final _icmpSend = _ip.lookupFunction<
    Uint32 Function(IntPtr, IntPtr, Pointer<Void>, Pointer<Void>, Uint32, Pointer<Void>, Uint16, Pointer<Void>, Pointer<Void>, Uint32, Uint32),
    int Function(int, int, Pointer<Void>, Pointer<Void>, int, Pointer<Void>, int, Pointer<Void>, Pointer<Void>, int, int)>('IcmpSendEcho2');
final _icmpParse = _ip.lookupFunction<Uint32 Function(Pointer<Void>, Uint32), int Function(Pointer<Void>, int)>('IcmpParseReplies');
final _newEvent = _k32.lookupFunction<IntPtr Function(Pointer<Void>, Int32, Int32, Pointer<Void>), int Function(Pointer<Void>, int, int, Pointer<Void>)>('CreateEventW');
final _waitFor = _k32.lookupFunction<Uint32 Function(IntPtr, Uint32), int Function(int, int)>('WaitForSingleObject');
final _closeHandle = _k32.lookupFunction<Int32 Function(IntPtr), int Function(int)>('CloseHandle');

/// Sends a ping and looks now and then whether the answer is in, which needs
/// neither a thread nor a program for each address.
Future<double?> _winPing(String ip) async {
  const wait = 900, size = 256;
  final h = _icmpOpen();
  if (h == -1 || h == 0) return null;
  final event = _newEvent(nullptr, 1, 0, nullptr);
  final mem = calloc<Uint8>(32 + size);
  final reply = (mem + 32).cast<Void>();
  _icmpSend(h, event, nullptr, nullptr, _winAddress(ip), mem.cast(), 32, nullptr, reply, size, wait);
  final t = Stopwatch()..start();
  var ended = false;
  while (!ended && t.elapsedMilliseconds < wait + 1500) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
    ended = _waitFor(event, 0) == 0;
  }
  double? ms;
  if (ended && _icmpParse(reply, size) > 0) {
    // ICMP_ECHO_REPLY: address, status, round trip time. A router that says
    // "no such device" answers too, with a status.
    final r = reply.cast<Uint32>();
    if (r[0] == _winAddress(ip) && r[1] == 0) ms = r[2].toDouble();
  }
  _icmpClose(h);
  _closeHandle(event);
  // Without an end, Windows may still write there; better lose a few bytes.
  if (ended) calloc.free(mem);
  return ms;
}

/// Asks the network who has [ip]. Blocks for up to three seconds.
String? _winArp(String ip) {
  final send = DynamicLibrary.open('iphlpapi.dll').lookupFunction<Uint32 Function(Uint32, Uint32, Pointer<Uint8>, Pointer<Uint32>), int Function(int, int, Pointer<Uint8>, Pointer<Uint32>)>('SendARP');
  final mac = calloc<Uint8>(8), len = calloc<Uint32>()..value = 6;
  try {
    if (send(_winAddress(ip), 0, mac, len) != 0 || len.value != 6) return null;
    final t = macText(mac.asTypedList(6));
    return _real(t) ? t : null;
  } finally {
    calloc.free(mac);
    calloc.free(len);
  }
}

Map<String, String> _winNeighbours() {
  final get = _ip.lookupFunction<Uint32 Function(Pointer<Uint8>, Pointer<Uint32>, Int32), int Function(Pointer<Uint8>, Pointer<Uint32>, int)>('GetIpNetTable');
  final size = calloc<Uint32>();
  try {
    get(nullptr, size, 0);
    // Room for devices that turn up between the two calls.
    size.value += 24 * 64;
    final b = calloc<Uint8>(size.value);
    try {
      if (get(b, size, 0) != 0) return {};
      final out = <String, String>{};
      final n = b.cast<Uint32>().value;
      for (var i = 0; i < n; i++) {
        // MIB_IPNETROW: adapter, address length, 8 address bytes, IP, type.
        final row = b + 4 + i * 24;
        final w = row.cast<Uint32>();
        if (w[1] != 6 || w[5] == 2) continue;
        final mac = macText((row + 8).asTypedList(6));
        if (_real(mac)) out[_fromWin(w[4])] = mac;
      }
      return out;
    } finally {
      calloc.free(b);
    }
  } finally {
    calloc.free(size);
  }
}
