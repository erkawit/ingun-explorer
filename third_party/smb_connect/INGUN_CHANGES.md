Copy of smb_connect 0.0.9 (https://github.com/vadia/smb_connect, Apache-2.0).

Changed for IngUn Explorer:
- `SmbConnect.connectAuth` takes `port` and `sourceAddress` (upstream always used port 445).
- `SmbConnect.connectAuth` takes `requireSigning` and `allowSmb1`. With signing
  required, guest sessions are refused and every answer must be signed, also
  asynchronous ones. A failed connection reports its reason.
- SMB 2.x signatures use `package:crypto`, which is several times faster.
- Signatures of answers are really verified (upstream forgot the key before
  each one), and a bad one ends the connection instead of timing out.
- `SmbConnect.shares` replaces `listShares` and keeps the kind and the remark of
  each share.
