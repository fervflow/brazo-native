#!/usr/bin/env bash
# Build libbrazo-hook.so and libdexec.so in the pinned arm64 Ubuntu 26.04
# builder container, verify 16 KB alignment and glibc <= 2.43, then copy them
# into android/app/src/main/jniLibs/arm64-v8a for APK packaging.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

OUT="$ROOT/out/gate1/native"
JNI="$ROOT/android/app/src/main/jniLibs/arm64-v8a"
mkdir -p "$OUT" "$JNI"

echo "==> Building native artefacts (Docker linux/arm64 builder stage)"
docker build --platform linux/arm64 \
    -f "$ROOT/image/Dockerfile" \
    --target builder \
    -t brazo-native-builder \
    "$ROOT"

CID="$(docker create --platform linux/arm64 brazo-native-builder)"
cleanup() { docker rm -f "$CID" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker cp "$CID:/out/libbrazo-hook.so" "$OUT/libbrazo-hook.so"
docker cp "$CID:/out/libdexec.so" "$OUT/libdexec.so"
cleanup
trap - EXIT

echo "==> Verifying native artefacts"
python3 - "$OUT/libbrazo-hook.so" "$OUT/libdexec.so" <<'PY'
import subprocess, sys
for path in sys.argv[1:]:
    out = subprocess.check_output(["readelf", "-lW", path], text=True)
    loads = [l for l in out.splitlines() if l.strip().startswith("LOAD")]
    if not loads:
        raise SystemExit(f"no PT_LOAD in {path}")
    for line in loads:
        align = int(line.split()[-1], 16)
        if align < 0x4000:
            raise SystemExit(f"{path}: PT_LOAD alignment {hex(align)} < 0x4000: {line}")
    print(f"ok 16KB-aligned: {path} ({len(loads)} LOAD segments)")
hook = sys.argv[1]
vers = subprocess.check_output(["readelf", "-V", hook], text=True)
bad = [v for v in ("GLIBC_2.44","GLIBC_2.45","GLIBC_2.46","GLIBC_2.47","GLIBC_2.48","GLIBC_2.49") if v in vers]
if bad:
    raise SystemExit(f"{hook} requires newer glibc: {bad}")
print("ok glibc <= 2.43: libbrazo-hook.so")
dynamic = subprocess.check_output(["readelf", "-dW", sys.argv[2]], text=True)
if "NEEDED" in dynamic:
    raise SystemExit(f"{sys.argv[2]} is not freestanding (has NEEDED)")
print("ok freestanding: libdexec.so")
PY

cp -f "$OUT/libbrazo-hook.so" "$JNI/libbrazo-hook.so"
cp -f "$OUT/libdexec.so" "$JNI/libdexec.so"
chmod 0755 "$JNI/libbrazo-hook.so" "$JNI/libdexec.so"
echo "Native libraries copied to $JNI"
ls -l "$JNI"
