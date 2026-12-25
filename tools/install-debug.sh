#!/usr/bin/env bash
# Install the debug APK on the connected reference tablet over adb.
# Falls back to /data/local/tmp + on-device `pm install` if HyperOS refuses
# plain `adb install` with INSTALL_FAILED_USER_RESTRICTED.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

APK="${1:-$ROOT/android/app/build/outputs/apk/debug/app-debug.apk}"
if [[ ! -f "$APK" ]]; then
    echo "error: APK not found: $APK (run tools/build-debug.sh first)" >&2
    exit 1
fi

if ! adb get-state >/dev/null 2>&1; then
    echo "error: no adb device. Check 'adb devices -l' (wireless serial/IP may change)." >&2
    exit 1
fi
adb devices -l

grant_key_capture_permission() {
    # Development shortcut so the debug app can add its own accessibility key
    # filter service on launch. Without it the in-app status row opens
    # Android's Accessibility settings instead.
    adb shell pm grant "$BRAZO_APPLICATION_ID" android.permission.WRITE_SECURE_SETTINGS >/dev/null 2>&1 || true
}

set +e
INSTALL_OUT="$(adb install -r "$APK" 2>&1)"
INSTALL_STATUS=$?
set -e
echo "$INSTALL_OUT"

if [[ $INSTALL_STATUS -eq 0 ]]; then
    echo "Installed $APK via 'adb install -r'."
    grant_key_capture_permission
    exit 0
fi

if grep -q "INSTALL_FAILED_USER_RESTRICTED" <<<"$INSTALL_OUT"; then
    echo "adb install was blocked by HyperOS (INSTALL_FAILED_USER_RESTRICTED)." >&2
    echo "Using /data/local/tmp + on-device 'pm install' fallback..." >&2
    REMOTE="/data/local/tmp/$(basename "$APK")"
    adb push "$APK" "$REMOTE"
    set +e
    PM_OUT="$(adb shell pm install -r "$REMOTE" 2>&1)"
    PM_STATUS=$?
    set -e
    echo "$PM_OUT"
    if [[ $PM_STATUS -eq 0 ]] && grep -q "Success" <<<"$PM_OUT"; then
        echo "Installed $APK via on-device pm install ($REMOTE)."
        grant_key_capture_permission
        exit 0
    fi
    echo "error: on-device pm install failed (exit $PM_STATUS). You may need to confirm the install on the tablet." >&2
    exit 1
fi

echo "error: adb install failed (exit $INSTALL_STATUS)" >&2
exit "$INSTALL_STATUS"
