#!/bin/bash
# Builds 7-Zip, which unpacks archives in the Android and Linux apps, from its source.
#
#   tool/build_7zip.sh android OUT_DIR   (needs ANDROID_NDK; makes OUT_DIR/<abi>/lib7zz.so)
#   tool/build_7zip.sh host OUT_DIR      (makes OUT_DIR/7zz, for Linux and the tests)
#
# It is a program, not a library. Android only unpacks and runs files that are
# named like libraries, hence lib7zz.so.
set -euo pipefail
VERSION=26.06
COMMIT=d3296e39e1f1f92c7b41c0c3848e65640428d42d
WHAT=$1
mkdir -p "$2"
OUT=$(cd "$2" && pwd)
HERE=$(cd "$(dirname "$0")" && pwd)
STAMP="$OUT/7zip-$(cat "$HERE/build_7zip.sh" "$HERE/7zip.patch" | cksum | cut -d' ' -f1)-$WHAT"
[ -f "$STAMP" ] && exit 0

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT
git -c advice.detachedHead=false clone -q --depth 1 -b "$VERSION" https://github.com/ip7z/7zip "$WORK/7zip"
[ "$(git -C "$WORK/7zip" rev-parse HEAD)" = "$COMMIT" ] || { echo "7-Zip $VERSION is not the source that was reviewed" >&2; exit 1; }
git -C "$WORK/7zip" apply "$HERE/7zip.patch"
cd "$WORK/7zip/CPP/7zip/Bundles/Alone2"
JOBS=$(getconf _NPROCESSORS_ONLN)

build() { # name, then make variables
  local o=$1; shift
  # Warnings of a newer compiler must not stop the build.
  make -s -j"$JOBS" -f makefile.gcc O="$o" CFLAGS_WARN_WALL="-Wall -Wextra" CFLAGS_WARN= "$@" >&2
}

if [ "$WHAT" = host ]; then
  build b/host
  cp b/host/7zz "$OUT/7zz"
else
  BIN=$(echo "$ANDROID_NDK"/toolchains/llvm/prebuilt/*/bin)
  for t in arm64-v8a:aarch64-linux-android armeabi-v7a:armv7a-linux-androideabi x86_64:x86_64-linux-android; do
    abi=${t%%:*}
    asm=(); [ "$abi" = arm64-v8a ] && asm=(IS_ARM64=1 USE_ASM=1 ASM_FLAGS=-Wno-unused-macros)
    # Android has pthread and dl in libc. 16 KB pages are what new phones use.
    build "b/$abi" CC="$BIN/${t#*:}24-clang" CXX="$BIN/${t#*:}24-clang++" LIB2="-static-libstdc++" \
      LDFLAGS_STATIC="-DNDEBUG -Wl,-z,max-page-size=16384 -fPIE -pie" MY_ARCH=-fPIE "${asm[@]}"
    mkdir -p "$OUT/$abi"
    "$BIN/llvm-strip" -o "$OUT/$abi/lib7zz.so" "b/$abi/7zz"
  done
fi
rm -f "$OUT"/7zip-*-"$WHAT"
touch "$STAMP"
