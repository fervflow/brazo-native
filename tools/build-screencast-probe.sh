#!/usr/bin/env bash
# Cross-build the Gate 4 ScreenCast portal handshake probe against the Gate 2
# Ubuntu 26.04 arm64 sysroot (GLib/GIO).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

GATE2_WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$GATE2_WORK/sysroot"
BIN="$GATE2_WORK/bin"
OUT="$ROOT/out/gate4/native"
BUILD="${BRAZO_SCREENCAST_PROBE_BUILD:-/tmp/opencode/brazo-screencast-probe-build}"
mkdir -p "$BUILD" "$OUT"

export PATH="$BIN:$PATH"
export PKG_CONFIG_SYSROOT_DIR="$SYSROOT"
export PKG_CONFIG_LIBDIR="$SYSROOT/usr/lib/aarch64-linux-gnu/pkgconfig:$SYSROOT/usr/lib/pkgconfig:$SYSROOT/usr/share/pkgconfig"
export PKG_CONFIG_PATH=""

CFLAGS="$(pkg-config --cflags glib-2.0 gio-2.0)"
LIBS="$(pkg-config --libs glib-2.0 gio-2.0)"
# shellcheck disable=SC2086
"$BIN/aarch64-clang" -O2 -Wall -Wextra -o "$OUT/brazo-screencast-probe" \
    "$ROOT/tools/screencast-probe.c" $CFLAGS $LIBS
"$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/llvm-strip" \
    --strip-unneeded "$OUT/brazo-screencast-probe" 2>/dev/null || true
chmod 0755 "$OUT/brazo-screencast-probe"
file "$OUT/brazo-screencast-probe"
sha256sum "$OUT/brazo-screencast-probe"
