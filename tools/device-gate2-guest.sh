#!/usr/bin/env bash
# Run a guest command in the installed Brazo Native image via a temporary
# script file pushed to the app external dir, and print stdout/stderr/exit.
# usage: tools/device-gate2-guest.sh "<shell command>" [timeout_ms] [result_name]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
CMD="${1:?usage: $0 <command> [timeout_ms] [result_name]}"
TIMEOUT="${2:-60000}"
OUT="${3:-g2-guest.txt}"
TMP="$(mktemp /tmp/opencode/brazo-g2-cmd.XXXXXX)"
trap 'rm -f "$TMP"' EXIT
printf '%s\n' "$CMD" > "$TMP"

adb shell mkdir -p "$EXT"
adb push "$TMP" "$EXT/g2-cmd.sh" >/dev/null
adb shell rm -f "$EXT/$OUT"
adb shell "am start -n dev.fervflow.brazonative/.MainActivity --es script_file g2-cmd.sh --es result $OUT --el timeout_ms $TIMEOUT" >/dev/null
WAIT=$(( (TIMEOUT / 1000 + 10) * 5 ))
for _ in $(seq 1 "$WAIT"); do
    if adb shell test -f "$EXT/$OUT"; then
        adb shell cat "$EXT/$OUT"
        exit 0
    fi
    sleep 0.2
done
echo "error: guest command timed out waiting for $OUT" >&2
exit 1
