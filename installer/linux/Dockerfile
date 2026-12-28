# Where releases for Linux are built. Programs run on the glibc they were linked
# with or a newer one, so they are linked with an old system's, in /old. The
# tools are newer, because Flutter's own ones for ARM no longer run on that.
FROM ubuntu:20.04 AS old
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends libgtk-3-dev g++ > /dev/null

FROM ubuntu:22.04
RUN apt-get update -q && DEBIAN_FRONTEND=noninteractive apt-get install -yq --no-install-recommends \
  clang lld cmake ninja-build pkg-config libglib2.0-dev-bin git curl ca-certificates unzip xz-utils make binutils file \
  rpm squashfs-tools dpkg-dev desktop-file-utils imagemagick python3 > /dev/null
COPY --from=old / /old
# Links such as libpthread.so -> /lib/... would lead to the new system.
RUN find /old/usr/lib -type l -lname '/*' | while read -r l; do ln -sfn "/old$(readlink "$l")" "$l"; done
RUN mkdir -p /opt/old && for c in clang:clang clang++:clang++ gcc:clang g++:clang++; do \
    printf '#!/bin/sh\nexec /usr/bin/%s --sysroot=/old "$@"\n' "${c#*:}" > "/opt/old/${c%%:*}"; done && chmod +x /opt/old/*
ENV PKG_CONFIG_SYSROOT_DIR=/old
RUN printf '#!/bin/sh\nt=$(uname -m)-linux-gnu\nPKG_CONFIG_LIBDIR=/old/usr/lib/$t/pkgconfig:/old/usr/share/pkgconfig exec /usr/bin/pkg-config "$@"\n' > /opt/old/pkg-config && chmod +x /opt/old/pkg-config
