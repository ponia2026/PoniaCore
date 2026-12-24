#!/bin/sh
# Build the mamearcade core for one target. Usage: build.sh <target>
# Targets: linux-x86_64 (native), linux-arm64 and linux-armhf (cross-compiled against a Debian 12 sysroot).
# The source is a pinned tarball, not a git checkout. The upstream makefile is called directly: the build first
# compiles its own helper tools with the host compiler (CROSS_BUILD=1), then the core with the target compiler.
HERE=$(cd "$(dirname "$0")" && pwd)
. "$HERE/../../scripts/common.sh"
. "$HERE/recipe.env"

TARGET=${1:?usage: build.sh <target>}
check_target "$TARGET"

SRC=$WORK_DIR/$CORE
fetch_tarball "$UPSTREAM_URL" "$UPSTREAM_REV" "$SRC"
apply_patches_plain "$SRC" "$HERE"/patches/*.patch

# The filter path is resolved relative to the source tree.
cp "$HERE/$DRIVER_FILTER" "$SRC/src/mame/$DRIVER_FILTER"

# Size-oriented options shared by all targets.
COMMON="OSD=retro CONFIG=libretro TARGET=mame SUBTARGET=arcade SOURCEFILTER=src/mame/$DRIVER_FILTER \
    NO_USE_MIDI=1 NO_USE_PORTAUDIO=1 REGENIE=1 NOWERROR=1 OPTIMIZE=s SYMBOLS=0 TARGETOS=linux"
GC="-ffunction-sections -fdata-sections"
LDGC="-Wl,--gc-sections -Wl,--as-needed"

case "$TARGET" in
    linux-x86_64)
        STRIP=strip
        PLAT="PTR64=1 PLATFORM=x86 ARCHOPTS=\"$GC\" LDOPTS=\"$LDGC\""
        ;;
    linux-arm64|linux-armhf)
        setup_cross "$TARGET"
        STRIP=$CROSS_STRIP
        # No dynamic recompiler on ARM: the portable C backend is used.
        if [ "$TARGET" = linux-arm64 ]; then PTR64=1; PLATFORM=arm64; else PTR64=0; PLATFORM=arm; fi
        PLAT="PTR64=$PTR64 PLATFORM=$PLATFORM ARCHITECTURE= NOASM=1 FORCE_DRC_C_BACKEND=1 CROSS_BUILD=1 \
            OVERRIDE_CC=$CROSS_CC OVERRIDE_CXX=$CROSS_CXX OVERRIDE_LD=$CROSS_CXX OVERRIDE_AR=${TRIPLE}-ar \
            ARCHOPTS=\"$CROSS_CPU $CROSS_INC $GC\" LDOPTS=\"$CROSS_LIB $LDGC\""
        ;;
esac

# KEEP_BUILD=1 reuses the object files of the last run.
[ "${KEEP_BUILD:-0}" = 1 ] || make -C "$SRC" -f makefile clean >/dev/null 2>&1 || true
eval make -C "$SRC" -f makefile -j"$(nproc)" $COMMON $PLAT

# The makefile names the library after the subtarget (arcade_libretro.so); it is renamed to the core name here.
BUILT=$(find "$SRC" -maxdepth 1 -name '*_libretro.so' | head -n 1)
[ -n "$BUILT" ] && [ -f "$BUILT" ] || { echo "build did not produce a libretro core in $SRC" >&2; exit 1; }
LIBFILE=$SRC/${CORE}_libretro.so
[ "$BUILT" = "$LIBFILE" ] || mv "$BUILT" "$LIBFILE"
$STRIP --strip-unneeded "$LIBFILE"
ls -l "$LIBFILE"
package_core "$CORE" "$TARGET" "$LIBFILE"
