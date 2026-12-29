import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'vfs.dart';

const _timeout = Duration(seconds: 15);

/// The address to bind to so traffic leaves through the chosen adapter.
/// A missing adapter is an error: falling back silently could send files
/// outside a VPN the person picked on purpose.
Future<InternetAddress?> sourceAddress(ConnSpec s) async {
  if (s.interfaceName.isEmpty) return null;
  for (final i in await NetworkInterface.list(includeLoopback: true, type: InternetAddressType.IPv4)) {
    if (i.name == s.interfaceName && i.addresses.isNotEmpty) return i.addresses.first;
  }
  throw VfsException('Network adapter "${s.interfaceName}" is not connected', permanent: true);
}

/// An HTTP client that goes the way that [spec] asks for.
HttpClient dialedClient(ConnSpec spec, Dialer dialer) => HttpClient()
  ..connectionTimeout = const Duration(seconds: 15)
  ..autoUncompress = false
  // The dialer decides on proxies; environment variables must not.
  ..findProxy = ((_) => 'DIRECT')
  ..connectionFactory = (uri, _, _) async {
    Future<Socket> open() async {
      final s = await dialer.connect(uri.host, uri.port);
      if (uri.scheme != 'https') return s;
      try {
        return await SecureSocket.secure(s, host: uri.host, onBadCertificate: (_) => spec.allowBadCert).timeout(_timeout);
      } catch (_) {
        s.destroy();
        rethrow;
      }
    }

    final f = open();
    return ConnectionTask.fromSocket(f, () => f.then((s) => s.destroy(), onError: (_) {}));
  };

/// Opens sockets for one connection, honouring its adapter and proxy.
///
/// With a proxy, traffic runs through a relay on the loopback interface, so
/// FTP, SMB and HTTP code all keep working with ordinary sockets.
class Dialer {
  Dialer(this.spec);
  final ConnSpec spec;
  final _relays = <String, ServerSocket>{};
  final _open = <Socket>{};

  Future<(String, int)> endpoint(String host, int port) async {
    if (spec.proxy == ProxyKind.none) return (host, port);
    final key = '$host:$port';
    var relay = _relays[key];
    if (relay == null) {
      relay = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      _relays[key] = relay;
      relay.listen((c) => unawaited(_relay(c, host, port)));
    }
    return ('127.0.0.1', relay.port);
  }

  Future<Socket> connect(String host, int port) async {
    if (spec.proxy != ProxyKind.none) {
      // Fail with the proxy's own answer rather than a dropped relay.
      final (s, sub) = await _throughProxy(host, port);
      final server = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final local = Socket.connect(InternetAddress.loopbackIPv4, server.port);
      final peer = await server.first;
      _pump(peer, s, sub);
      return await local;
    }
    return Socket.connect(host, port, sourceAddress: await sourceAddress(spec), timeout: _timeout);
  }

  Future<void> _relay(Socket client, String host, int port) async {
    try {
      final (s, sub) = await _throughProxy(host, port);
      _pump(client, s, sub);
    } catch (_) {
      client.destroy();
    }
  }

  void _pump(Socket client, Socket remote, StreamSubscription<Uint8List> remoteSub) {
    _open.addAll([client, remote]);
    void end() {
      client.destroy();
      remote.destroy();
      _open.removeAll([client, remote]);
    }

    // Each direction waits for the other side to drain, so memory stays flat.
    final fromRemote = StreamController<List<int>>(
        onPause: remoteSub.pause, onResume: remoteSub.resume, onCancel: remoteSub.cancel);
    remoteSub
      ..onData(fromRemote.add)
      ..onDone(fromRemote.close)
      ..onError((Object _) => end());
    if (remoteSub.isPaused) remoteSub.resume();
    unawaited(() async {
      try {
        await client.addStream(fromRemote.stream);
        await client.flush();
        await client.close();
      } catch (_) {
        end();
      }
    }());
    unawaited(() async {
      try {
        await remote.addStream(client);
        await remote.flush();
        await remote.close();
      } catch (_) {
        end();
      }
    }());
  }

  Future<(Socket, StreamSubscription<Uint8List>)> _throughProxy(String host, int port) async {
    final s = await Socket.connect(spec.proxyHost, spec.proxyPort,
        sourceAddress: await sourceAddress(spec), timeout: _timeout);
    final buf = BytesBuilder();
    Completer<void>? more;
    var closed = false;
    final sub = s.listen((d) {
      buf.add(d);
      more?.complete();
      more = null;
    }, onDone: () {
      closed = true;
      more?.complete();
      more = null;
    }, onError: (Object _) {
      closed = true;
      more?.complete();
      more = null;
    });
    Future<void> wait() async {
      if (closed) throw VfsException('Proxy closed the connection');
      await (more ??= Completer<void>()).future.timeout(_timeout);
    }

    Future<Uint8List> take(int n) async {
      while (buf.length < n) {
        await wait();
      }
      final all = buf.takeBytes();
      buf.add(Uint8List.sublistView(all, n));
      return Uint8List.sublistView(all, 0, n);
    }

    try {
      if (spec.proxy == ProxyKind.socks5) {
        final auth = spec.proxyUser.isNotEmpty;
        s.add(auth ? [5, 2, 0, 2] : [5, 1, 0]);
        final m = await take(2);
        if (m[1] == 2) {
          final u = utf8.encode(spec.proxyUser), p = utf8.encode(spec.proxyPassword);
          s.add([1, u.length, ...u, p.length, ...p]);
          if ((await take(2))[1] != 0) throw VfsException('Proxy rejected the user name or password', permanent: true);
        } else if (m[1] != 0) {
          throw VfsException('Proxy needs a user name and password', permanent: true);
        }
        final h = utf8.encode(host);
        s.add([5, 1, 0, 3, h.length, ...h, port >> 8, port & 255]);
        final r = await take(4);
        if (r[1] != 0) throw VfsException('Proxy could not reach $host:$port (code ${r[1]})');
        final len = switch (r[3]) { 1 => 4, 4 => 16, _ => (await take(1))[0] };
        await take(len + 2);
      } else {
        final cred = spec.proxyUser.isEmpty
            ? ''
            : 'Proxy-Authorization: Basic ${base64.encode(utf8.encode('${spec.proxyUser}:${spec.proxyPassword}'))}\r\n';
        s.add(utf8.encode('CONNECT $host:$port HTTP/1.1\r\nHost: $host:$port\r\n$cred\r\n'));
        final head = StringBuffer();
        while (!head.toString().endsWith('\r\n\r\n')) {
          head.writeCharCode((await take(1))[0]);
          if (head.length > 16384) throw VfsException('Proxy sent an invalid answer');
        }
        final code = RegExp(r'^HTTP/\S+ (\d+)').firstMatch(head.toString())?.group(1);
        if (code != '200') throw VfsException('Proxy refused the connection (HTTP $code)', permanent: code == '407');
      }
      s.setOption(SocketOption.tcpNoDelay, true);
      // Paused until the relay is in place, or bytes arriving meanwhile get lost.
      sub.pause();
      if (buf.isEmpty) return (s, sub);
      // The server spoke first: replay what the handshake read ahead.
      final early = buf.takeBytes();
      final c = StreamController<Uint8List>(onPause: sub.pause, onResume: sub.resume, onCancel: sub.cancel);
      sub
        ..onData(c.add)
        ..onDone(c.close)
        ..onError(c.addError);
      c.add(early);
      sub.resume();
      return (s, c.stream.listen(null)..pause());
    } catch (_) {
      s.destroy();
      rethrow;
    }
  }

  void close() {
    for (final r in _relays.values) {
      unawaited(r.close());
    }
    _relays.clear();
    for (final s in _open.toList()) {
      s.destroy();
    }
    _open.clear();
  }
}
