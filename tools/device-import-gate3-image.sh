#!/usr/bin/env bash
# Push the built Gate 3 image + signed manifest to the app external files dir
# and trigger in-app import/verification.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
adb shell mkdir -p "$EXT"
# A previous URL update leaves brazo-manifest.json/brazo-rootfs.tar.gz behind, and the
# app prefers those names over gate3-*; clear every import artifact first.
adb shell rm -f "$EXT/import-gate3.txt" \
    "$EXT/brazo-manifest.json" "$EXT/brazo-manifest.json.sig" \
    "$EXT/brazo-rootfs.tar.gz" "$EXT/brazo-rootfs.tar.gz.part" \
    "$EXT/gate3-rootfs.tar.gz" \
    "$EXT/gate3-manifest.json" "$EXT/gate3-manifest.json.sig"
echo "==> Pushing archive and manifest to $EXT"
adb push "$ROOT/out/gate3/gate3-rootfs.tar.gz" "$EXT/gate3-rootfs.tar.gz" >/dev/null
adb push "$ROOT/out/gate3/gate3-manifest.json" "$EXT/gate3-manifest.json" >/dev/null
adb push "$ROOT/out/gate3/gate3-manifest.json.sig" "$EXT/gate3-manifest.json.sig" >/dev/null
adb shell am force-stop dev.fervflow.brazonative
adb shell "am start -W -n dev.fervflow.brazonative/.MainActivity --ez import true --es result import-gate3.txt" >/dev/null
for _ in $(seq 1 600); do
    if adb shell test -f "$EXT/import-gate3.txt"; then
        RESULT="$(adb shell cat "$EXT/import-gate3.txt")"
        echo "$RESULT"
        grep -q '^IMPORT_OK ' <<<"$RESULT"
        exit 0
    fi
    sleep 1
done
echo "error: image import timed out" >&2
exit 1
