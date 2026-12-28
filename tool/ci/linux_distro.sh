#!/bin/bash
# Installs a download on another distribution and starts the app there:
#   linux_distro.sh IMAGE FILE    (with Docker, from the folder of the code)
set -e
if [ -z "$INSIDE" ]; then
  exec docker run --rm --shm-size 512m ${DOCKER_ARGS:-} -e INSIDE=1 -v "$PWD:/w" -w /w "$1" bash tool/ci/linux_distro.sh "$@"
fi
FILE=$2
. /etc/os-release; echo "== $PRETTY_NAME, $(ldd --version 2>&1 | head -1)"
# The screen, and what stands in for its graphics card.
if command -v apt-get > /dev/null; then
  export DEBIAN_FRONTEND=noninteractive; apt-get update -q > /dev/null
  apt-get install -yq xvfb xauth dbus libgl1-mesa-dri procps > /dev/null
  GTK=$(apt-cache show libgtk-3-0t64 > /dev/null 2>&1 && echo libgtk-3-0t64 || echo libgtk-3-0)' libegl1 libgles2'
  INSTALL="apt-get install -yq"
elif command -v dnf > /dev/null; then
  dnf install -yq xorg-x11-server-Xvfb xorg-x11-xauth dbus-daemon mesa-dri-drivers procps-ng which > /dev/null; GTK='gtk3 libglvnd-egl libglvnd-gles'; INSTALL="dnf install -yq --nogpgcheck"
elif command -v zypper > /dev/null; then
  # Leap has not split D-Bus into packages.
  zypper -nq install dbus-1-daemon > /dev/null 2>&1 || zypper -nq install /usr/bin/dbus-run-session > /dev/null
  zypper -nq install xvfb-run xorg-x11-server-Xvfb xauth Mesa-dri procps gawk findutils > /dev/null; GTK='libgtk-3-0 libEGL1 libGLESv2-2'; INSTALL="zypper -nq --no-gpg-checks install --allow-unsigned-rpm"
elif command -v pacman > /dev/null; then
  pacman -Syu --noconfirm --quiet xorg-server-xvfb xorg-xauth dbus mesa procps-ng which > /dev/null; GTK=gtk3; INSTALL="pacman -S --noconfirm --quiet"
fi
case $FILE in
  *.deb | *.rpm)
    $INSTALL "./$FILE" > /dev/null
    APP=/usr/bin/ingun-explorer
    # The way an update is installed, short of asking for the password.
    /usr/lib/ingun-explorer/install-update "$FILE" "$(sha256sum "$FILE" | cut -d' ' -f1)" > /dev/null
    ! /usr/lib/ingun-explorer/install-update "$FILE" "$(printf 0%.0s $(seq 64))" 2> /dev/null || { echo "A wrong file was installed"; exit 1; }
    BIN=/usr/lib/ingun-explorer ;;
  *)
    $INSTALL $GTK > /dev/null   # Any desktop has these.
    mkdir /tmp/app; cp "$FILE" /tmp/app/; cd /tmp/app
    # Containers can't mount the image, so it unpacks itself instead.
    ./"$(basename "$FILE")" --appimage-extract > /dev/null; cd /w
    export APPIMAGE_EXTRACT_AND_RUN=1
    APP=/tmp/app/$(basename "$FILE") BIN=/tmp/app/squashfs-root/app ;;
esac
for f in "$BIN/ingun-explorer" "$BIN"/lib/*.so "$BIN/7zz"; do ! ldd "$f" 2>&1 | grep "not found" || { echo "$f misses a library"; exit 1; }; done
export HOME=$(mktemp -d) INGUN_UPDATES=off APP; mkdir "$HOME/Demo"
xvfb-run -a -s "-screen 0 1280x800x24" dbus-run-session -- bash -c '
  "$APP" "$HOME/Demo" > /tmp/log.txt 2>&1 & sleep 12
  pgrep -f "[/]ingun-explorer .*Demo" > /dev/null || { cat /tmp/log.txt; echo "The app closed"; exit 1; }
  pkill -f "[/]ingun-explorer .*Demo"; sleep 1'
! grep -E "Unhandled Exception|EXCEPTION CAUGHT|Fatal" /tmp/log.txt || exit 1
grep -q "rendering backend" /tmp/log.txt || { cat /tmp/log.txt; echo "Nothing was drawn"; exit 1; }
find "$HOME" -name ingun.json | grep -q . || { find "$HOME"; echo "The app did not get as far as its settings"; exit 1; }
echo "OK $PRETTY_NAME, $FILE"
