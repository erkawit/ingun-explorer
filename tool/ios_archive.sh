#!/bin/bash
# Packs the iPhone and iPad app into build/ios/IngUn.xcarchive without a
# developer account; the export for TestFlight puts the real signature on.
#   bash tool/ios_archive.sh BUILD_NUMBER
set -e
cd "$(dirname "$0")/.."
OUT=build/ios/IngUn.xcarchive
flutter build ios --release --config-only --no-codesign --build-number "$1" --dart-define=RELEASE=true
xcodebuild archive -quiet -workspace ios/Runner.xcworkspace -scheme Runner -configuration Release \
  -destination generic/platform=iOS -archivePath "$OUT" CODE_SIGNING_ALLOWED=NO
APP="$OUT/Products/Applications/Runner.app"
# The export copies the rights an app asks for from its signature.
for f in "$APP"/Frameworks/*; do codesign --force --sign - "$f"; done
codesign --force --sign - --entitlements ios/Runner/Runner.entitlements "$APP"
codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q HotspotConfiguration
/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' -c 'Print CFBundleVersion' -c 'Print DTSDKName' "$APP/Info.plist"
du -sh "$APP"
