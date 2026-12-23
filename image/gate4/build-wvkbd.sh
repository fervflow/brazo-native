#!/usr/bin/env bash
# Cross-build pinned wvkbd 0.15 with Gate 3 tablet layouts and Gate 4 floating
# controls (split gap, floating overlay, live move FIFO, geometry reporting).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

WORK="${GATE4_WORK:-/var/tmp/brazo-gate4}"
GATE3_WORK="${GATE3_WORK:-/var/tmp/brazo-gate3}"
GATE2_WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$GATE2_WORK/sysroot"
BIN="$GATE2_WORK/bin"
SRC_CACHE="$GATE3_WORK/artifacts"
ART="$WORK/artifacts"
BUILD="${BRAZO_WVKBD_BUILD:-/tmp/opencode/brazo-wvkbd-g4-build}"
OUT="$ROOT/out/gate4/native"
SRC_NAME="wvkbd-0.15"
SRC_FILE="wvkbd_0.15.orig.tar.xz"
SRC_URL="https://snapshot.ubuntu.com/ubuntu/20261217T000000Z/pool/universe/w/wvkbd/wvkbd_0.15.orig.tar.xz"
SRC_SHA="0b82a6497a1d886599d10695732dc3e4fac27eb8ca5d6469c27bd27b6c00e6f5"
PATCH3="$ROOT/image/gate3/patches/wvkbd-tablet-layouts.patch"
PATCH4="$ROOT/image/gate4/patches/wvkbd-floating-controls.patch"

mkdir -p "$ART" "$OUT"
if [[ ! -f "$ART/$SRC_FILE" ]]; then
    if [[ -f "$SRC_CACHE/$SRC_FILE" ]]; then
        cp -f "$SRC_CACHE/$SRC_FILE" "$ART/$SRC_FILE"
    else
        curl -fsSL "$SRC_URL" -o "$ART/$SRC_FILE.partial"
        echo "$SRC_SHA  $ART/$SRC_FILE.partial" | sha256sum -c -
        mv "$ART/$SRC_FILE.partial" "$ART/$SRC_FILE"
    fi
fi
echo "$SRC_SHA  $ART/$SRC_FILE" | sha256sum -c - >/dev/null

rm -rf "$BUILD"
mkdir -p "$BUILD"
tar -xJf "$ART/$SRC_FILE" -C "$BUILD"
( cd "$BUILD/$SRC_NAME" && patch -p1 --batch --forward < "$PATCH3" >/dev/null )
( cd "$BUILD/$SRC_NAME" && patch -p1 --batch --forward < "$PATCH4" >/dev/null )

export PATH="$BIN:$PATH"
export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/aarch64-linux-gnu/pkgconfig:$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""
export CC="$BIN/aarch64-clang"
( cd "$BUILD/$SRC_NAME" && make -j"$(nproc)" >"$BUILD/build.log" 2>&1 ) || {
    tail -60 "$BUILD/build.log" >&2
    exit 1
}
cp -f "$BUILD/$SRC_NAME/wvkbd-mobintl" "$OUT/wvkbd-mobintl"
"$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" --strip-unneeded "$OUT/wvkbd-mobintl" 2>/dev/null || true
cp -f "$BUILD/$SRC_NAME/COPYING" "$OUT/wvkbd-COPYING" 2>/dev/null || true
cp -f "$BUILD/$SRC_NAME/COPYING_WESTON" "$OUT/wvkbd-COPYING_WESTON" 2>/dev/null || true
chmod 0755 "$OUT/wvkbd-mobintl"
file "$OUT/wvkbd-mobintl"
sha256sum "$OUT/wvkbd-mobintl"
