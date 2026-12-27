#!/bin/bash
# Opens, creates and saves files with IngUn Text Editor on a running emulator.
set -ex
P=com.ingun.explorer
E=com.ingunsofttech.texteditor
D=/sdcard/Download
mkdir -p shots
shot() { sleep "${2:-2}"; adb exec-out screencap -p > "shots/$1.png"; }
fail() { shot error 0; adb logcat -d > shots/full-log.txt; adb logcat -d | grep -iE "ActivityTaskManager|AndroidRuntime|SecurityException|flutter|texteditor|UriGrants" | tail -60; exit 1; }
tap() { python3 tool/ci/tap.py "$@" || fail; }
front() { adb shell dumpsys activity activities | grep -m1 topResumedActivity | grep "$1" || fail; }
back() { adb shell am start -n $P/.MainActivity --activity-reorder-to-front; sleep 3; }
adb shell settings put global hide_error_dialogs 1
adb install test.apk
for i in $(seq 30); do adb shell "mkdir -p $D && touch $D/.ready && rm $D/.ready" && break; sleep 2; done
echo one > one.txt; adb push one.txt $D/
adb shell cmd locale set-app-locales $P --locales th
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell appops set $P MANAGE_EXTERNAL_STORAGE allow
adb root; sleep 3; adb wait-for-device
adb shell "D=/data/data/$P/files; mkdir -p \$D/updates; echo '{\"auto\":false,\"source\":\"off\"}' > \$D/updates/state.json; chown -R \$(stat -c %u:%g \$D) \$D; restorecon -R \$D"
adb unroot; sleep 3; adb wait-for-device
adb shell am start -W -n $P/.MainActivity; sleep 8
tap แท็บ; tap การตั้งค่า
for i in 1 2 3 4; do python3 tool/ci/tap.py --see 'ใช้งานร่วมกับ IngUn Text Editor' && break; adb shell input swipe 540 1600 540 1100 500; done
shot 1-settings
# Without the editor the switch leads to where to get it.
tap 'ใช้งานร่วมกับ IngUn Text Editor'; shot 1-missing
tap --see 'ยังไม่ได้ติดตั้ง IngUn Text Editor'; tap ปิด
adb install editor.apk
tap 'ใช้งานร่วมกับ IngUn Text Editor'; shot 1-on
adb shell input keyevent BACK; sleep 2
back; tap ดาวน์โหลด
tap one.txt; shot 2-opened 10
front $E; tap --see one
back; tap เพิ่มเติม; shot 3-menu; tap 'สร้างไฟล์ใน IngUn Text Editor'; shot 3-kinds
tap Python; adb shell input text hello; shot 3-name; tap OK; shot 4-created 10
front $E
adb shell ls -l $D/hello.py
# What is typed there has to reach the file, which needs leave to write to it.
adb shell input tap 540 900; sleep 2; adb shell input text x=1; sleep 1
adb shell input keycombination 113 47; shot 5-saved 4
adb shell cat $D/hello.py | grep x=1 || { shot error; echo "::error::The editor could not save"; exit 1; }
back; shot 6-folder
adb logcat -d -s flutter:V AndroidRuntime:E > shots/log.txt
! grep -E "FATAL|Unhandled Exception|EXCEPTION CAUGHT" shots/log.txt
