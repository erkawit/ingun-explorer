#!/bin/bash
# Uses the installed app on a sample folder, with real key presses, and saves
# pictures of the screen. Needs xvfb, openbox, xdotool, xclip, imagemagick and
# dbus: linux_smoke.sh [program]
set -e
APP=${1:-ingun-explorer}
if [ -z "$IN_SESSION" ]; then
  mkdir -p shots; : > shots/log.txt
  export IN_SESSION=1 HOME=$(mktemp -d) INGUN_UPDATES=off GTK_USE_PORTAL=0
  unset XDG_CONFIG_HOME XDG_CACHE_HOME
  # D-Bus takes the home from the list of users otherwise.
  export XDG_DATA_HOME=$HOME/.local/share
  export XDG_CURRENT_DESKTOP=GNOME
  exec xvfb-run -a -s "-screen 0 1840x800x24" dbus-run-session -- bash "$0" "$@"
fi
set -x
openbox & sleep 1
D=$HOME/Demo LOG=$PWD/shots/log.txt
mkdir -p "$D"/{Projects,Photos,Documents}
shot() { import -window root "shots/$1.png"; }
fail() { shot error; cat "$LOG"; echo "::error::$1"; exit 1; }
keys() { xdotool key --clearmodifiers "$1"; sleep "${2:-1}"; }
typed() { xdotool type --delay 40 "$1"; sleep 1; }
start() { "$APP" "$@" >> "$LOG" 2>&1 & P=$!; for _ in $(seq 20); do sleep 1; xdotool search --onlyvisible --class ingun > /dev/null 2>&1 && break; done; sleep 4; kill -0 $P || fail "The app closed"; }
window() { xdotool search --onlyvisible --class ingun | tail -1; }
filled() { xdotool getwindowgeometry "$(window)" | grep -q "Geometry: 1840x7[5-9]"; }
# A double click on the title bar makes a window that fills the screen smaller, and the other way round.
toggle() { xdotool mousemove 920 8 click --repeat 2 --delay 100 1; sleep 1; }
stop() { kill -0 $P || fail "The app closed"; kill $P; wait $P 2> /dev/null || true; sleep 1; }
for i in 1 2 3; do head -c $((i * 300000)) /dev/urandom > "$D/Report $i.pdf"; done
cp assets/icon.png "$D/cover.png"
printf '# IngUn Explorer\n- FTP, SMB, IP transfer\n' > "$D/notes.md"
for e in pdf docx pptx; do cp test/data/a.$e "$D/$e-sample.$e"; done
ln -s notes.md "$D/link.md"

start "$D"; shot 1-folder
filled || fail "The window does not fill the screen"

# ---- copy, paste, undo, and the clipboard shared with other file managers
typed cover; keys ctrl+c
xclip -o -selection clipboard -t x-special/gnome-copied-files | grep -q "^file://$D/cover.png" || fail "The clipboard does not hold the file"
xclip -o -selection clipboard -t text/uri-list | grep -q "file://$D/cover.png" || fail "No list of addresses in the clipboard"
keys ctrl+v 3; [ -f "$D/cover (2).png" ] || fail "Paste made no copy"
keys ctrl+z 3; [ ! -e "$D/cover (2).png" ] || fail "Undo left the copy"
ls "$HOME/.local/share/Trash/files" "$HOME/.local/share/Trash/info"
keys ctrl+shift+z 3; [ -f "$D/cover (2).png" ] || fail "Redo did not bring the copy back"
echo other > "$HOME/แฟ้ม here.txt"
printf 'file://%s\r\n' "$(python3 -c 'import sys, urllib.parse as u; print(u.quote(sys.argv[1]))' "$HOME/แฟ้ม here.txt")" | xclip -i -selection clipboard -t text/uri-list
keys ctrl+v 3; [ -f "$D/แฟ้ม here.txt" ] || fail "A file copied in another program was not pasted"

# ---- the rest of the window
typed cover; keys alt+p 3; shot 2-two-panes; keys alt+p
keys ctrl+f; typed cover; sleep 2; shot 3-search; keys Escape; keys Escape
for e in pdf docx; do typed $e-; keys space 4; shot "4-$e"; keys Escape; done
ps -o rss= -p $P | awk '{printf "Memory: %d MB\n", $1/1024}'
stop

# ---- opened with the program that the system has for a type
mkdir -p "$HOME/.local/share/applications"
printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/opened"\n' "$HOME" > "$HOME/viewer"; chmod +x "$HOME/viewer"
printf '[Desktop Entry]\nType=Application\nName=Test Viewer\nExec=%s/viewer %%F\nMimeType=text/markdown;\n' "$HOME" > "$HOME/.local/share/applications/viewer.desktop"
gio mime text/markdown viewer.desktop
printf '[Desktop Entry]\nType=Application\nName=Other Files\nExec=%s/viewer %%U\nMimeType=inode/directory;\n' "$HOME" > "$HOME/.local/share/applications/others.desktop"
gio mime inode/directory others.desktop
start "$D"; typed notes; keys Return 3
[ "$(cat "$HOME/opened")" = "$D/notes.md" ] || fail "The program for the type did not get the file"
xdotool mousemove 750 315 click 3; sleep 2; shot 5-menu; keys Escape
stop
# Switched on in the settings, IngUn Text Editor comes first for text.
printf '#!/bin/sh\necho "editor $*" > "%s/opened"\n' "$HOME" > "$HOME/ingun-text-editor"; chmod +x "$HOME/ingun-text-editor"
python3 -c 'import json, sys; j = json.load(open(sys.argv[1])); j["textEditor"] = True; json.dump(j, open(sys.argv[1], "w"))' "$(find "$HOME" -name ingun.json | head -1)"
PATH=$HOME:$PATH start "$D"; typed notes; keys Return 3; stop
[ "$(cat "$HOME/opened")" = "editor $D/notes.md" ] || fail "IngUn Text Editor did not get the file"

# ---- a file dragged from one window to another, as between two programs
mkdir -p "$HOME/A" "$HOME/B" "$HOME/other"; echo hi > "$HOME/A/alpha.txt"
place() { toggle; ! filled || fail "The window cannot be made smaller"; xdotool windowsize "$1" 900 700 windowmove "$1" "$2" 20; }
start "$HOME/A"; P1=$P; W1=$(xdotool search --onlyvisible --class ingun | tail -1); place "$W1" 0
XDG_DATA_HOME=$HOME/other start "$HOME/B"; W2=$(xdotool search --onlyvisible --class ingun | grep -vx "$W1" | tail -1); place "$W2" 920; sleep 2
xdotool mousemove 300 180 sleep 0.3 mousedown 1 sleep 0.4
for x in 315 500 890 1000 1200 1400 1450; do xdotool mousemove $x $((180 + x / 5)); sleep 0.3; done
xdotool mouseup 1; sleep 3; shot 6-dragged
[ -f "$HOME/B/alpha.txt" ] || fail "The dragged file did not arrive"
stop; P=$P1; stop

# ---- folders that other programs open, with the switch on and off again
show() { dbus-send --session --print-reply --dest=org.freedesktop.FileManager1 /org/freedesktop/FileManager1 org.freedesktop.FileManager1.ShowItems array:string:"file://$D/notes.md" string:""; }
folders() { gio mime inode/directory | sed -n "1s/.*: //p"; }
"$APP" --default-on || fail "Could not become the default"
[ "$(folders)" = com.ingun.explorer.desktop ] || fail "Folders still open elsewhere"
show; sleep 8; shot 7-reveal
pgrep -x ingun-explorer > /dev/null || fail "Show in folder did not come to the app"
filled || fail "The folder does not fill the screen"
toggle; ! filled || fail "The window cannot be made smaller"
show; sleep 4; shot 7-reveal-again
filled || fail "The second folder does not fill the screen"
pkill -x ingun-explorer; sleep 1
"$APP" --default-off || fail "Could not give folders back"
[ "$(folders)" = others.desktop ] || fail "Folders did not go back to the program from before"
! show || fail "The app still answers Show in folder"
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" "$LOG" || fail "Errors in the log"
echo OK
