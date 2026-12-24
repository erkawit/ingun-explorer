#!/bin/bash
# Hands files from the right-click menu to IngUn Compress on a Mac.
set -ex
D="$HOME/Demo"
mkdir -p shots "$D"
shot() { screencapture -x "shots/$1.png"; }
fail() { shot error; echo "::error::$1"; exit 1; }
echo one > "$D/a b.txt"; (cd "$D" && zip -q c.zip "a b.txt")
cat > mouse.swift <<'S'
import CoreGraphics
import Foundation
let a = CommandLine.arguments, at = CGPoint(x: Double(a[1])!, y: Double(a[2])!)
for t in [CGEventType.mouseMoved, .rightMouseDown, .rightMouseUp] {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: .right)?.post(tap: .cghidEventTap)
  usleep(150_000)
}
S
swiftc mouse.swift -o mouse
# A Mac finds the app wherever it is, so the one just built has to go for now.
BUILT=other/build/macos/Build/Products/Release
REG=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
$REG -u "$PWD/$BUILT/IngUn Compress.app" || true
tar cf other.tar -C $BUILT "IngUn Compress.app"; rm -r "$BUILT/IngUn Compress.app"
"build/macos/Build/Products/Release/IngUn Explorer.app/Contents/MacOS/IngUn Explorer" "$D" > shots/log.txt 2>&1 &
P=$!
sleep 12; shot 1-folder
key() { osascript -e "tell application \"System Events\" to key code $1"; }
# send Y NAME: the twelfth line of the file's menu, then the first behind it.
send() {
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$P') to true'; sleep 1
  ./mouse 300 "$1"; sleep 3
  for i in $(seq 12); do key 125; done
  shot "$2-menu"; key 36; sleep 2; shot "$2-choices"; key 125; key 36; sleep 10; shot "$2"
}
send 218 missing
! pgrep -f "IngUn Compress.app" || fail "Something started without IngUn Compress"
key 53
tar xf other.tar -C /Applications
$REG -f "/Applications/IngUn Compress.app"
send 218 compress
pgrep -f "/Applications/IngUn Compress.app" || fail "IngUn Compress did not open for a file"
pkill -f "/Applications/IngUn Compress.app"; sleep 2
send 250 extract
pgrep -f "/Applications/IngUn Compress.app" || fail "IngUn Compress did not open for an archive"
kill $P
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" shots/log.txt
