#!/bin/bash
# Builds the app and its downloads (dist/) on an old system, with Docker, so that
# they run on every distribution since 2020:
#   in_container.sh [what to add to `flutter build linux --release`]
# DOCKER_ARGS is passed on to `docker run`.
set -euo pipefail
cd "$(dirname "$0")/../.."
FLUTTER=$(dirname "$(dirname "$(readlink -f "$(command -v flutter)")")")
docker image inspect ingun-build > /dev/null 2>&1 || docker build -q -t ingun-build - < installer/linux/Dockerfile
# At the same paths as outside, which the packages that Dart fetched are noted with.
docker run --rm ${DOCKER_ARGS:-} -v "$PWD:$PWD" -w "$PWD" -v "$FLUTTER:$FLUTTER" \
  -v "${PUB_CACHE:-$HOME/.pub-cache}:/root/.pub-cache" -e "PATH=$FLUTTER/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
  -e "OWNER=$(id -u):$(id -g)" ingun-build bash -euo pipefail -c '
    git config --global --add safe.directory "*"
    trap "chown -R $OWNER . \"\$(dirname \"\$(dirname \"\$(command -v flutter)\")\")\" /root/.pub-cache" EXIT
    flutter config --enable-linux-desktop > /dev/null
    # Whatever another system built here does not fit this one.
    rm -rf build/linux build/7zip-linux
    flutter pub get
    flutter build linux --release "$@"
    bash installer/linux/build.sh' build "$@"
