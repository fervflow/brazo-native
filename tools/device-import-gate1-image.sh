#!/usr/bin/env bash
# Push the built Gate 1 image + signed manifest to the app external files dir
# and trigger in-app import/verification.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
adb shell mkdir -p "$EXT"
adb shell rm -f "$EXT/import-result.txt" "$EXT/gate1-rootfs.tar.gz" \
    "$EXT/gate1-manifest.json" "$EXT/gate1-manifest.json.sig"
adb push "$ROOT/out/gate1/rootfs-gate1.tar.gz" "$EXT/gate1-rootfs.tar.gz" >/dev/null
adb push "$ROOT/out/gate1/manifest.json" "$EXT/gate1-manifest.json" >/dev/null
adb push "$ROOT/out/gate1/manifest.json.sig" "$EXT/gate1-manifest.json.sig" >/dev/null
adb shell am force-stop dev.fervflow.brazonative
adb shell "am start -W -n dev.fervflow.brazonative/.MainActivity --ez import true --es result import-result.txt" >/dev/null
for _ in $(seq 1 120); do
    if adb shell test -f "$EXT/import-result.txt"; then
        RESULT="$(adb shell cat "$EXT/import-result.txt")"
        echo "$RESULT"
        grep -q '^IMPORT_OK ' <<<"$RESULT"
        exit 0
    fi
    sleep 1
done
echo "error: image import timed out" >&2
exit 1
