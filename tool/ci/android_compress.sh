#!/bin/bash
# Hands files from the menu to IngUn Compress on a running emulator.
set -ex
P=com.ingun.explorer
D=/sdcard/Download
mkdir -p shots
shot() { sleep "${2:-2}"; adb exec-out screencap -p > "shots/$1.png"; }
tap() { python3 tool/ci/tap.py "$@" || { shot error; adb logcat -d > shots/full-log.txt; exit 1; }; }
front() { adb shell dumpsys activity activities | grep -m1 topResumedActivity | grep "$1"; }
back() { adb shell am start -n $P/.MainActivity --activity-reorder-to-front; sleep 3; }
adb shell settings put global hide_error_dialogs 1
adb install test.apk
for i in $(seq 30); do adb shell "mkdir -p $D && touch $D/.ready && rm $D/.ready" && break; sleep 2; done
echo one > one.txt; echo two > two.txt; zip -q pack.zip one.txt two.txt
adb push one.txt two.txt pack.zip $D/
adb shell mkdir $D/Box
adb shell cmd locale set-app-locales $P --locales th
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell appops set $P MANAGE_EXTERNAL_STORAGE allow
adb root; sleep 3; adb wait-for-device
adb shell "D=/data/data/$P/files; mkdir -p \$D/updates; echo '{\"auto\":false,\"source\":\"off\"}' > \$D/updates/state.json; chown -R \$(stat -c %u:%g \$D) \$D; restorecon -R \$D"
adb unroot; sleep 3; adb wait-for-device
adb shell am start -W -n $P/.MainActivity; sleep 8
tap ดาวน์โหลด
tap --end one.txt; tap 'IngUn Compress'; shot 1-choices; tap 'บีบอัดไฟล์…'; shot 1-missing
tap --see 'ยังไม่ได้ติดตั้ง IngUn Compress'; tap ปิด
adb install other/test.apk
tap --end one.txt; tap 'IngUn Compress'; tap 'บีบอัดไฟล์…'; shot 2-compress 8
front com.ingun.compress; tap --see one.txt
back; tap --end pack.zip; tap 'IngUn Compress'; shot 3-choices; tap 'แตกไฟล์…'; shot 3-extract 8
front com.ingun.compress; tap --see pack.zip; tap --see two.txt
# A folder cannot be handed over.
back; tap --end Box; tap --see บีบอัด; shot 4-folder
! python3 tool/ci/tap.py --see 'IngUn Compress'
adb logcat -d -s flutter:V AndroidRuntime:E > shots/log.txt
! grep -E "FATAL|Unhandled Exception|EXCEPTION CAUGHT" shots/log.txt
