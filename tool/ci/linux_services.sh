#!/bin/bash
# What the Linux app asks of the system, against the real services: drives
# (image files stand in for USB sticks), discs, the trash and the keyring.
# Needs root: linux_services.sh
set -e
command -v udisksctl xorriso gnome-keyring-daemon mkfs.ext4 > /dev/null
if [ ! -S /run/dbus/system_bus_socket ]; then mkdir -p /run/dbus; dbus-daemon --system --fork; fi
dbus-send --system --print-reply --dest=org.freedesktop.UDisks2 /org/freedesktop/UDisks2 org.freedesktop.DBus.Peer.Ping > /dev/null 2>&1 ||
  { /usr/libexec/udisks2/udisksd > /dev/null 2>&1 & sleep 3; }
HOME=$(mktemp -d) dbus-run-session -- bash -c '
  echo -n test | gnome-keyring-daemon --unlock --components=secrets > /dev/null
  HOME=$0 flutter test --run-skipped test/linux_services_test.dart' "$HOME"
