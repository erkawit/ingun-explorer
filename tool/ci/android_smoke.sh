#!/bin/bash
# Uses the app on a running emulator and saves pictures of it.
set -ex
P=com.ingun.explorer
mkdir -p shots
shot() { sleep "${2:-2}"; adb exec-out screencap -p > "shots/$1.png"; }
alive() { adb shell pidof $P; }
adb install test.apk
for i in 1 2 3; do head -c $((i * 200000)) /dev/urandom > "Report $i.pdf"; adb push "Report $i.pdf" /sdcard/Download/; done
adb push assets/icon.png /sdcard/Pictures/icon.png
adb push README.md /sdcard/Documents/notes.md
adb shell cmd locale set-app-locales $P --locales th || true
adb shell am start -W -n $P/.MainActivity; shot 1-permission 6
adb shell appops set $P MANAGE_EXTERNAL_STORAGE allow
adb shell am force-stop $P
adb shell am start -W -n $P/.MainActivity; shot 2-home 8
read -r W H < <(adb shell wm size | sed -E 's/.*: ([0-9]+)x([0-9]+).*/\1 \2/')
adb shell uiautomator dump /sdcard/ui.xml && adb pull /sdcard/ui.xml shots/ui.xml || true
# Everything the app logged, to catch errors the pictures do not show.
adb shell cmd uimode night yes; shot 3-dark 3
adb shell cmd uimode night no; sleep 2
adb shell input tap $((W * 92 / 100)) $((H * 6 / 100)); shot 4-menu 2
adb shell input keyevent BACK; sleep 1
alive
adb shell am start -n $P/.MainActivity -f 0x18001000 || true; shot 5-second-window 4
adb logcat -d -s flutter:V AndroidRuntime:E > shots/log.txt
! grep -E "FATAL|Unhandled Exception" shots/log.txt
alive
