#!/bin/bash
# Uses the app on a running emulator the way a person would, in Thai, and
# saves pictures of it.
set -ex
P=com.ingun.explorer
D=/sdcard/Download
mkdir -p shots
shot() { sleep "${2:-2}"; adb exec-out screencap -p > "shots/$1.png"; }
alive() { adb shell pidof $P; }
tap() { python3 tool/ci/tap.py "$@" || { shot error; adb logcat -d > shots/full-log.txt; exit 1; }; }
has() { adb shell ls "$D" | grep -qxF "$1"; }
# The runner is slow, and "Launcher isn't responding" would cover the app.
adb shell settings put global hide_error_dialogs 1
adb install test.apk; cp test.apk IngUn-Explorer.apk
# Shared storage appears a while after the system says it has started.
for i in $(seq 30); do adb shell "mkdir -p $D && touch $D/.ready && rm $D/.ready" && break; sleep 2; done
for i in 1 2 3; do head -c $((i * 200000)) /dev/urandom > "Report $i.pdf"; adb push "Report $i.pdf" $D/; done
adb push assets/icon.png $D/cover.png
adb push README.md $D/notes.md
for e in pdf docx; do adb push test/data/a.$e $D/sample.$e; done
adb shell mkdir $D/Box
adb shell cmd locale set-app-locales $P --locales th
adb shell am start -W -n $P/.MainActivity; shot 1-permission 6
adb shell pm grant $P android.permission.POST_NOTIFICATIONS
adb shell appops set $P MANAGE_EXTERNAL_STORAGE allow
adb shell am force-stop $P
# Where the app asks for new versions; "off" keeps questions out of the way.
updates() {
  adb root; sleep 3; adb wait-for-device
  adb shell am force-stop $P
  adb shell "D=/data/data/$P/files; mkdir -p \$D/updates; echo '$1' > \$D/updates/state.json; chown -R \$(stat -c %u:%g \$D) \$D/updates; restorecon -R \$D"
  # The connection can still drop once after the restart as root.
  adb unroot || { sleep 3; adb wait-for-device; adb unroot; }
  sleep 3; adb wait-for-device
}
updates '{"auto":false,"source":"off"}'
adb shell am start -W -n $P/.MainActivity; shot 2-home 8
tap ดาวน์โหลด; shot 3-files
# One type of file only, and back to all.
tap ทั้งหมด; shot 3-type-menu; tap PDF; shot 3-type-pdf
tap --see 'Report 1.pdf'; ! python3 tool/ci/tap.py --see cover.png 2> /dev/null
tap PDF; tap ทั้งหมด; tap --see cover.png
tap --hold 'Report 1.pdf'; shot 4-selected
tap คัดลอก; tap วาง; sleep 3
has 'Report 1 (2).pdf'
shot 5-pasted
tap เพิ่มเติม; tap เลิกทำ; sleep 3
! has 'Report 1 (2).pdf'
has 'Report 1.pdf'
# Packing a file, and passing it on to another app.
tap --hold 'Report 1.pdf'; tap แชร์; shot 5-share
tap บีบอัด; sleep 6
has 'Report 1.zip'
tap แชร์; tap แอพอื่น; shot 5-share-apps 4
adb shell dumpsys activity activities | grep -m1 -iE 'topResumedActivity.*(chooser|resolver)'
adb shell input keyevent BACK; sleep 1
# Unpacking it again, without another app: a tap shows what is inside.
# It is still selected from before, and a tap would only change that.
tap ยกเลิก; tap 'Report 1.zip'; tap --see 'แตกไฟล์ Report 1.zip'; shot 15-unpack
tap --last แตกไฟล์; sleep 3
has 'Report 1 (2).pdf'
adb shell rm "'$D/Report 1.zip'" "'$D/Report 1 (2).pdf'"; sleep 3
# Names in the old Thai code page, and a RAR with a password.
python3 tool/ci/old_zip.py old.zip
adb push old.zip $D/old.zip; adb push test/data/archives/rar5-psw.rar $D/secret.rar; sleep 3
tap old.zip; tap --see 'รายงาน/รายงาน1.txt'; shot 15-unpack-thai; tap --last แตกไฟล์; sleep 3
adb shell ls $D/รายงาน | grep -qxF 'รายงาน1.txt'
tap secret.rar; adb shell input text wrong; adb shell input keyevent ENTER; sleep 4
tap --see 'รหัสผ่านไม่ถูกต้อง'; shot 15-unpack-password
for i in 1 2 3 4 5; do adb shell input keyevent DEL; done
adb shell input text password; adb shell input keyevent ENTER; sleep 4
adb shell ls $D/secret | grep -qxF stest1.txt
shot 15-unpacked
tap --end old.zip; tap --see 'แตกไฟล์'; shot 15-unpack-menu; adb shell input keyevent BACK; sleep 1; tap ยกเลิก
! adb shell "ls -a $D" | grep ingunpart
adb shell rm -r $D/old.zip $D/secret.rar $D/secret $D/รายงาน; sleep 3
# An unselected file dragged onto a folder.
tap --drag 'Report 2.pdf' Box; tap ย้ายมาที่นี่; sleep 2
adb shell ls $D/Box | grep -qxF 'Report 2.pdf'
! has 'Report 2.pdf'
# A folder dragged to the left edge, where the sidebar opens to pin it.
tap --pin Box; adb pull /sdcard/pin.png shots/14-pin-drag.png; adb shell rm /sdcard/pin.png
tap --see 'เลิกปักหมุด'; shot 14-pinned
adb shell ls $D | grep -qxF Box
tap Box; tap --see 'Report 2.pdf'; adb shell input keyevent BACK; sleep 2
for e in pdf docx; do tap --hold sample.$e; tap ดูด่วน; shot 11-$e 5; adb shell input keyevent BACK; sleep 1; tap ยกเลิก; done
# A file's menu starts with the app that opens it; another can be chosen for good.
tap --end cover.png; tap --see 'เปิดด้วยโปรแกรมอื่น'; shot 13-open-menu
tap 'เปิดด้วยโปรแกรมอื่น'; shot 13-open-chooser
tap 'แสดงแอพทั้งหมด'; shot 13-open-all 4
tap 'ใช้กับ .png ทุกครั้ง'; shot 13-opened 5
! adb shell dumpsys activity activities | grep -m1 topResumedActivity | grep $P
adb shell am start -n $P/.MainActivity --activity-reorder-to-front; sleep 2
tap --end cover.png; tap --see 'เปิดด้วย '; shot 13-open-again; adb shell input keyevent BACK; sleep 1; tap ยกเลิก
# An APK goes to Android's installer: first it asks for leave, then it installs.
bash tool/ci/sample_apk.sh sample.apk
adb push sample.apk $D/sample.apk; sleep 3
tap sample.apk; shot 13-apk-ask 5
adb shell dumpsys activity activities | grep -m1 topResumedActivity | grep -i packageinstaller
adb shell input keyevent BACK; sleep 2
adb shell appops set $P REQUEST_INSTALL_PACKAGES allow
adb shell am start -W -n $P/.MainActivity; sleep 4
tap sample.apk; shot 13-apk-install 5
tap Install; sleep 10; shot 13-apk-done
adb shell pm path com.ingun.sample
adb shell input keyevent BACK; sleep 2
adb shell "rm $D/sample.apk"; adb shell am start -W -n $P/.MainActivity; sleep 4
# To the trash and back, then for good.
tap --hold 'Report 3.pdf'; tap ลบ; shot 14-delete-menu; tap ย้ายไปถังขยะ; shot 14-delete-trash; tap ย้ายไปถังขยะ; sleep 2
! has 'Report 3.pdf'
tap เพิ่มเติม; tap เลิกทำ; sleep 3
has 'Report 3.pdf'
tap --hold 'Report 3.pdf'; tap ลบ; tap ลบถาวร; shot 14-delete-forever 6
has 'Report 3.pdf'
tap ตรวจสอบแล้ว; shot 14-delete-ready
# The tick's own text says the same words as the button below it.
tap --last ลบถาวร; sleep 2
! has 'Report 3.pdf'
tap สองแผง; shot 6-two-panes
adb shell cmd uimode night yes; shot 7-dark 3
adb shell cmd uimode night no; sleep 2
tap ค้นหา; adb shell input text cover; shot 8-search 3
adb shell input keyevent BACK; adb shell input keyevent BACK; sleep 2
adb shell am start -n $P/.MainActivity
tap เพิ่มเติม; tap 'โอนผ่าน IP'; shot 9-ip-transfer
adb shell input keyevent BACK; sleep 1
# The scan starts from the keyboard: its button shares a word with the title.
tap เพิ่มเติม; tap 'สแกนเครือข่าย'; shot 9-scan-ready
tap 10.0.2.1-254; adb shell input keyevent ENTER; shot 9-scan 25; tap --see 'พบ '
adb shell input keyevent BACK; sleep 1
# Folders and the downloads that other apps ask for: offered from the start, until the settings switch it off.
FOLDER="-a android.intent.action.VIEW -d content://com.android.externalstorage.documents/document/primary%3ADownload%2FBox -t vnd.android.document/directory"
DOWNLOADS="-a android.intent.action.VIEW_DOWNLOADS"
offered() { adb shell "cmd package query-activities --brief $1" | tee /dev/stderr | grep -q "$P/.OpenFolder"; }
offered "$FOLDER"; offered "$DOWNLOADS"
adb shell input keyevent HOME; sleep 1
adb shell "am start $DOWNLOADS"; shot 12-downloads-chooser 4
adb shell input keyevent BACK; adb shell input keyevent HOME; sleep 1
adb shell "am start -W -p $P $FOLDER"; sleep 4; shot 12-default-folder; tap --see 'Report 2.pdf'
adb shell input keyevent HOME; sleep 1
adb shell "am start -W -p $P $DOWNLOADS"; sleep 4; shot 12-downloads; tap --see notes.md
tap เพิ่มเติม; tap ตั้งค่า; adb shell input swipe 540 1700 540 700 300; sleep 2
tap 'ใช้ IngUn Explorer เปิด'; shot 12-default-off
if offered "$FOLDER" || offered "$DOWNLOADS"; then exit 1; fi
tap 'ใช้ IngUn Explorer เปิด'; shot 12-default
offered "$FOLDER"; offered "$DOWNLOADS"
adb shell input keyevent BACK; sleep 1
# A pretend memory card: the button beside it leads to the system's own page.
adb shell sm set-virtual-disk true; sleep 5
adb shell sm partition "$(adb shell sm list-disks | tr -d '\r' | head -1)" public; sleep 8
adb shell sm list-volumes
# The picture opened above still covers the app, in the app's own task.
adb shell am start -W --activity-clear-task -n $P/.MainActivity; sleep 8
tap แท็บ; shot 14-drives
tap 'นำไดรฟ์ออก (Eject)'; shot 14-eject-ask
tap เปิดการตั้งค่า; shot 14-eject-settings 5
adb shell dumpsys activity activities | grep -m1 topResumedActivity | grep -i settings
adb shell input keyevent BACK; sleep 3
tap --see 'นำไดรฟ์ออก (Eject)'
adb shell sm set-virtual-disk false; sleep 6; shot 14-drive-gone
! python3 tool/ci/tap.py --see 'นำไดรฟ์ออก (Eject)'
# The app updates itself: "Later" at first, then "Install now" when it opens again.
python3 tool/ci/releases.py 8123 IngUn-Explorer.apk & SERVER=$!
installed() { adb shell dumpsys package $P | grep -m1 lastUpdateTime; }
updates '{"source":"http://10.0.2.2:8123"}'; OLD=$(installed)
adb shell am start -W -n $P/.MainActivity; sleep 8
tap --see 'มีเวอร์ชันใหม่ 9.9.9'; tap --see 'อีกบรรทัดหนึ่ง'; shot 15-update-found
tap 'อัปเดตเลย'; shot 15-update-downloading 1
sleep 15; tap --see 'พร้อมติดตั้งแล้ว'; shot 15-update-ready
tap --last ภายหลัง
adb shell am force-stop $P; adb shell am start -W -n $P/.MainActivity; sleep 8
tap --see 'พร้อมติดตั้งแล้ว'; shot 15-update-asks-again
tap --last ติดตั้งทันที; shot 15-update-android 5
tap Update; sleep 15; shot 15-update-done
[ "$(installed)" != "$OLD" ]
tap Open; sleep 6; tap --see 9.9.9; shot 15-update-opened
kill $SERVER
updates '{"auto":false,"source":"off"}'
adb shell am start -W -n $P/.MainActivity; sleep 8
adb shell input keyevent HOME; sleep 2; adb shell input swipe 540 1900 540 500 300; shot 10-launcher 3
alive
# Everything the app logged, to catch errors the pictures do not show.
adb logcat -d -s flutter:V AndroidRuntime:E > shots/log.txt
! grep -E "FATAL|Unhandled Exception|EXCEPTION CAUGHT" shots/log.txt
