import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:pointycastle/export.dart';

/// This device's CloudShare identity: a key and a self-signed certificate made
/// on first use. Others recognize the device by the certificate's hash.
class DeviceId {
  DeviceId._(this._cert, this._key) : fingerprint = sha256.convert(_unpem(_cert)).toString();
  final String _cert, _key;
  final String fingerprint;

  SecurityContext get context => SecurityContext()
    ..useCertificateChainBytes(utf8.encode(_cert))
    ..usePrivateKeyBytes(utf8.encode(_key));

  static Future<DeviceId> load(File f) async {
    try {
      final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      return DeviceId._(j['cert'] as String, j['key'] as String)..context;
    } catch (_) {
      // First use, or a damaged file.
    }
    final d = create();
    await f.parent.create(recursive: true);
    await f.writeAsString(jsonEncode({'cert': d._cert, 'key': d._key}), flush: true);
    // An iPhone app has its folder to itself, and may not start programs.
    if (!Platform.isWindows && !Platform.isIOS) await Process.run('chmod', ['600', f.path]);
    return d;
  }

  static DeviceId create() {
    final rnd = Random.secure();
    final random = FortunaRandom()..seed(KeyParameter(Uint8List.fromList(List.generate(32, (_) => rnd.nextInt(256)))));
    final curve = ECCurve_secp256r1();
    final pair = (ECKeyGenerator()..init(ParametersWithRandom(ECKeyGeneratorParameters(curve), random))).generateKeyPair();
    final private = pair.privateKey as ECPrivateKey, public = (pair.publicKey as ECPublicKey).Q!.getEncoded(false);

    final curveId = _seq([_oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x02, 0x01]), _oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x03, 0x01, 0x07])]);
    final signedWith = _seq([_oid([0x2A, 0x86, 0x48, 0xCE, 0x3D, 0x04, 0x03, 0x02])]); // ECDSA with SHA-256
    final name = _seq([_tlv(0x31, _seq([_oid([0x55, 0x04, 0x03]), _tlv(0x0C, utf8.encode('IngUn CloudShare'))]))]);
    final serial = List.generate(16, (i) => i == 0 ? 1 + rnd.nextInt(126) : rnd.nextInt(256));
    final body = _seq([
      _tlv(0xA0, _tlv(0x02, [2])), // version 3
      _tlv(0x02, serial),
      signedWith,
      name,
      _seq([_tlv(0x17, ascii.encode('200101000000Z')), _tlv(0x18, ascii.encode('99991231235959Z'))]),
      name,
      _seq([curveId, _tlv(0x03, [0, ...public])]),
    ]);
    final signer = Signer('SHA-256/ECDSA')..init(true, ParametersWithRandom(PrivateKeyParameter(private), random));
    final sig = signer.generateSignature(Uint8List.fromList(body)) as ECSignature;
    final cert = _seq([body, signedWith, _tlv(0x03, [0, ..._seq([_int(sig.r), _int(sig.s)])])]);

    final d = _bytes(private.d!, 32);
    final key = _seq([_tlv(0x02, [0]), curveId, _tlv(0x04, _seq([_tlv(0x02, [1]), _tlv(0x04, d), _tlv(0xA1, _tlv(0x03, [0, ...public]))]))]);
    return DeviceId._(_pem('CERTIFICATE', cert), _pem('PRIVATE KEY', key));
  }

  static List<int> _tlv(int tag, List<int> v) {
    final n = v.length;
    return [tag, if (n < 128) n else if (n < 256) ...[0x81, n] else ...[0x82, n >> 8, n & 255], ...v];
  }

  static List<int> _seq(List<List<int>> parts) => _tlv(0x30, [for (final p in parts) ...p]);
  static List<int> _oid(List<int> v) => _tlv(0x06, v);
  static List<int> _int(BigInt n) {
    final b = _bytes(n, (n.bitLength + 7) ~/ 8);
    return _tlv(0x02, [if (b.isEmpty || b[0] > 127) 0, ...b]);
  }

  static List<int> _bytes(BigInt n, int length) => [for (var i = length - 1; i >= 0; i--) ((n >> (8 * i)) & BigInt.from(255)).toInt()];

  static String _pem(String label, List<int> der) {
    final b = base64.encode(der);
    return ['-----BEGIN $label-----', for (var i = 0; i < b.length; i += 64) b.substring(i, min(i + 64, b.length)), '-----END $label-----', ''].join('\n');
  }

  static List<int> _unpem(String pem) => base64.decode(pem.split('\n').where((l) => !l.startsWith('-')).join());
}
