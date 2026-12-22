#!/bin/bash
# sign_apk.sh IN OUT: signs an APK with the release key. INGUN_SIGNING_KEY holds
# the key (PKCS#8, base64); its certificate is public and lives in the repository.
set -euo pipefail
cd "$(dirname "$0")/.."
BT=$(ls -d "$ANDROID_HOME"/build-tools/* | sort -V | tail -1)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
printf %s "$INGUN_SIGNING_KEY" | tr -d '[:space:]' | base64 -d > "$T/key.pk8"
"$BT/zipalign" -f -P 16 4 "$1" "$T/aligned.apk"
"$BT/apksigner" sign --key "$T/key.pk8" --cert android/signing/cert.pem --out "$2" "$T/aligned.apk"
rm -f "$2.idsig"
"$BT/apksigner" verify --min-sdk-version 24 --print-certs "$2" | grep "SHA-256"
