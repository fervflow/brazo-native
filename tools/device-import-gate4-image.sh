#!/usr/bin/env bash
# Push the built Gate 4 image + signed manifest to the app external files dir
# and trigger in-app import/verification.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
adb shell mkdir -p "$EXT"
# A previous URL update leaves brazo-manifest.json/brazo-rootfs.tar.gz behind, and the
# app prefers those names over gate4-*; clear every import artifact first.
adb shell rm -f "$EXT/import-gate4.txt" \
    "$EXT/brazo-manifest.json" "$EXT/brazo-manifest.json.sig" \
    "$EXT/brazo-rootfs.tar.gz" "$EXT/brazo-rootfs.tar.gz.part" \
    "$EXT/gate4-rootfs.tar.gz" \
    "$EXT/gate4-manifest.json" "$EXT/gate4-manifest.json.sig" \
    "$EXT/gate3-rootfs.tar.gz" \
    "$EXT/gate3-manifest.json" "$EXT/gate3-manifest.json.sig" \
    "$EXT/gate2-rootfs.tar.gz" \
    "$EXT/gate2-manifest.json" "$EXT/gate2-manifest.json.sig" \
    "$EXT/gate1-rootfs.tar.gz" \
    "$EXT/gate1-manifest.json" "$EXT/gate1-manifest.json.sig"
echo "==> Pushing archive and manifest to $EXT"
adb push "$ROOT/out/gate4/gate4-rootfs.tar.gz" "$EXT/gate4-rootfs.tar.gz" >/dev/null
adb push "$ROOT/out/gate4/gate4-manifest.json" "$EXT/gate4-manifest.json" >/dev/null
adb push "$ROOT/out/gate4/gate4-manifest.json.sig" "$EXT/gate4-manifest.json.sig" >/dev/null
adb shell am force-stop dev.fervflow.brazonative
adb shell "am start -W -n dev.fervflow.brazonative/.MainActivity --ez import true --es result import-gate4.txt" >/dev/null
for _ in $(seq 1 600); do
    if adb shell test -f "$EXT/import-gate4.txt"; then
        RESULT="$(adb shell cat "$EXT/import-gate4.txt")"
        echo "$RESULT"
        grep -q '^IMPORT_OK ' <<<"$RESULT"
        exit 0
    fi
    sleep 1
done
echo "error: image import timed out" >&2
exit 1
