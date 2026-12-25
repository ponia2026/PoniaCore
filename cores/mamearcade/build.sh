#!/bin/sh
# Build the mamearcade core for one target. Usage: build.sh <target>
# Targets: linux-x86_64 (native), linux-arm64 and linux-armhf (cross-compiled against a Debian 12 sysroot),
# android-arm64 (arm64-v8a) and android-arm (armeabi-v7a), both with the Android NDK.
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

# A custom filter path is resolved relative to the source tree; without one, the upstream arcade.flt applies.
FILTER_OPT=
if [ -n "$DRIVER_FILTER" ]; then
    cp "$HERE/$DRIVER_FILTER" "$SRC/src/mame/$DRIVER_FILTER"
    FILTER_OPT="SOURCEFILTER=src/mame/$DRIVER_FILTER"
fi

# Size-oriented options shared by all targets.
COMMON="OSD=retro CONFIG=libretro TARGET=mame SUBTARGET=arcade $FILTER_OPT \
    NO_USE_MIDI=1 NO_USE_PORTAUDIO=1 REGENIE=1 NOWERROR=1 OPTIMIZE=s SYMBOLS=0 TARGETOS=linux"
GC="-ffunction-sections -fdata-sections"
LDGC="-Wl,--gc-sections -Wl,--as-needed"

case "$TARGET" in
    android-arm64|android-arm)
        NDK=${ANDROID_NDK_HOME:-${ANDROID_NDK_ROOT:-}}
        [ -d "$NDK" ] || { echo "ANDROID_NDK_HOME is not set to an NDK directory" >&2; exit 1; }
        STRIP=$NDK/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip
        ;;
    linux-x86_64)
        STRIP=strip
        PLAT="PTR64=1 PLATFORM=x86 ARCHOPTS=\"$GC\" LDOPTS=\"$LDGC\""
        ;;
    windows-x86_64)
        # MinGW-w64 cross build from Linux; the posix thread model is required by the C++ threading support.
        TRIPLE=x86_64-w64-mingw32
        STRIP=$TRIPLE-strip
        # The makefile and genie locate the MinGW toolchain through MINGW64 (prefix containing bin/<triple>-gcc).
        export MINGW64=/usr
        sudo update-alternatives --set $TRIPLE-gcc /usr/bin/$TRIPLE-gcc-posix >/dev/null 2>&1 || true
        sudo update-alternatives --set $TRIPLE-g++ /usr/bin/$TRIPLE-g++-posix >/dev/null 2>&1 || true
        # The input layer includes the SDL2 headers on Windows too; the MinGW development package provides them.
        SDLV=2.30.10
        SDLDIR=$WORK_DIR/sdl2-mingw
        if [ ! -d "$SDLDIR" ]; then
            mkdir -p "$SDLDIR"
            curl -fL --retry 3 "https://github.com/libsdl-org/SDL/releases/download/release-$SDLV/SDL2-devel-$SDLV-mingw.tar.gz" \
                | tar -xz -C "$SDLDIR" --strip-components=1
        fi
        SDLINC=$SDLDIR/x86_64-w64-mingw32/include
        # Passing SYMBOLS=0 still triggers a post-link symbol dump with the host objdump, which cannot read a PE file.
        COMMON=$(echo "$COMMON" | sed 's/ SYMBOLS=0//')
        # -mbig-obj lifts the COFF section limit that very large translation units exceed.
        PLAT="TARGETOS=windows PTR64=1 PLATFORM=x86 ARCHITECTURE=_x64 MINGW64=/usr WINDRES=$TRIPLE-windres CROSS_BUILD=1 \
            OVERRIDE_CC=$TRIPLE-gcc-posix OVERRIDE_CXX=$TRIPLE-g++-posix OVERRIDE_LD=$TRIPLE-g++-posix OVERRIDE_AR=$TRIPLE-ar \
            ARCHOPTS=\"$GC -Wa,-mbig-obj -I$SDLINC\" LDOPTS=\"$LDGC -static-libgcc -static-libstdc++\""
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
case "$TARGET" in android-arm64|android-arm) ANDROID=1 ;; *) ANDROID= ;; esac
if [ -n "$ANDROID" ]; then
    # The libretro makefile selects the NDK toolchain and the Android defaults (portable C backend, no network).
    export ANDROID_NDK_HOME=$NDK
    make -C "$SRC" -f Makefile.libretro -j"$(nproc)" platform=$TARGET SUBTARGET=arcade         $FILTER_OPT OPTIMIZE=s SYMBOLS=0 NOWERROR=1 \
        ARCHOPTS="-fdata-sections" LDOPTS="-Wl,--gc-sections -Wl,--icf=all"
else
    eval make -C "$SRC" -f makefile -j"$(nproc)" $COMMON $PLAT
fi

# The makefile names the library after the subtarget (arcade_libretro.so); it is renamed to the core name here.
BUILT=$(find "$SRC" -maxdepth 1 \( -name '*_libretro*.so' -o -name '*_libretro*.dll' \) | head -n 1)
[ -n "$BUILT" ] && [ -f "$BUILT" ] || { echo "build did not produce a libretro core in $SRC" >&2; exit 1; }
case "$TARGET" in windows-*) LIBEXT=dll ;; *) LIBEXT=so ;; esac
LIBFILE=$SRC/${CORE}_libretro.$LIBEXT
[ "$BUILT" = "$LIBFILE" ] || mv "$BUILT" "$LIBFILE"
$STRIP --strip-unneeded "$LIBFILE"
ls -l "$LIBFILE"
package_core "$CORE" "$TARGET" "$LIBFILE"

# OBJ_REPORT=1 writes a per-object size table (raw and xz -9e) next to the packages.
if [ "${OBJ_REPORT:-0}" = 1 ]; then
    bash "$HERE/../../scripts/obj-report.sh" "$SRC/build" "$OUT_DIR/objsize-$TARGET.csv" || true
fi
