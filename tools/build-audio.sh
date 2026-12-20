#!/usr/bin/env bash
# Build libbrazo-audio.so (AAudio host sink for guest PulseAudio) for Android arm64.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

OUT="$ROOT/out/gate3/native"
JNI="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
OBJ="${BRAZO_AUDIO_BUILD:-/tmp/opencode/brazo-audio-build}"
NDK_BIN="$ANDROID_NDK_HOME/toolchains/llvm/prebuilt/linux-x86_64/bin"
CC="$NDK_BIN/aarch64-linux-android35-clang"
STRIP="$NDK_BIN/llvm-strip"

mkdir -p "$OUT" "$JNI" "$OBJ"
"$CC" -O2 -fPIC -shared -Wall -Wextra \
    -Wl,-z,max-page-size=16384 -Wl,--build-id=sha1 \
    -o "$OBJ/libbrazo-audio.so" \
    "$ROOT/native/audio/brazo_audio.c" \
    -laaudio -llog -lm
"$STRIP" --strip-unneeded "$OBJ/libbrazo-audio.so"

python3 - "$OBJ/libbrazo-audio.so" <<'PY'
import subprocess, sys
path = sys.argv[1]
out = subprocess.check_output(["readelf", "-lW", path], text=True)
loads = [l for l in out.splitlines() if l.strip().startswith("LOAD")]
for line in loads:
    align = int(line.split()[-1], 16)
    if align < 0x4000:
        raise SystemExit(f"PT_LOAD alignment {hex(align)} < 0x4000: {line}")
print(f"ok 16KB-aligned: {len(loads)} LOAD segments")
dyn = subprocess.check_output(["readelf", "-dW", path], text=True)
needed = sorted(l.split("[")[1].split("]")[0] for l in dyn.splitlines() if "(NEEDED)" in l)
print("NEEDED:", ", ".join(needed))
PY

cp -f "$OBJ/libbrazo-audio.so" "$OUT/libbrazo-audio.so"
cp -f "$OBJ/libbrazo-audio.so" "$JNI/libbrazo-audio.so"
echo "Audio library installed to $JNI/libbrazo-audio.so"
ls -l "$JNI/libbrazo-audio.so"
