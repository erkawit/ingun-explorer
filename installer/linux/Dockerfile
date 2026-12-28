# Where releases for Linux are built: the oldest system they should run on.
FROM ubuntu:20.04
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends \
  clang cmake ninja-build pkg-config libgtk-3-dev git curl ca-certificates unzip xz-utils make g++ file \
  rpm squashfs-tools dpkg-dev desktop-file-utils imagemagick python3 > /dev/null
