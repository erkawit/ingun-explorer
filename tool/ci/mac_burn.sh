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
"$T/check" "$T/image.img" "$D" "$T/รูปภาพ"
# The app ejected the disk after writing, so the file behind it tells.
RAW=$(hdiutil attach -nomount "$T/stick.dmg" | awk 'NR == 1 {print $1}')
cmp -n 31457980 "$T/image.img" "$RAW"
hdiutil detach "$RAW"
