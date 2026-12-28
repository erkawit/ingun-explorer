#!/bin/bash
# Updates an older copy of each kind to the ones in dist/. Installs the .deb.
set -e
A=$(uname -m) W=$(mktemp -d)
D=dist/IngUn-Explorer-$A
fail() { echo "::error::$1"; exit 1; }
SUDO=$([ "$(id -u)" = 0 ] || echo sudo)

# Copies that can be told from the new ones.
mkdir "$W/image"; cp "$D.AppImage" "$W/image/"; echo old >> "$W/image/$(basename "$D").AppImage"
bash tool/ci/linux_update.sh AppImage "$W/image/$(basename "$D").AppImage" "$D.AppImage"
cmp "$W/image/$(basename "$D").AppImage" "$D.AppImage" || fail "The AppImage is still the old one"

tar xzf "$D.tar.gz" -C "$W"; echo old > "$W/ingun-explorer/old"
bash tool/ci/linux_update.sh folder "$W/ingun-explorer/ingun-explorer" "$D.tar.gz"
[ ! -e "$W/ingun-explorer/old" ] || fail "The folder is still the old one"

dpkg-deb -R "$D.deb" "$W/deb"; sed -i 's/^Version:.*/Version: 0.0.1/' "$W/deb/DEBIAN/control"; echo old > "$W/deb/usr/lib/ingun-explorer/old"
dpkg-deb --root-owner-group -Zgzip -b "$W/deb" "$W/old.deb" > /dev/null; $SUDO dpkg -i "$W/old.deb"
bash tool/ci/linux_update.sh package /usr/bin/ingun-explorer "$D.deb"
[ ! -e /usr/lib/ingun-explorer/old ] || fail "The package is still the old one"
echo "OK all"
