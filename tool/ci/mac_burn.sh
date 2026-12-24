#!/bin/bash
# An image over a whole disk, and the contents of a disc. GitHub has neither a
# USB stick nor a burner.
set -ex
T=$(mktemp -d)
clang -fobjc-arc -fmodules -Wall -Werror -c macos/Runner/Disc.m -o "$T/disc.o"
swiftc -parse-as-library -import-objc-header macos/Runner/Runner-Bridging-Header.h macos/Runner/Burn.swift tool/ci/mac_burn.swift "$T/disc.o" -framework DiscRecording -o "$T/check"
hdiutil create -size 64m -fs MS-DOS -volname STICK -layout MBRSPUD "$T/stick.dmg"
D=$(hdiutil attach "$T/stick.dmg" | awk 'NR == 1 {print $1}'); D=${D#/dev/}
head -c 31457980 /dev/urandom > "$T/image.img"
mkdir -p "$T/รูปภาพ/deep"; head -c 3000000 /dev/zero > "$T/รูปภาพ/deep/ทดสอบ.bin"
hdiutil create -size 300m -fs MS-DOS -volname OTHER -layout MBRSPUD "$T/other.dmg"
E=$(hdiutil attach "$T/other.dmg" | awk 'NR == 1 {print $1}'); E=${E#/dev/}
gunzip -c test/data/windows.iso.gz > "$T/w.iso"
dart run tool/ci/usb_layout.dart "$T/w.iso" "$T/w.map" $((300 << 20)) 40000 25000
"$T/check" "$T/image.img" "$D" "$T/รูปภาพ" "$T/w.iso" "$T/w.map" "$E"
# The app ejected the disk after writing, so the file behind it tells.
RAW=$(hdiutil attach -nomount "$T/stick.dmg" | awk 'NR == 1 {print $1}')
cmp -n 31457980 "$T/image.img" "$RAW"
hdiutil detach "$RAW"
# macOS reads the other one by itself.
hdiutil attach "$T/other.dmg"
V=/Volumes/CCCOMA_X64F
ls "$V/sources"
test "$(cat "$V/EFI/Boot/bootx64.efi")" = loader
test -f "$V/sources/install3.swm"
test "$(cat "$V/sources/Long folder name/ไฟล์ ทดสอบ.txt")" = thai
diskutil verifyVolume "$V"
hdiutil detach "$V"
