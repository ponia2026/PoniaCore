#!/bin/sh
# Create a Debian 12 sysroot for cross builds. Usage: make-sysroot.sh <arm64|armhf> <dir>
# Needs root, debootstrap, qemu-user-static and debian-archive-keyring on the host.
set -eu
ARCH=${1:?usage: make-sysroot.sh <arm64|armhf> <dir>}
DIR=${2:?usage: make-sysroot.sh <arm64|armhf> <dir>}
[ -e "$DIR/usr/include" ] && { echo "sysroot exists: $DIR"; exit 0; }
debootstrap --arch="$ARCH" --variant=minbase \
    --include=libc6-dev,libstdc++-12-dev,zlib1g-dev,libgcc-12-dev \
    bookworm "$DIR" http://deb.debian.org/debian
