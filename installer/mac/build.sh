#!/bin/bash
# Makes the Mac installers from the built app. Runs on a Mac with dmgbuild.
#   dist/IngUn-Explorer.dmg  opens the app's own installer (lib/setup)
#   dist/IngUn-Explorer.pkg  uses Apple's, for managed Macs and scripts
#
# With an Apple Developer account, set INGUN_MAC_APP_ID ("Developer ID
# Application: …"), INGUN_MAC_PKG_ID ("Developer ID Installer: …") and
# INGUN_NOTARY_PROFILE (a notarytool keychain profile); macOS then opens the
# installer without a warning.
set -euo pipefail
cd "$(dirname "$0")/../.."
APP="build/macos/Build/Products/Release/IngUn Explorer.app"
V=$(sed -nE 's/^version: ([0-9.]+).*/\1/p' pubspec.yaml)
W=$(mktemp -d); trap 'rm -rf "$W"' EXIT
mkdir -p dist "$W/root/Applications"
ditto "$APP" "$W/root/Applications/IngUn Explorer.app"
if [ -n "${INGUN_MAC_APP_ID:-}" ]; then
  find "$W/root/Applications/IngUn Explorer.app/Contents/Frameworks" -maxdepth 1 -name '*.framework' \
    -exec codesign --force --options runtime --timestamp --sign "$INGUN_MAC_APP_ID" {} \;
  codesign --force --options runtime --timestamp --sign "$INGUN_MAC_APP_ID" "$W/root/Applications/IngUn Explorer.app"
fi
codesign --verify --deep --strict "$W/root/Applications/IngUn Explorer.app"
# Always install to Applications, even if a copy of the app lies elsewhere.
pkgbuild --analyze --root "$W/root" "$W/parts.plist"
plutil -replace 0.BundleIsRelocatable -bool NO "$W/parts.plist"
pkgbuild --root "$W/root" --component-plist "$W/parts.plist" --identifier com.ingun.explorer --version "$V" "$W/app.pkg"
sed "s/@VERSION@/$V/" installer/mac/distribution.xml > "$W/distribution.xml"
SIGN=(); [ -z "${INGUN_MAC_PKG_ID:-}" ] || SIGN=(--sign "$INGUN_MAC_PKG_ID" --timestamp)
productbuild --distribution "$W/distribution.xml" --package-path "$W" --resources installer/mac/resources ${SIGN[@]+"${SIGN[@]}"} dist/IngUn-Explorer.pkg
rm -f dist/IngUn-Explorer.dmg
python3 -m dmgbuild -s installer/mac/dmg/settings.py -D app="$W/root/Applications/IngUn Explorer.app" \
  -D here="$PWD/installer/mac/dmg" "IngUn Explorer" dist/IngUn-Explorer.dmg
if [ -n "${INGUN_NOTARY_PROFILE:-}" ]; then
  for f in dist/IngUn-Explorer.pkg dist/IngUn-Explorer.dmg; do
    xcrun notarytool submit "$f" --keychain-profile "$INGUN_NOTARY_PROFILE" --wait
    xcrun stapler staple "$f"
  done
fi
ls -l dist
