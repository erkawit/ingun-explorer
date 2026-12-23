#!/bin/bash
# Sends a file from one emulated phone to another with CloudShare.
set -x
P=com.ingun.explorer
D=/sdcard/Download
A=emulator-5554 B=emulator-5564
mkdir -p shots
end() { for s in $A $B; do adb -s $s logcat -d > shots/log-$s.txt; done; adb -s $B emu kill; exit $1; }
shot() { adb -s $1 exec-out screencap -p > "shots/$2.png"; }
tap() { ANDROID_SERIAL=$1 python3 tool/ci/tap.py "${@:2}" || { shot $A error-a; shot $B error-b; end 1; }; }

AVD="$ANDROID_HOME/cmdline-tools/latest/bin/avdmanager"
echo no | "$AVD" create avd -f -n two -k 'system-images;android-34;google_apis;x86_64' -d pixel_6
"$ANDROID_HOME/emulator/emulator" -avd two -port 5564 -no-window -gpu swiftshader_indirect -noaudio -no-boot-anim -no-snapshot > shots/emulator-two.txt 2>&1 &
adb -s $B wait-for-device
for i in $(seq 90); do [ "$(adb -s $B shell getprop sys.boot_completed | tr -d '\r')" = 1 ] && break; sleep 2; done
for s in $A $B; do
  adb -s $s shell settings put global hide_error_dialogs 1
  adb -s $s shell settings put global transition_animation_scale 0
  adb -s $s install test.apk
  # Two phones are much for the runner, and a home screen that stops answering covers the app.
  adb -s $s shell pm disable-user --user 0 com.google.android.apps.nexuslauncher
  for i in $(seq 30); do adb -s $s shell "mkdir -p $D && touch $D/.ready && rm $D/.ready" && break; sleep 2; done
  adb -s $s shell appops set $P MANAGE_EXTERNAL_STORAGE allow
  for x in POST_NOTIFICATIONS BLUETOOTH_SCAN BLUETOOTH_ADVERTISE BLUETOOTH_CONNECT NEARBY_WIFI_DEVICES; do adb -s $s shell pm grant $P android.permission.$x; done
  adb -s $s shell svc bluetooth enable
  adb -s $s shell ip -4 addr | grep inet
done
adb -s $A shell settings put global device_name Ann
adb -s $B shell settings put global device_name Bob
head -c 3000000 /dev/urandom > photo.bin
adb -s $A push photo.bin $D/
sleep 40
for s in $A $B; do
  adb -s $s shell am start -W -n $P/.MainActivity; sleep 8
  # A tap can get lost while the phone is still busy starting.
  for i in 1 2 3; do ANDROID_SERIAL=$s python3 tool/ci/tap.py More; ANDROID_SERIAL=$s python3 tool/ci/tap.py CloudShare && break; done; sleep 4
done
sleep 15
shot $A 1-ann; shot $B 1-bob
# The Wi-Fi for a PC without Bluetooth. Not every emulator can open one.
tap $A 'without Bluetooth'; sleep 8; shot $A 1-room
adb -s $A shell dumpsys wifip2p | grep -i -m5 'networkName\|DIRECT-' | tee shots/room.txt
ANDROID_SERIAL=$A python3 tool/ci/tap.py Disconnect; sleep 3
tap $A Bob  # nothing is selected yet, so this only explains
adb -s $A shell input keyevent BACK; sleep 1
adb -s $B shell input keyevent BACK; sleep 1
# At rest the app must not work: hundredths of a second in ten seconds.
ticks() { adb -s $1 shell 'cat /proc/$(pidof com.ingun.explorer)/stat' | awk '{print $14 + $15}'; }
sleep 5
for s in $A $B; do t=$(ticks $s); sleep 10; u=$(( $(ticks $s) - t )); echo "At rest $s: $u" | tee -a shots/rest.txt; [ $u -lt 300 ] || end 1; done
tap $A Downloads
tap $A --hold photo.bin
tap $A More; tap $A CloudShare; shot $A 2-choose
tap $A Bob; sleep 4
shot $A 3-ann; shot $B 3-bob
tap $B Accept; sleep 2; shot $A 4-ann
for i in $(seq 12); do
  sleep 5; shot $A 5-ann; shot $B 5-bob
  adb -s $B shell ls $D/photo.bin && break
done
adb -s $B pull $D/photo.bin got.bin && cmp photo.bin got.bin && echo SAME > shots/result.txt && end 0
end 1
