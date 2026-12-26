#!/bin/bash
# Uses the app on simulators, in Thai, and saves pictures of it.
set -e
APP=build/ios/iphonesimulator/Runner.app
ID=com.ingun.explorer
mkdir -p shots
pick() { # the newest simulator of a kind
  xcrun simctl list devices available -j | python3 -c '
import json, re, sys
d = json.load(sys.stdin)["devices"]
runs = sorted((k for k in d if "iOS" in k), key=lambda k: [int(x) for x in re.findall(r"\d+", k)], reverse=True)
print(next(x["udid"] for k in runs for x in d[k] if x["name"].startswith(sys.argv[1])))' "$1"
}
prepare() {
  xcrun simctl boot "$1" 2>/dev/null || true
  xcrun simctl bootstatus "$1" -b > /dev/null
  xcrun simctl status_bar "$1" override --time 9:41 --batteryState charged --batteryLevel 100 --wifiBars 3 || true
  xcrun simctl install "$1" "$APP"
  local d; d="$(xcrun simctl get_app_container "$1" $ID data)/Documents/Downloads"
  mkdir -p "$d/Box"
  for i in 1 2 3; do head -c $((i * 200000)) /dev/urandom > "$d/Report $i.pdf"; done
  cp assets/icon.png "$d/cover.png"; cp README.md "$d/notes.md"
  for e in pdf docx xlsx; do cp test/data/a.$e "$d/sample.$e"; done
}
step() { # device, step
  xcrun simctl terminate "$1" $ID 2>/dev/null || true
  local t; t="$(xcrun simctl get_app_container "$1" $ID data)/tmp"
  rm -f "$t/want" "$t/done"
  echo "== $2"
  echo "$2" > "$t/step"
  xcrun simctl launch "$1" $ID -AppleLanguages '(th)' -AppleLocale th_TH > /dev/null
  for _ in $(seq 1800); do
    if [ -s "$t/want" ]; then
      xcrun simctl io "$1" screenshot "shots/$(cat "$t/want").png" > /dev/null 2>&1
      rm "$t/want"
    fi
    if [ -f "$t/done" ]; then
      python3 -c 'import json, sys; j = json.load(open(sys.argv[1])); print(j["log"]); sys.exit(not j["ok"])' "$t/done" && return 0
      echo "::error::The step $2 failed"; return 1
    fi
    sleep 0.2
  done
  xcrun simctl io "$1" screenshot "shots/error-$2.png" || true
  echo "::error::The step $2 never ended"; return 1
}
phone=$(pick iPhone); pad=$(pick iPad)
bad=0
prepare "$phone"
for s in looks system view share folder; do step "$phone" $s || bad=1; done
xcrun simctl terminate "$phone" $ID; sleep 2
xcrun simctl io "$phone" screenshot shots/0-home-screen.png
xcrun simctl shutdown "$phone"
prepare "$pad"
step "$pad" wide || bad=1
exit $bad
