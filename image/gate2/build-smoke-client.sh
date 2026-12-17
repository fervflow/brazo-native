#!/usr/bin/env bash
# Cross-compile the Gate 2 Wayland host protocol smoke client
# (native/display/test/wayland-smoke.c) as an arm64 guest binary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$WORK/sysroot"
DOWNLOADS="$ROOT/out/gate2/downloads"
OUT="$ROOT/out/gate2/native"
GEN="/tmp/opencode/brazo-smoke-gen"
NDK_LD="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin/ld.lld"

WAYLAND_SHA="7800858844751fc7113d7df3678dc6b58b26a056176a65c49a059763045bffd5"
WP_SHA="6f618077d14f6cd13be53133bc0cfb50107cfff2b98b25c06510300ce3a410da"

mkdir -p "$DOWNLOADS" "$OUT" "$GEN"
if [[ ! -d "$SYSROOT/usr/include/wayland-client.h" ]]; then
    echo "error: sysroot wayland headers missing; run image/gate2/prepare-sysroot.sh" >&2
    exit 1
fi

fetch() {
    local name="$1" url="$2" sha="$3"
    if [[ ! -f "$DOWNLOADS/$name" ]]; then
        curl -fsSL "$url" -o "$DOWNLOADS/$name.partial"
        echo "$sha  $DOWNLOADS/$name.partial" | sha256sum -c -
        mv "$DOWNLOADS/$name.partial" "$DOWNLOADS/$name"
    fi
    echo "$sha  $DOWNLOADS/$name" | sha256sum -c - >/dev/null
}
fetch wayland-1.24.0.tar.gz \
    "https://gitlab.freedesktop.org/wayland/wayland/-/archive/1.24.0/wayland-1.24.0.tar.gz" "$WAYLAND_SHA"
fetch wayland-protocols-1.50.tar.gz \
    "https://gitlab.freedesktop.org/wayland/wayland-protocols/-/archive/1.50/wayland-protocols-1.50.tar.gz" "$WP_SHA"

rm -rf "$GEN" && mkdir -p "$GEN/xml"
tar -xzf "$DOWNLOADS/wayland-1.24.0.tar.gz" -C "$GEN/xml" --strip-components=2 \
    wayland-1.24.0/protocol/wayland.xml
tar -xzf "$DOWNLOADS/wayland-protocols-1.50.tar.gz" -C "$GEN/xml" \
    --strip-components=4 wayland-protocols-1.50/stable/xdg-shell/xdg-shell.xml

wayland-scanner client-header "$GEN/xml/wayland.xml" "$GEN/wayland-client-protocol.h"
wayland-scanner private-code "$GEN/xml/wayland.xml" "$GEN/wayland-protocol.c"
wayland-scanner client-header "$GEN/xml/xdg-shell.xml" "$GEN/xdg-shell-client-protocol.h"
wayland-scanner private-code "$GEN/xml/xdg-shell.xml" "$GEN/xdg-shell-protocol.c"

/usr/bin/clang --target=aarch64-linux-gnu --sysroot="$SYSROOT" --ld-path="$NDK_LD" \
    -O2 -Wall -Wextra -Wno-unused-but-set-variable \
    -I"$GEN" -I"$SYSROOT/usr/include" \
    -o "$OUT/brazo-wayland-smoke" \
    "$ROOT/native/display/test/wayland-smoke.c" \
    "$GEN/wayland-protocol.c" "$GEN/xdg-shell-protocol.c" \
    -L"$SYSROOT/usr/lib/aarch64-linux-gnu" -lwayland-client
file "$OUT/brazo-wayland-smoke"
