import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'device_id.dart';
import 'peer.dart';

/// Answers one CloudShare message.
typedef Answer = Future<Map<String, Object?>> Function(Map<String, dynamic>);

/// CloudShare's encrypted server, on an isolate of its own. Encrypted data
/// comes in thousands of small pieces, and on the main isolate each would wait
/// for the window to finish drawing.
///
/// Messages go on to the main isolate, which decides. File traffic stays here
/// and works only for the sessions that were opened.
class Door {
  Door._(this.port, this._out, this._isolate, this._in);
  final int port;
  final SendPort _out;
  final Isolate _isolate;
  final ReceivePort _in;

  /// How much arrived for a session so far; also a sign of life.
  void Function(String session, int bytes)? onBytes;

  static Future<Door> open(DeviceId id, Answer answer) async {
    final inbox = ReceivePort();
    final isolate = await Isolate.spawn(_run, (inbox.sendPort, id), errorsAreFatal: false);
    final ready = Completer<Door>();
    late Door door;
    inbox.listen((m) async {
      switch (m) {
        case (final int port, final SendPort out):
          ready.complete(door = Door._(port, out, isolate, inbox));
        case (final int n, final Map<String, dynamic> message):
          Map<String, Object?>? r;
          try {
            r = await answer(message);
          } catch (_) {
            // Malformed; the asker gets an error.
          }
          door._out.send((n, r));
        case (final String session, final int bytes):
          door.onBytes?.call(session, bytes);
        case final String error:
          inbox.close();
          ready.completeError(SocketException(error));
      }
    });
    return ready.future;
  }

  void allow(String session, {required String folder, required String key, required String name, required int limit, bool mark = true}) => _out.send((session, folder, key, name, limit, mark));
  void end(String session) => _out.send(session);

  void close() {
    _isolate.kill(priority: Isolate.immediate);
    _in.close();
  }

  static Future<void> _run((SendPort, DeviceId) a) async {
    final (out, id) = a;
    final HttpServer h;
    try {
      h = await HttpServer.bindSecure(InternetAddress.anyIPv4, 0, id.context);
    } catch (e) {
      out.send('$e');
      return;
    }
    h.autoCompress = false;
    final sessions = <String, PeerServer>{}, bytes = <String, int>{}, told = <String, int>{};
    final asked = <int, Completer<Map<String, Object?>?>>{};
    var next = 0;
    final clock = Stopwatch()..start();
    void report(String s) {
      final now = clock.elapsedMilliseconds;
      if (now - (told[s] ?? -1000) < 200) return;
      told[s] = now;
      out.send((s, bytes[s] ?? 0));
    }

    final inbox = ReceivePort();
    inbox.listen((m) {
      switch (m) {
        case (final int n, final Map<String, Object?>? r):
          asked.remove(n)?.complete(r);
        case (final String s, final String folder, final String key, final String name, final int limit, final bool mark):
          bytes[s] = 0;
          sessions[s] = PeerServer(
              root: folder,
              code: key,
              deviceName: name,
              limit: limit,
              mark: mark,
              onBytes: (n) {
                bytes[s] = (bytes[s] ?? 0) + n;
                report(s);
              });
        case final String s:
          sessions.remove(s);
          bytes.remove(s);
          told.remove(s);
      }
    });
    out.send((h.port, inbox.sendPort));

    Future<void> handle(HttpRequest r) async {
      final session = r.headers.value(sessionHeader), s = sessions[session];
      if (s != null) {
        report(session!);
        return s.handle(r);
      }
      final res = r.response;
      try {
        if (r.method != 'POST' || r.uri.path != '/nearby') {
          res.statusCode = 404;
        } else {
          final raw = BytesBuilder();
          await for (final d in r) {
            raw.add(d);
            if (raw.length > 8192) throw const FormatException();
          }
          final n = next++, c = asked[n] = Completer();
          out.send((n, jsonDecode(utf8.decode(raw.takeBytes())) as Map<String, dynamic>));
          final answer = await c.future;
          answer == null ? res.statusCode = 400 : res.write(jsonEncode(answer));
        }
      } catch (_) {
        try {
          res.statusCode = 400;
        } catch (_) {}
      } finally {
        try {
          await res.close();
        } catch (_) {}
      }
    }

    h.listen((r) => unawaited(handle(r)), onError: (Object _) {});
  }
}
