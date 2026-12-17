#!/usr/bin/env bash
# Push the Gate 1 matrix script to the app external dir and run it in the
# installed native guest, printing the result and passing on PASS summary.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
OUT="${1:-$ROOT/out/gate1/matrix-result.txt}"
mkdir -p "$(dirname "$OUT")"
adb push "$ROOT/tests/guest/matrix-gate1.sh" "$EXT/matrix-gate1.sh" >/dev/null
adb shell rm -f "$EXT/matrix-result.txt"
adb shell am force-stop dev.fervflow.brazonative
adb shell "am start -W -n dev.fervflow.brazonative/.MainActivity --es script_file matrix-gate1.sh --es result matrix-result.txt --el timeout_ms 600000" >/dev/null
for _ in $(seq 1 240); do
    if adb shell test -f "$EXT/matrix-result.txt"; then
        adb shell cat "$EXT/matrix-result.txt" > "$OUT"
        cat "$OUT"
        grep -q '^SUMMARY passed=.* failed=0$' "$OUT"
        exit 0
    fi
    sleep 1
done
echo "error: matrix result timed out" >&2
exit 1
