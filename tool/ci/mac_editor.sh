#!/bin/bash
# Opens and creates files with IngUn Text Editor on a Mac.
set -ex
D="$HOME/Demo"
mkdir -p shots "$D"
shot() { screencapture -x "shots/$1.png"; }
fail() { shot error; echo "::error::$1"; exit 1; }
echo one > "$D/a b.txt"
cat > mouse.swift <<'S'
import CoreGraphics
import Foundation
let a = CommandLine.arguments, at = CGPoint(x: Double(a[1])!, y: Double(a[2])!)
let left = a.count > 3
for t in left ? [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] : [.mouseMoved, .rightMouseDown, .rightMouseUp] {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: left ? .left : .right)?.post(tap: .cghidEventTap)
  usleep(150_000)
}
S
swiftc mouse.swift -o mouse
A="build/macos/Build/Products/Release/IngUn Explorer.app/Contents/MacOS/IngUn Explorer"
key() { osascript -e "tell application \"System Events\" to key code $1${2:+ using $2}"; }
start() { "$A" "$D" >> shots/log.txt 2>&1 & P=$!; sleep 12; }
front() { osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$P') to true'; sleep 1; }
# A first run writes the settings, which the switch is then added to.
start; front; key 2 "command down"; sleep 3; kill $P; sleep 2
S=$(find ~/Library -name ingun.json 2>/dev/null | head -1)
[ -n "$S" ] || fail "No settings were saved"
python3 - "$S" <<'Y'
import json, sys
j = json.load(open(sys.argv[1]))
j["textEditor"], j["language"] = True, "th"
for w in j["workspaces"]:
    for t in w["tabs"]: t["dual"] = False
json.dump(j, open(sys.argv[1], "w"))
Y
hdiutil attach -nobrowse -mountpoint /tmp/editor editor.dmg
cp -R "/tmp/editor/IngUn Text Editor.app" /Applications/
hdiutil detach /tmp/editor
xattr -dr com.apple.quarantine "/Applications/IngUn Text Editor.app" || true
/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "/Applications/IngUn Text Editor.app"
start; front; ./mouse 300 198; sleep 3; shot 1-file-menu
key 125; key 36; sleep 15; shot 2-opened
pgrep -f "/Applications/IngUn Text Editor.app" || fail "The editor did not open"
# The third line of the folder's menu, after paste and new folder, creates a file; Python is the eighth kind.
front; ./mouse 500 500; sleep 3; shot 3-folder-menu
for i in 1 2 3; do key 125; done; key 36; sleep 2; shot 4-kinds
for i in $(seq 8); do key 125; done; key 36; sleep 2
osascript -e 'tell application "System Events" to keystroke "hello"'; sleep 1; shot 5-name; key 36; sleep 10; shot 6-created
[ -f "$D/hello.py" ] || fail "hello.py was not created"
# The editor waits for a click before it takes keys.
AT=$(osascript -e 'tell application "System Events" to tell (first process whose frontmost is true) to get {position, size} of window 1' | tr -d ' ')
IFS=, read -r X Y W H <<< "$AT"; ./mouse $((X + W * 2 / 3)) $((Y + H / 2)) left; sleep 1
osascript -e 'tell application "System Events" to keystroke "x=1"'; sleep 1; key 1 "command down"; sleep 3; shot 7-saved
[ -s "$D/hello.py" ] || fail "The editor did not save hello.py"
kill $P
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" shots/log.txt
