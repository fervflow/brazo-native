#!/usr/bin/env bash
# Stop the Gate 2 guest session on the connected tablet.
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
adb shell "am start -n dev.fervflow.brazonative/.MainActivity --ez stop_session true" >/dev/null 2>&1 || true
for _ in $(seq 1 20); do
    if ! adb shell "pgrep -f Hyprland >/dev/null 2>&1"; then
        echo "session stopped"
        exit 0
    fi
    sleep 1
done
echo "warning: guest Hyprland process still present" >&2
exit 1
