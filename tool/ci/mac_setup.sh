#!/bin/bash
# Uses the disk image as a person does, twice: a first install, then an update.
set -ex
APP="/Applications/IngUn Explorer.app"
mkdir -p shots
shot() { screencapture -x "shots/$1.png"; }
fail() { shot setup-error; echo "::error::$1"; exit 1; }
dark() { osascript -e "tell application \"System Events\" to tell appearance preferences to set dark mode to $1"; sleep 2; }
enter() { osascript -e 'tell application "System Events" to key code 36'; }
running() { ps -axo comm= | grep -qF "$1"; }
# Nothing in the way until the update below. Apps started with "open" see this too.
launchctl setenv INGUN_UPDATES off
[ ! -e "$APP" ] || fail "The app is already installed"
open dist/IngUn-Explorer.dmg; sleep 5
shot setup-0-disk
V="/Volumes/IngUn Explorer/IngUn Explorer.app"
codesign --verify --deep --strict "$V"
for name in setup setup-dark; do
  [ $name = setup ] || dark true
  open "$V"; sleep 8
  running "$V" || fail "The installer did not open"
  shot $name-1-welcome
  enter; sleep 0.6; shot $name-2-installing
  sleep 6; shot $name-3-done
  codesign --verify --deep --strict "$APP" || fail "Nothing was installed"
  ls -A /Applications | grep -F .ingun && fail "Leftovers in Applications"
  enter; sleep 7
  running "$APP/Contents/MacOS/" || fail "The installed app did not open"
  ! running "$V" || fail "The installer is still open"
  shot $name-4-opened
  pkill -f "$APP/Contents/MacOS/"; sleep 2
done
dark false
hdiutil detach "/Volumes/IngUn Explorer"
# The app updates itself: "Later" at first, then "Install now" when it opens again.
python3 tool/ci/releases.py 8123 dist/IngUn-Explorer.dmg & SERVER=$!
key() { osascript -e "tell application \"System Events\" to key code $1"; sleep 1; }
start() {
  INGUN_UPDATES=http://127.0.0.1:8123 "$APP/Contents/MacOS/IngUn Explorer" > shots/log-update.txt 2>&1 & U=$!
  sleep 12; kill -0 $U || fail "The app closed"
  osascript -e 'tell application "System Events" to set frontmost of (first process whose unix id is '$U') to true'; sleep 1
}
waiting() { find "$HOME/Library/Application Support" -path '*updates*' -name IngUn-Explorer.dmg 2>/dev/null | grep -q .; }
OLD=$(stat -f %i "$APP")
start; shot update-1-found
key 48; key 48; key 36; sleep 3; shot update-2-downloading
for i in $(seq 60); do ! waiting || break; sleep 1; done
sleep 2; shot update-3-ready
waiting || fail "Nothing was downloaded"
kill $U; sleep 2
start; shot update-4-asks-again
key 48; key 48; key 36; sleep 5; shot update-5-installing
for i in $(seq 40); do [ "$(stat -f %i "$APP" 2>/dev/null || echo "$OLD")" = "$OLD" ] || break; sleep 1; done
sleep 10; shot update-6-opened
! kill -0 $U 2>/dev/null || fail "The old version is still open"
[ "$(stat -f %i "$APP")" != "$OLD" ] || fail "The app was not replaced"
codesign --verify --deep --strict "$APP" || fail "The new copy is damaged"
running "$APP/Contents/MacOS/" || fail "The new version did not open"
[ ! -e "/Volumes/IngUn Explorer" ] || fail "The disk image was left open"
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" shots/log-update.txt
pkill -f "$APP/Contents/MacOS/"; kill $SERVER; sleep 1
rm -rf "$APP"
# Apple's installer, for the logo and the introduction.
open dist/IngUn-Explorer.pkg; sleep 6; shot setup-pkg
osascript -e 'tell application "System Events" to key code 36'; sleep 2; shot setup-pkg-2
pkill -x Installer || true
