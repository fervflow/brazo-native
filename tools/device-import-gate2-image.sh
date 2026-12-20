#!/usr/bin/env bash
# Push the built Gate 2 image + signed manifest to the app external files dir
# and trigger in-app import/verification.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
adb shell mkdir -p "$EXT"
adb shell rm -f "$EXT/import-gate2.txt" \
    "$EXT/brazo-manifest.json" "$EXT/brazo-manifest.json.sig" \
    "$EXT/brazo-rootfs.tar.gz" "$EXT/brazo-rootfs.tar.gz.part" \
    "$EXT/gate3-rootfs.tar.gz" "$EXT/gate3-manifest.json" "$EXT/gate3-manifest.json.sig" \
    "$EXT/gate2-rootfs.tar.gz" "$EXT/gate2-manifest.json" "$EXT/gate2-manifest.json.sig"
echo "==> Pushing archive and manifest to $EXT"
adb push "$ROOT/out/gate2/gate2-rootfs.tar.gz" "$EXT/gate2-rootfs.tar.gz" >/dev/null
adb push "$ROOT/out/gate2/gate2-manifest.json" "$EXT/gate2-manifest.json" >/dev/null
adb push "$ROOT/out/gate2/gate2-manifest.json.sig" "$EXT/gate2-manifest.json.sig" >/dev/null
adb shell am force-stop dev.fervflow.brazonative
adb shell "am start -W -n dev.fervflow.brazonative/.MainActivity --ez import true --es result import-gate2.txt" >/dev/null
for _ in $(seq 1 600); do
    if adb shell test -f "$EXT/import-gate2.txt"; then
        RESULT="$(adb shell cat "$EXT/import-gate2.txt")"
        echo "$RESULT"
        grep -q '^IMPORT_OK ' <<<"$RESULT"
        exit 0
    fi
    sleep 1
done
echo "error: image import timed out" >&2
exit 1
