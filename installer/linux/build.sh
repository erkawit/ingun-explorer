#!/bin/bash
# Makes the files people download for Linux, from what `flutter build linux
# --release` left: an AppImage, a .deb, an .rpm and a .tar.gz in dist/.
#
# Programs run on the glibc they were built with or a newer one, so releases are
# built for an old system: see installer/linux/in_container.sh.
set -euo pipefail
cd "$(dirname "$0")/../.."
HERE=installer/linux ID=com.ingun.explorer
ARCH=$(uname -m)
case "$ARCH" in
  x86_64) FLUTTER_ARCH=x64 DEB=amd64 RUNTIME=2fca8b443c92510f1483a883f60061ad09b46b978b2631c807cd873a47ec260d ;;
  aarch64) FLUTTER_ARCH=arm64 DEB=arm64 RUNTIME=00cbdfcf917cc6c0ff6d3347d59e0ca1f7f45a6df1a428a0d6d8a78664d87444 ;;
  *) echo "No build for $ARCH" >&2; exit 1 ;;
esac
VERSION=$(sed -nE 's/^version: ([0-9.]+).*/\1/p' pubspec.yaml)
OUT=$PWD/dist
W=$(mktemp -d)
trap 'rm -rf "$W"' EXIT
mkdir -p "$OUT"
umask 022

# ---- the app itself
APP=$W/ingun-explorer
cp -r "build/linux/$FLUTTER_ARCH/release/bundle" "$APP"
# A part of the Android version that Flutter puts here as well.
rm -f "$APP/lib/libdartjni.so"
bash tool/build_7zip.sh host build/7zip-linux
install -m 755 build/7zip-linux/7zz "$APP/7zz"
strip "$APP/7zz" "$APP/ingun-explorer"
install -m 644 assets/7zip.LICENSE "$APP/7zip.LICENSE"
find "$APP" -type f -name '*.so' -exec chmod 644 {} +
tar -czf "$OUT/IngUn-Explorer-$ARCH.tar.gz" -C "$W" --owner=0 --group=0 ingun-explorer

# ---- .AppImage: a small program that opens the picture of a folder behind it
D=$W/AppDir
mkdir -p "$D"
cp -r "$APP" "$D/app"
install -m 755 $HERE/AppRun "$D/AppRun"
install -m 644 $HERE/$ID.desktop "$D/$ID.desktop"
install -m 644 assets/icon.png "$D/$ID.png"
ln -s $ID.png "$D/.DirIcon"
curl -fsSL --retry 3 -o "$W/runtime" "https://github.com/AppImage/type2-runtime/releases/download/20251108/runtime-$ARCH"
echo "$RUNTIME  $W/runtime" | sha256sum -c --quiet
mksquashfs "$D" "$W/image" -root-owned -noappend -comp gzip -quiet -no-progress > /dev/null
cat "$W/runtime" "$W/image" > "$OUT/IngUn-Explorer-$ARCH.AppImage"
chmod 755 "$OUT/IngUn-Explorer-$ARCH.AppImage"

# ---- what both kinds of packages install
R=$W/root
mkdir -p "$R/usr/lib" "$R/usr/bin" "$R/usr/share/doc/ingun-explorer"
cp -r "$APP" "$R/usr/lib/ingun-explorer"
install -m 755 $HERE/install-update "$R/usr/lib/ingun-explorer/install-update"
ln -s ../lib/ingun-explorer/ingun-explorer "$R/usr/bin/ingun-explorer"
install -Dm 644 $HERE/$ID.desktop "$R/usr/share/applications/$ID.desktop"
install -Dm 644 $HERE/$ID.metainfo.xml "$R/usr/share/metainfo/$ID.metainfo.xml"
install -Dm 644 $HERE/$ID.policy "$R/usr/share/polkit-1/actions/$ID.policy"
for s in 16 24 32 48 64 128 256 512; do
  mkdir -p "$R/usr/share/icons/hicolor/${s}x$s/apps"
  convert assets/icon.png -resize ${s}x$s "$R/usr/share/icons/hicolor/${s}x$s/apps/$ID.png"
done
ABOUT="File manager with two panes, fast search and transfers"

# ---- .deb
P=$W/deb
cp -r "$R" "$P"
echo deb > "$P/usr/lib/ingun-explorer/package"
mkdir "$P/DEBIAN"
cat > "$P/DEBIAN/control" <<EOF
Package: ingun-explorer
Version: $VERSION
Architecture: $DEB
Maintainer: IngUn <erkawit@users.noreply.github.com>
Homepage: https://github.com/erkawit/ingun-explorer
Section: utils
Priority: optional
Installed-Size: $(du -sk "$P/usr" | cut -f1)
Depends: libc6 (>= 2.28), libstdc++6, libgtk-3-0 (>= 3.24) | libgtk-3-0t64, libegl1, libgles2
Recommends: udisks2, poppler-utils, xdg-utils, pkexec | policykit-1
Suggests: xorriso, network-manager, bluez, gnome-keyring
Description: $ABOUT
 Works with local drives, SMB, FTP and FTPS servers, and sends files directly
 to other devices nearby.
EOF
dpkg-deb --root-owner-group -Zxz --build "$P" "$OUT/IngUn-Explorer-$ARCH.deb" > /dev/null

# ---- .rpm
echo rpm > "$R/usr/lib/ingun-explorer/package"
cat > "$W/app.spec" <<EOF
Name: ingun-explorer
Version: $VERSION
Release: 1
Summary: $ABOUT
License: LicenseRef-Proprietary
URL: https://github.com/erkawit/ingun-explorer
AutoReqProv: no
# By what they hold, since every distribution names its packages differently.
Requires: libgtk-3.so.0()(64bit)
Requires: libstdc++.so.6()(64bit)
# Only looked for once it draws.
Requires: libEGL.so.1()(64bit)
Requires: libGLESv2.so.2()(64bit)
Recommends: udisks2
Recommends: /usr/bin/pdftoppm
Recommends: /usr/bin/xdg-email
Recommends: /usr/bin/pkexec
Suggests: /usr/bin/xorriso
%description
Works with local drives, SMB, FTP and FTPS servers, and sends files directly
to other devices nearby.
%install
cp -a "$R/." "%{buildroot}/"
%files
%defattr(-,root,root)
/usr/bin/ingun-explorer
/usr/lib/ingun-explorer
/usr/share/applications/$ID.desktop
/usr/share/metainfo/$ID.metainfo.xml
/usr/share/polkit-1/actions/$ID.policy
/usr/share/icons/hicolor/*/apps/$ID.png
EOF
rpmbuild -bb --quiet --target "$ARCH" --define "_topdir $W/rpm" --define "_binary_payload w6.xzdio" --define "_build_id_links none" \
  --define "__os_install_post %{nil}" --define "debug_package %{nil}" "$W/app.spec"
cp "$W"/rpm/RPMS/*/*.rpm "$OUT/IngUn-Explorer-$ARCH.rpm"
ls -l "$OUT"
