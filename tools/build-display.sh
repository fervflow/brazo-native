#!/usr/bin/env bash
# Build libbrazo-display.so (app-hosted Wayland server) for Android arm64.
# Downloads pinned libffi 3.4.8, wayland 1.24.0 and wayland-protocols 1.50,
# builds static libwayland-server + libffi with the project-local NDK, and
# packages the JNI library into jniLibs (useLegacyPackaging=true).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

BUILD="${BRAZO_DISPLAY_BUILD:-/tmp/opencode/brazo-display-build}"
DOWNLOADS="$ROOT/out/gate2/downloads"
OUT="$ROOT/out/gate2/native"
JNI="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
SRC="$BUILD/src"
GEN="$BUILD/gen"
PREFIX="$BUILD/prefix"
OBJ="$BUILD/obj"

NDK_BIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
CC="$NDK_BIN/aarch64-linux-android35-clang"
AR="$NDK_BIN/llvm-ar"
RANLIB="$NDK_BIN/llvm-ranlib"
STRIP="$NDK_BIN/llvm-strip"

FFI_VERSION="3.4.8"
FFI_URL="https://github.com/libffi/libffi/releases/download/v${FFI_VERSION}/libffi-${FFI_VERSION}.tar.gz"
FFI_SHA="bc9842a18898bfacb0ed1252c4febcc7e78fa139fd27fdc7a3e30d9d9356119b"
WAYLAND_VERSION="1.24.0"
WAYLAND_URL="https://gitlab.freedesktop.org/wayland/wayland/-/archive/${WAYLAND_VERSION}/wayland-${WAYLAND_VERSION}.tar.gz"
WAYLAND_SHA="7800858844751fc7113d7df3678dc6b58b26a056176a65c49a059763045bffd5"
WP_VERSION="1.50"
WP_URL="https://gitlab.freedesktop.org/wayland/wayland-protocols/-/archive/${WP_VERSION}/wayland-protocols-${WP_VERSION}.tar.gz"
WP_SHA="6f618077d14f6cd13be53133bc0cfb50107cfff2b98b25c06510300ce3a410da"

if [[ ! -x "$CC" ]]; then
    echo "error: NDK clang missing at $CC (run tools/install-sdk.sh)" >&2
    exit 1
fi
if ! command -v wayland-scanner >/dev/null 2>&1; then
    echo "error: host wayland-scanner is required to generate protocol headers" >&2
    exit 1
fi
if ! command -v xkbcli >/dev/null 2>&1; then
    echo "error: host xkbcli (libxkbcommon tools) is required to generate the keymap" >&2
    exit 1
fi

mkdir -p "$DOWNLOADS" "$SRC" "$GEN" "$PREFIX" "$OBJ" "$OUT" "$JNI"

fetch() { # name url sha256
    local name="$1" url="$2" sha="$3"
    if [[ ! -f "$DOWNLOADS/$name" ]]; then
        curl -fsSL "$url" -o "$DOWNLOADS/$name.partial"
        echo "$sha  $DOWNLOADS/$name.partial" | sha256sum -c -
        mv "$DOWNLOADS/$name.partial" "$DOWNLOADS/$name"
    fi
    echo "$sha  $DOWNLOADS/$name" | sha256sum -c - >/dev/null
}

fetch "libffi-${FFI_VERSION}.tar.gz" "$FFI_URL" "$FFI_SHA"
fetch "wayland-${WAYLAND_VERSION}.tar.gz" "$WAYLAND_URL" "$WAYLAND_SHA"
fetch "wayland-protocols-${WP_VERSION}.tar.gz" "$WP_URL" "$WP_SHA"

echo "==> Extracting sources into $SRC"
for d in "libffi-${FFI_VERSION}" "wayland-${WAYLAND_VERSION}" "wayland-protocols-${WP_VERSION}"; do
    if [[ ! -d "$SRC/$d" ]]; then
        mkdir -p "$SRC/$d"
        tar -xzf "$DOWNLOADS/$d.tar.gz" -C "$SRC/$d" --strip-components=1
    fi
done

echo "==> Building static libffi for Android arm64"
FFIDIR="$SRC/libffi-${FFI_VERSION}"
if [[ ! -f "$PREFIX/lib/libffi.a" ]]; then
    ( cd "$FFIDIR" && \
      ./configure --host=aarch64-linux-android --prefix="$PREFIX" \
          CC="$CC" AR="$AR" RANLIB="$RANLIB" CFLAGS="-O2 -fPIC" \
          --enable-static --disable-shared >"$BUILD/libffi-config.log" 2>&1 && \
      make -j"$(nproc)" >"$BUILD/libffi-build.log" 2>&1 && \
      make install >>"$BUILD/libffi-build.log" 2>&1 ) || {
        echo "error: libffi build failed; see $BUILD/libffi-*.log" >&2
        tail -30 "$BUILD/libffi-config.log" "$BUILD/libffi-build.log" 2>/dev/null >&2 || true
        exit 1
    }
fi

echo "==> Generating Wayland protocol headers and keymap"
WAYLAND_SRC="$SRC/wayland-${WAYLAND_VERSION}"
WP_SRC="$SRC/wayland-protocols-${WP_VERSION}"
wayland-scanner -s server-header "$WAYLAND_SRC/protocol/wayland.xml" "$GEN/wayland-server-protocol.h"
wayland-scanner -s public-code "$WAYLAND_SRC/protocol/wayland.xml" "$GEN/wayland-protocol.c"
wayland-scanner -s server-header "$WP_SRC/stable/xdg-shell/xdg-shell.xml" "$GEN/xdg-shell-server-protocol.h"
wayland-scanner -s public-code "$WP_SRC/stable/xdg-shell/xdg-shell.xml" "$GEN/xdg-shell-protocol.c"

cat > "$GEN/config.h" <<'EOF'
#define PACKAGE "wayland"
#define PACKAGE_VERSION "1.24.0"
#define HAVE_SYS_PRCTL_H 1
#define HAVE_ACCEPT4 1
#define HAVE_MKOSTEMP 1
#define HAVE_POSIX_FALLOCATE 1
#define HAVE_PRCTL 1
#define HAVE_MEMFD_CREATE 1
#define HAVE_MREMAP 1
#define HAVE_STRNDUP 1
#define HAVE_XUCRED_CR_PID 0
#define HAVE_BROKEN_MSG_CMSG_CLOEXEC 0
EOF
sed -e 's/@WAYLAND_VERSION_MAJOR@/1/' \
    -e 's/@WAYLAND_VERSION_MINOR@/24/' \
    -e 's/@WAYLAND_VERSION_MICRO@/0/' \
    -e 's/@WAYLAND_VERSION@/1.24.0/' \
    "$WAYLAND_SRC/src/wayland-version.h.in" > "$GEN/wayland-version.h"
# wayland-os.c includes "../config.h" relative to src/.
cp "$GEN/config.h" "$WAYLAND_SRC/config.h"

xkbcli compile-keymap --layout us > "$GEN/keymap-us.xkb"
python3 - "$GEN/keymap-us.xkb" "$GEN/brazo_keymap.h" <<'PY'
import sys
data = open(sys.argv[1], "rb").read() + b"\0"
with open(sys.argv[2], "w") as f:
    f.write("/* Generated from xkbcli compile-keymap --layout us; do not edit. */\n")
    f.write("static const unsigned char brazo_keymap_us[] = {\n")
    for i in range(0, len(data), 16):
        f.write("  " + ",".join(str(b) for b in data[i:i+16]) + ",\n")
    f.write("};\n")
PY

echo "==> Compiling static libwayland-server"
WCFLAGS=(-O2 -fPIC -D_POSIX_C_SOURCE=200809L
    -include "$GEN/config.h"
    -I"$GEN" -I"$PREFIX/include" -I"$WAYLAND_SRC/src" -I"$WAYLAND_SRC/protocol"
    -Wno-unused-parameter)
WAYLAND_OBJS=()
for c in "$WAYLAND_SRC/src/wayland-util.c" \
         "$WAYLAND_SRC/src/wayland-os.c" \
         "$WAYLAND_SRC/src/connection.c" \
         "$WAYLAND_SRC/src/wayland-server.c" \
         "$WAYLAND_SRC/src/wayland-shm.c" \
         "$WAYLAND_SRC/src/event-loop.c" \
         "$GEN/wayland-protocol.c" \
         "$GEN/xdg-shell-protocol.c"; do
    base="$(basename "$c" .c)"
    obj="$OBJ/${base}.o"
    "$CC" "${WCFLAGS[@]}" -c "$c" -o "$obj"
    WAYLAND_OBJS+=("$obj")
done
rm -f "$OBJ/libwayland-server.a"
"$AR" rcs "$OBJ/libwayland-server.a" "${WAYLAND_OBJS[@]}"

echo "==> Compiling libbrazo-display.so"
"$CC" -O2 -fPIC -shared -Wall -Wextra -Wno-unused-parameter \
    -Wl,-z,max-page-size=16384 -Wl,--build-id=sha1 \
    -I"$GEN" -I"$PREFIX/include" -I"$WAYLAND_SRC/src" -I"$ROOT/native/display" \
    -o "$OBJ/libbrazo-display.so" \
    "$ROOT/native/display/brazo_display.c" \
    "$OBJ/libwayland-server.a" "$PREFIX/lib/libffi.a" \
    -llog -landroid -lm
"$STRIP" --strip-unneeded "$OBJ/libbrazo-display.so"

echo "==> Verifying 16 KB alignment and dynamic dependencies"
python3 - "$OBJ/libbrazo-display.so" <<'PY'
import subprocess, sys
path = sys.argv[1]
out = subprocess.check_output(["readelf", "-lW", path], text=True)
loads = [l for l in out.splitlines() if l.strip().startswith("LOAD")]
if not loads:
    raise SystemExit("no PT_LOAD segment")
for line in loads:
    align = int(line.split()[-1], 16)
    if align < 0x4000:
        raise SystemExit(f"PT_LOAD alignment {hex(align)} < 0x4000: {line}")
print(f"ok 16KB-aligned: {len(loads)} LOAD segments")
dyn = subprocess.check_output(["readelf", "-dW", path], text=True)
needed = sorted(l.split("[")[1].split("]")[0] for l in dyn.splitlines() if "(NEEDED)" in l)
allowed = {"liblog.so", "libandroid.so", "libm.so", "libdl.so", "libc.so"}
bad = [n for n in needed if n not in allowed]
if bad:
    raise SystemExit(f"unexpected NEEDED libraries: {bad}")
print("ok NEEDED:", ", ".join(needed))
PY

cp -f "$OBJ/libbrazo-display.so" "$OUT/libbrazo-display.so"
cp -f "$OBJ/libbrazo-display.so" "$JNI/libbrazo-display.so"
echo "Display library installed to $JNI/libbrazo-display.so"
ls -l "$JNI/libbrazo-display.so"
