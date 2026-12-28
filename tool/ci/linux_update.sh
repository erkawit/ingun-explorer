#!/bin/bash
# Lets the app find, download and install a new version, as a person does:
# "Later" at first, and "Install now" the next time it opens.
#   linux_update.sh KIND PROGRAM FILE
# FILE is what KIND (AppImage, folder, package) is updated with, and PROGRAM is
# the copy to start, which must differ from the one in FILE.
set -e
KIND=$1 APP=$2 FILE=$3
if [ -z "$IN_SESSION" ]; then
  mkdir -p shots; : > "shots/update-$KIND.txt"
  export IN_SESSION=1 HOME=$(mktemp -d) XDG_CURRENT_DESKTOP=GNOME INGUN_UPDATES=http://127.0.0.1:8123
  unset XDG_CONFIG_HOME XDG_CACHE_HOME XDG_DATA_HOME
  # Nobody is here to type a password.
  mkdir "$HOME/bin"; printf '#!/bin/sh\nexec sudo "$@"\n' > "$HOME/bin/pkexec"; chmod +x "$HOME/bin/pkexec"
  [ -e /dev/fuse ] || export APPIMAGE_EXTRACT_AND_RUN=1
  PATH=$HOME/bin:$PATH exec xvfb-run -a -s "-screen 0 1280x800x24" dbus-run-session -- bash "$0" "$@"
fi
set -x
openbox & sleep 1
python3 tool/ci/releases.py 8123 "$FILE" & SERVER=$!
trap 'kill $SERVER' EXIT
LOG=$PWD/shots/update-$KIND.txt
shot() { import -window root "shots/update-$KIND-$1.png"; }
fail() { shot error; cat "$LOG"; echo "::error::$1"; exit 1; }
start() { "$APP" >> "$LOG" 2>&1 & P=$!; sleep 9; kill -0 $P || fail "The app closed"; }
button() { xdotool key Tab; sleep 0.5; xdotool key Tab; sleep 0.5; xdotool key Return; }
ready() { find "$HOME" -path '*updates*' -name "$(basename "$FILE")" | grep -q .; }
start; shot 1-found
button
for _ in $(seq 60); do ready && break; sleep 1; done
sleep 2; shot 2-ready; ready || fail "Nothing was downloaded"
pkill -f '[/]ingun-explorer$'; sleep 2
start; shot 3-asks-again
OLD=$(pgrep -f '[/]ingun-explorer$'); button
NEW=
for _ in $(seq 60); do sleep 1; NEW=$(pgrep -f '[/]ingun-explorer$' || true); [ -n "$NEW" ] && [ "$NEW" != "$OLD" ] && [ "$(echo $NEW | wc -w)" = 1 ] && break; done
[ -n "$NEW" ] && [ "$NEW" != "$OLD" ] || fail "The new version did not open"
sleep 5; shot 4-opened
kill $NEW
echo "OK $KIND"
