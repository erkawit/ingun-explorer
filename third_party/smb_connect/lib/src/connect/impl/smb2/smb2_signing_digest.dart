import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:pointycastle/export.dart';
import 'package:smb_connect/src/exceptions.dart';
import 'package:smb_connect/src/connect/impl/smb2/smb2_constants.dart';
import 'package:smb_connect/src/connect/smb_util.dart';
import 'package:smb_connect/src/utils/extensions.dart';

import '../../common/common_server_message_block.dart';
import '../../common/smb_signing_digest.dart';
import 'smb3_key_derivation.dart';

class Smb2SigningDigest implements SMBSigningDigest {
  static const int SIGNATURE_OFFSET = 48;
  static const int SIGNATURE_LENGTH = 16;
  Mac? _digest;

  /// SMB 2.x; several times faster than pointycastle's HMAC.
  crypto.Hmac? _hmac;

  Uint8List _mac(Uint8List data, int offset, int length) {
    final part = Uint8List.sublistView(data, offset, offset + length);
    if (_hmac != null) return Uint8List.fromList(_hmac!.convert(part).bytes);
    final m = _digest!..reset();
    m.update(part, 0, length);
    final out = Uint8List(m.macSize);
    m.doFinal(out, 0);
    return out;
  }

  Smb2SigningDigest(
      Uint8List sessionKey, int dialect, Uint8List? preauthIntegrityHash) {
    Mac m;
    Uint8List signingKey;
    switch (dialect) {
      case Smb2Constants.SMB2_DIALECT_0202:
      case Smb2Constants.SMB2_DIALECT_0210:
        _hmac = crypto.Hmac(crypto.sha256, sessionKey);
        return;
      case Smb2Constants.SMB2_DIALECT_0300:
      case Smb2Constants.SMB2_DIALECT_0302:
        signingKey = Smb3KeyDerivation.deriveSigningKey(
            dialect, sessionKey, Uint8List(0) /* unimplemented */);
        m = Mac("AES/CMAC");
        break;
      case Smb2Constants.SMB2_DIALECT_0311:
        if (preauthIntegrityHash == null) {
          throw SmbIllegalArgumentException(
              "Missing preauthIntegrityHash for SMB 3.1");
        }
        signingKey = Smb3KeyDerivation.deriveSigningKey(
            dialect, sessionKey, preauthIntegrityHash);
        m = Mac("AES/CMAC");
        break;
      default:
        throw SmbIllegalArgumentException("Unknown dialect");
    }
    m.init(KeyParameter(signingKey));
    _digest = m;
  }

  @override
  void sign(Uint8List data, int offset, int length,
      CommonServerMessageBlock? request, CommonServerMessageBlock? response) {
    // zero out signature field
    int index = offset + SIGNATURE_OFFSET;
    for (int i = 0; i < SIGNATURE_LENGTH; i++) {
      data[index + i] = 0;
    }

    // set signed flag
    int oldFlags = SMBUtil.readInt4(data, offset + 16);
    int flags = oldFlags | Smb2Constants.SMB2_FLAGS_SIGNED;
    SMBUtil.writeInt4(flags, data, offset + 16);

    Uint8List sig = _mac(data, offset, length);
    byteArrayCopy(
        src: sig,
        srcOffset: 0,
        dst: data,
        dstOffset: offset + SIGNATURE_OFFSET,
        length: SIGNATURE_LENGTH);
  }

  @override
  bool verify(Uint8List data, int offset, int length, int extraPad,
      CommonServerMessageBlock msg) {
    int flags = SMBUtil.readInt4(data, offset + 16);
    if ((flags & Smb2Constants.SMB2_FLAGS_SIGNED) == 0) {
      // log.error("The server did not sign a message we expected to be signed");
      return true;
    }

    Uint8List sig = Uint8List(SIGNATURE_LENGTH);
    byteArrayCopy(
        src: data,
        srcOffset: offset + SIGNATURE_OFFSET,
        dst: sig,
        dstOffset: 0,
        length: SIGNATURE_LENGTH);

    int index = offset + SIGNATURE_OFFSET;
    for (int i = 0; i < SIGNATURE_LENGTH; i++) {
      data[index + i] = 0;
    }

    Uint8List cmp = Uint8List(SIGNATURE_LENGTH);
    Uint8List sig2 = _mac(data, offset, length);
    byteArrayCopy(
        src: sig2,
        srcOffset: 0,
        dst: cmp,
        dstOffset: 0,
        length: SIGNATURE_LENGTH);
    if (!isEqualMessageDigest(sig, cmp)) {
      return true;
    }
    return false;
  }
}
