#!/usr/bin/env bash
# Start the Gate 2 guest session on the connected tablet and wait until the
# session log shows Hyprland startup (or fails/times out).
# usage: tools/device-gate2-session-start.sh [session_script_file] [log_name] [timeout_seconds]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
SCRIPT="${1:-}"
LOG="${2:-session.log}"
WAIT="${3:-40}"

adb shell mkdir -p "$EXT"
adb shell "am force-stop dev.fervflow.brazonative" >/dev/null 2>&1 || true
adb shell rm -f "$EXT/$LOG" "$EXT/session-start.txt"
if [[ -n "$SCRIPT" ]]; then
    adb push "$SCRIPT" "$EXT/g2-session.sh" >/dev/null
    adb shell "am start -n dev.fervflow.brazonative/.MainActivity --ez start_session true --es session_script g2-session.sh --es session_log $LOG --es result session-start.txt" >/dev/null
else
    adb shell "am start -n dev.fervflow.brazonative/.MainActivity --ez start_session true --es session_log $LOG --es result session-start.txt" >/dev/null
fi

for _ in $(seq 1 "$WAIT"); do
    if adb shell test -f "$EXT/$LOG"; then
        if adb shell "grep -q -E 'Welcome to Hyprland|Bailing out|Hyprland threw|error while loading shared libraries|XDG_RUNTIME_DIR is not set' $EXT/$LOG" 2>/dev/null; then
            break
        fi
    fi
    sleep 1
done
echo "--- session log (first 80 lines) ---"
adb shell "head -80 $EXT/$LOG 2>/dev/null || true"
echo "--- logcat BrazoDisplay ---"
adb logcat -d -s BrazoDisplay | tail -15
