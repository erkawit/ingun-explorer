#!/bin/bash
# Uses the installed app on a sample folder, with real key presses, and saves
# pictures of the screen.
set -ex
APP="/Applications/IngUn Explorer.app"
D="$HOME/Demo"
mkdir -p shots "$D"/{Projects,Photos,Documents}
shot() { screencapture -x "shots/$1.png"; }
fail() { shot error; echo "::error::$1"; exit 1; }
keys() { osascript -e "tell application \"System Events\" to $1"; sleep "${2:-1}"; }
for i in 1 2 3; do head -c $((i * 300000)) /dev/urandom > "$D/Report $i.pdf"; done
cp design/logo-mark.png "$D/cover.png"
printf '# IngUn Explorer\n- FTP, SMB, IP transfer\n' > "$D/notes.md"
for e in pdf docx pptx; do cp test/data/a.$e "$D/$e-sample.$e"; done
ln -s notes.md "$D/link.md"
cat > mouse.swift <<'S'
import CoreGraphics
import Foundation
// mouse right|left X Y, or mouse window PID for the number of its window
let a = CommandLine.arguments, right = a[1] == "right"
if a[1] == "window" {
  let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
  let own = all.first { $0[kCGWindowOwnerPID as String] as? Int == Int(a[2]) && $0[kCGWindowLayer as String] as? Int == 0 }
  print(own?[kCGWindowNumber as String] as? Int ?? 0)
  exit(0)
}
let at = CGPoint(x: Double(a[2])!, y: Double(a[3])!)
let types: [CGEventType] = right ? [.mouseMoved, .rightMouseDown, .rightMouseUp] : [.mouseMoved, .leftMouseDown, .leftMouseUp]
for t in types {
  CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: at, mouseButton: right ? .right : .left)?.post(tap: .cghidEventTap)
  usleep(150_000)
}
S
swiftc mouse.swift -o mouse
"$APP/Contents/MacOS/IngUn Explorer" "$D" > shots/log.txt 2>&1 &
P=$!
sleep 12
kill -0 $P || fail "The app closed"
osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$P') to true'; sleep 1
shot 1-folder
# The window has to fill the screen between the menu bar and the Dock.
cat > filled.swift <<'S'
import AppKit
let all = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
let own = all.first { $0[kCGWindowOwnerPID as String] as? Int == Int(CommandLine.arguments[1]) && $0[kCGWindowLayer as String] as? Int == 0 }
let b = own.flatMap { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary) } ?? .zero
let s = NSScreen.main!, v = s.visibleFrame
let want = CGRect(x: v.minX, y: s.frame.maxY - v.maxY, width: v.width, height: v.height)
print(b, want)
exit(zip([b.minX, b.minY, b.width, b.height], [want.minX, want.minY, want.width, want.height]).allSatisfy { abs($0 - $1) < 2 } ? 0 : 1)
S
swiftc filled.swift -o filled
./filled $P || fail "The window does not fill the screen"
# The system asks about the runner itself in the middle of the screen, so the
# click goes beside that and the pictures show only the app's window.
own() { screencapture -x -o -l "$(./mouse window $P)" "shots/$1.png"; }
# The menu of a file: its second line asks which program.
./mouse right 300 294; sleep 3; own 7-open-menu
keys 'key code 125'; keys 'key code 125'; keys 'keystroke return' 4; own 7-open-chooser
keys 'key code 53'
keys 'keystroke "cover"'
keys 'keystroke "c" using command down'
osascript -e 'POSIX path of (the clipboard as «class furl»)' | grep -qx "$D/cover.png" || fail "The clipboard does not hold the file"
keys 'keystroke "v" using command down' 3
[ -f "$D/cover (2).png" ] || fail "Paste made no copy"
keys 'keystroke "z" using command down' 3
[ ! -e "$D/cover (2).png" ] || fail "Undo left the copy"
keys 'keystroke "z" using {command down, shift down}' 3
[ -f "$D/cover (2).png" ] || shot redo-refused   # Taking files out of the Trash can need Full Disk Access.
keys 'keystroke "d" using command down'
keys 'keystroke "cover"'
keys 'keystroke "p" using option down' 3
shot 2-two-panes
keys 'keystroke "f" using command down'
keys 'keystroke "cover"' 3
shot 3-search
keys 'key code 53'
for e in pdf docx pptx; do keys "keystroke \"$e\""; keys 'key code 49' 4; shot "5-$e"; keys 'key code 53'; done
osascript -e 'tell application "System Events" to tell appearance preferences to set dark mode to true'; sleep 3
shot 4-dark
open 'x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension'; sleep 8; shot 6-privacy; open 'x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Security'; sleep 5; shot 6-privacy-security; osascript -e 'quit app "System Settings"' || true
ps -o rss= -p $P | awk '{printf "Memory: %d MB\n", $1/1024}'
kill -0 $P || fail "The app closed"
kill $P
sleep 2
# A program chosen for a type of file.
S=$(find "$HOME/Library" -name ingun.json 2>/dev/null | head -1)
[ -n "$S" ] || fail "No settings were saved"
python3 - "$S" <<'PY'
import json, sys
j = json.load(open(sys.argv[1]))
j["openWith"] = {"md": "/System/Applications/TextEdit.app"}
json.dump(j, open(sys.argv[1], "w"))
PY
"$APP/Contents/MacOS/IngUn Explorer" "$D" > shots/log-open.txt 2>&1 &
P=$!
sleep 10
osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$P') to true'; sleep 1
keys 'keystroke "notes"'; keys 'keystroke return' 6; shot 7-open-chosen
pgrep -x TextEdit || fail "The chosen program did not open the file"
pkill -x TextEdit || true
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" shots/log-open.txt
kill $P; sleep 2
# Folders that other programs open, with the switch on and off again.
BIN="$APP/Contents/MacOS/IngUn Explorer"
front() { lsappinfo info -only name "$(lsappinfo front)"; }
"$BIN" --default-on || fail "Could not become the default"
defaults read -g NSFileViewer
cat > reveal.swift <<'S'
import AppKit
NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: CommandLine.arguments[1])])
RunLoop.main.run(until: Date().addingTimeInterval(3))
S
swift reveal.swift "$D/notes.md"; sleep 8; shot 8-default-reveal; front
pgrep -f "$BIN" || fail "Show in Finder did not come to the app"
R=$(pgrep -f "$BIN" | head -1)
./filled $R || fail "The folder does not fill the screen"
osascript -e 'tell application "System Events" to tell (first process whose unix id is '$R') to set size of window 1 to {600, 500}'; sleep 1
! ./filled $R || fail "The window cannot be made smaller"
swift reveal.swift "$D/cover.png"; sleep 4; shot 8-default-again
./filled $R || fail "The second folder does not fill the screen"
pkill -f "$BIN"; sleep 2
"$BIN" --default-off || fail "Could not give folders back to Finder"
! defaults read -g NSFileViewer 2>/dev/null
swift reveal.swift "$D/notes.md"; sleep 4; shot 8-default-off; front
! pgrep -f "$BIN" || fail "The app still opens folders"
# Thrown away while switched on: Finder must take over by itself.
"$BIN" --default-on; tar cf app.tar -C /Applications "IngUn Explorer.app"; sudo rm -r "$APP"
swift reveal.swift "$D/cover.png"; sleep 4; shot 8-default-gone; front
defaults delete -g NSFileViewer; sudo tar xf app.tar -C /Applications
# A disk image counts as a drive to eject. Without settings there are two tabs,
# so the place of its button is known. The empty list of pins is above.
rm -f "$S"
hdiutil create -size 20m -fs HFS+ -volname STICK stick.dmg; hdiutil attach stick.dmg; echo hi > /Volumes/STICK/hi.txt
"$APP/Contents/MacOS/IngUn Explorer" /Volumes/STICK > shots/log-eject.txt 2>&1 &
P=$!
sleep 10; own 9-drives
osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$P') to true'; sleep 1
# The button beside it, while a program has a file on it open and after that.
tail -f /Volumes/STICK/hi.txt > /dev/null & T=$!
./mouse left 204 617; sleep 6; own 9-eject-busy
[ -d /Volumes/STICK ] || fail "Ejected a drive in use"
kill $T; sleep 6
./mouse left 204 617; sleep 6; own 9-ejected
[ ! -d /Volumes/STICK ] || fail "The button did not eject the drive"
kill -0 $P || fail "The app closed"
kill $P
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" shots/log-eject.txt
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" shots/log.txt
