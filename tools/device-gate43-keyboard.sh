#!/usr/bin/env bash
# Gate 4.3 physical-keyboard capture + shortcuts sheet functional test on the
# connected Redmi tablet. Uses an accessibility-input-filter injector (not
# `adb shell input`, which bypasses the filter) to exercise the same path a
# physical keyboard takes before Android/HyperOS shortcuts.
# Assumes the final Gate 4.3 debug APK is installed and the Gate 4.2 image is
# active; leaves the session running and the accessibility service enabled.
# usage: tools/device-gate43-keyboard.sh [evidence_dir]
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-25-gate43-keyboard-evidence}"
SHOTS="$EV/screenshots"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
mkdir -p "$EV" "$SHOTS"
LOG="$EV/functional.log"
SUMMARY="$EV/functional-summary.txt"
: > "$LOG"
: > "$SUMMARY"

say() { echo "[$(date -u +%H:%M:%SZ)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }
shot() { adb exec-out screencap -p > "$SHOTS/$1.png"; }

ENV_PREFIX='. /etc/brazo/brazo-env.sh; . /data/user/0/dev.fervflow.brazonative/files/run/session-env.sh; export TMPDIR=/tmp/brazo-run/tmp; mkdir -p "$TMPDIR"; '
HYPR='export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1); '
guest_out() {
    "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-10000}" "${3:-g43-guest.txt}" 2>&1 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tee -a "$LOG"
}
guest_env_out() { guest_out "${ENV_PREFIX} $1" "${2:-10000}" "${3:-g43-guest.txt}"; }
app_intent() { adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true; }
keyinject() {
    echo "keyinject: $1" | tee -a "$LOG"
    "$ROOT/tools/device-key-inject-filter.sh" "$1" 2>&1 | tee -a "$LOG"
}

UI_XML=/tmp/opencode/g43-ui.xml
UI_NODES=/tmp/opencode/g43-ui.nodes
: > "$UI_XML"
: > "$UI_NODES"
ui_dump() {
    adb shell uiautomator dump /data/local/tmp/brazo-ui.xml >/dev/null 2>&1 || true
    adb shell cat /data/local/tmp/brazo-ui.xml > "$UI_XML" 2>/dev/null || true
    tr '>' '\n' < "$UI_XML" > "$UI_NODES"
}
ui_xml() { cat "$UI_NODES"; }
ui_bounds_text() {
    ui_dump
    grep -F "text=\"$1\"" "$UI_NODES" | head -1 \
        | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p'
}
ui_bounds_desc() {
    ui_dump
    grep -F "content-desc=\"$1" "$UI_NODES" | head -1 \
        | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p'
}
tap_bounds() { adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 )); }
ui_tap_text() {
    local b; b="$(ui_bounds_text "$1")"
    [ -n "$b" ] || { echo "ui_tap_text: not found: $1" >&2; return 1; }
    tap_bounds $b
}
ui_tap_desc() {
    local b; b="$(ui_bounds_desc "$1")"
    [ -n "$b" ] || { echo "ui_tap_desc: not found: $1" >&2; return 1; }
    tap_bounds $b
}
wait_session_ready() {
    local tries="${1:-250}" i
    for ((i=0; i<tries; i++)); do
        adb shell "run-as $PKG test -s files/run/session-ready" 2>/dev/null && return 0
        sleep 0.2
    done
    return 1
}
wait_session_stopped() {
    local t="${1:-25}" i
    for ((i=0; i<t*5; i++)); do
        if ! adb shell "run-as $PKG test -e files/run/session-ready" 2>/dev/null; then
            sleep 0.5
            return 0
        fi
        sleep 0.2
    done
    return 1
}
last_capture_state() {
    adb logcat -d -s BrazoKeyCapture 2>/dev/null | grep 'capture state' | tail -1
}
wait_capture_active() {
    local i
    for ((i=0; i<40; i++)); do
        last_capture_state | grep -q 'active=true' && return 0
        sleep 0.15
    done
    return 1
}
wait_capture_inactive() {
    local i
    for ((i=0; i<40; i++)); do
        last_capture_state | grep -q 'active=false' && return 0
        sleep 0.15
    done
    return 1
}
launcher_layers() {
    guest_env_out "${HYPR}hyprctl layers 2>/dev/null | grep -c 'namespace: launcher' || true" 10000 g43-layers.txt \
        | tr -d '\r ' | head -1
}
wait_launcher() { # expected(0|1) timeout_s
    local want="$1" t="${2:-4}" i got
    for ((i=0; i<t*4; i++)); do
        got="$(launcher_layers)"
        [ "${got:-0}" = "$want" ] && return 0
        sleep 0.25
    done
    return 1
}
close_launcher() {
    keyinject "ESCAPE:1:DOWN,ESCAPE:1:UP" >/dev/null
    wait_launcher 0 3 || true
}
workspace_id() {
    guest_env_out "${HYPR}hyprctl activeworkspace 2>/dev/null | head -1" 10000 g43-ws.txt \
        | sed -n 's/^workspace \([0-9]*\).*/\1/p' | tr -d '\r ' | head -1
}
wait_workspace() { # id timeout_s
    local want="$1" t="${2:-3}" i got
    for ((i=0; i<t*4; i++)); do
        got="$(workspace_id)"
        [ "${got:-}" = "$want" ] && return 0
        sleep 0.25
    done
    return 1
}
dock_open_menu() {
    # Open the edge-dock menu only if it is not already open.
    ui_dump
    if ! ui_xml | grep -q 'text="Lock keys"'; then
        ui_tap_desc "Brazo controls" || return 1
        sleep 0.7
        ui_dump
    fi
}
dock_close_menu() {
    ui_dump
    if ui_xml | grep -q 'text="Lock keys"'; then
        ui_tap_desc "Brazo controls" || true
        sleep 0.5
    fi
}

say "== setup: preserve accessibility services, verify auto-enable, reset prefs =="
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation 1" >/dev/null 2>&1 || true
A11Y_BEFORE="$(adb shell settings get secure enabled_accessibility_services | tr -d '\r')"
echo "before=$A11Y_BEFORE" > "$EV/a11y-services.txt"
adb shell pm grant "$PKG" android.permission.WRITE_SECURE_SETTINGS >/dev/null 2>&1 || true
# Remove only Brazo's service entry to verify the app re-adds it while preserving
# other accessibility services (including the existing Termux:X11 interceptor).
OTHERS="$(echo "$A11Y_BEFORE" | tr ':' '\n' | grep -v 'dev.fervflow.brazonative' | grep -v '^$' | paste -sd: -)"
if [ -n "$OTHERS" ]; then
    adb shell settings put secure enabled_accessibility_services "'$OTHERS'"
else
    adb shell settings put secure enabled_accessibility_services ""
fi
adb shell am force-stop "$PKG"
sleep 1
adb shell "run-as $PKG rm -f shared_prefs/brazo.xml files/run/osk.geom files/run/wvkbd.hidden" 2>/dev/null || true
adb shell "rm -f $EXT/*.txt" 2>/dev/null || true
adb logcat -c
"$ROOT/tools/launch-debug.sh" >/dev/null
sleep 1.5
A11Y_AFTER="$(adb shell settings get secure enabled_accessibility_services | tr -d '\r')"
echo "after=$A11Y_AFTER" >> "$EV/a11y-services.txt"
ACTIVE="$(adb shell "run-as $PKG cat files/state/active_image.txt" | tr -d '\r')"
VERSION="$(adb shell dumpsys package "$PKG" | grep -m1 versionName | tr -d '\r' | awk '{print $1}')"
EXPECT_APK_VERSION="${EXPECT_APK_VERSION:-0.7.0-gate4.3}"
echo "active=$ACTIVE apk=$VERSION" | tee -a "$LOG"
if [[ "$ACTIVE" == gate4* && "$VERSION" == "versionName=$EXPECT_APK_VERSION" ]]; then
    pass "Gate 4 image active ($ACTIVE) and APK $EXPECT_APK_VERSION"
else
    fail "expected gate4* image and APK $EXPECT_APK_VERSION (got active=$ACTIVE apk=$VERSION)"
fi
if echo "$A11Y_AFTER" | grep -q 'dev.fervflow.brazonative/dev.fervflow.brazonative.BrazoKeyService' && \
   { [ -z "$OTHERS" ] || echo "$A11Y_AFTER" | grep -qF "$OTHERS"; }; then
    pass "key capture service auto-enabled and existing accessibility services preserved"
else
    fail "key capture service auto-enable or preservation failed (before=$A11Y_BEFORE after=$A11Y_AFTER)"
fi
adb logcat -d -s BrazoImage BrazoKeyCapture | grep -q 'key capture accessibility service auto-enabled' \
    && pass "auto-enable logged (WRITE_SECURE_SETTINGS)" \
    || fail "auto-enable not logged"
PREFS_AFTER="$(adb shell "run-as $PKG cat shared_prefs/brazo.xml" 2>/dev/null | tr -d '\r' || true)"
echo "${PREFS_AFTER:-"(prefs file not written yet; defaults apply)"}" > "$EV/prefs-after-clear.xml"
if ! echo "$PREFS_AFTER" | grep -q 'name="keys_locked"'; then
    pass "fresh prefs default key lock ON (keys_locked implicit true)"
else
    fail "fresh prefs unexpectedly had explicit keys_locked: $(echo "$PREFS_AFTER" | grep keys_locked)"
fi

say "== start session and verify capture active / lock default ON in menu =="
app_intent --ez start_session true --es session_log session.log --es result session-start.txt
if wait_session_ready 250; then sleep 2; pass "session ready"; else fail "session ready"; fi
if wait_capture_active; then
    pass "key capture active: $(last_capture_state)"
else
    fail "key capture did not become active: $(last_capture_state)"
fi
dock_open_menu
ui_dump
ui_xml > "$EV/01-menu-lock.txt"
if ui_xml | grep -q 'text="Lock keys"' && ui_xml | grep -q 'content-desc="Lock keys: locked to Linux"' && \
   ui_xml | grep -q 'text="Shortcuts"' && ui_xml | grep -q 'content-desc="Show keyboard shortcuts"' && \
   ui_xml | grep -q 'Physical keyboard captured for Linux'; then
    pass "menu shows Lock keys default ON, capture status and Shortcuts button"
else
    fail "menu missing lock/shortcuts controls or capture status"
fi
shot 01-menu-lock
dock_close_menu
sleep 0.5
wait_capture_active || true

say "== Meta+R through accessibility input filter reaches Hyprland (fuzzel) =="
keyinject "META_LEFT:125:DOWN,R:19:DOWN,R:19:UP,META_LEFT:125:UP" >/dev/null
if wait_launcher 1 4; then
    pass "Super+R via input filter launches fuzzel"
else
    fail "Super+R via input filter did not launch fuzzel"
fi
guest_env_out "${HYPR}hyprctl layers 2>/dev/null | grep 'namespace: launcher' || true" 10000 g43-layers.txt \
    > "$EV/01-meta-r-layers.txt"
close_launcher
wait_capture_active || true
adb logcat -d | grep -q 'application accessibility handled this event' \
    && pass "HyperOS reports application accessibility service handled the captured key" \
    || fail "HyperOS did not report accessibility-handled key"

say "== physical Left Alt is translated to Super/Meta for the Linux session =="
keyinject "ALT_LEFT:56:DOWN,R:19:DOWN,R:19:UP,ALT_LEFT:56:UP" >/dev/null
if wait_launcher 1 4; then
    pass "Left Alt+R via input filter launches fuzzel"
else
    fail "Left Alt+R did not launch fuzzel"
fi
close_launcher
wait_capture_active || true

say "== Meta+2 / Meta+1 workspace switching through captured keys =="
keyinject "META_LEFT:125:DOWN,2:3:DOWN,2:3:UP,META_LEFT:125:UP" >/dev/null
if wait_workspace 2 3; then pass "Super+2 switches to workspace 2"; else fail "Super+2 workspace switch"; fi
keyinject "META_LEFT:125:DOWN,1:2:DOWN,1:2:UP,META_LEFT:125:UP" >/dev/null
if wait_workspace 1 3; then pass "Super+1 switches back to workspace 1"; else fail "Super+1 workspace switch"; fi
wait_capture_active || true

say "== Lock keys toggle off returns system shortcuts to Android =="
dock_open_menu
ui_tap_text "Lock keys"
sleep 0.6
ui_dump
ui_xml > "$EV/02-lock-off.txt"
if ui_xml | grep -q 'content-desc="Lock keys: Android shortcuts enabled"' && \
   ui_xml | grep -q 'Lock keys off — Android keeps its system shortcuts'; then
    pass "Lock keys button toggled off with clear menu status"
else
    fail "Lock keys off state not reflected in UI"
fi
shot 02-lock-off
if wait_capture_inactive; then
    pass "key filter released when lock is off: $(last_capture_state)"
else
    fail "key filter stayed active after lock off: $(last_capture_state)"
fi
keyinject "META_LEFT:125:DOWN,R:19:DOWN,R:19:UP,META_LEFT:125:UP" >/dev/null
sleep 0.8
GOT="$(launcher_layers)"
if [ "${GOT:-0}" = "0" ]; then
    pass "Meta+R does not reach Linux while Lock keys is off"
else
    fail "Meta+R reached Linux while Lock keys was off (launcher layers=$GOT)"
fi
# Some Android builds may hand Meta+R to an Android app; bring Brazo back.
app_intent
sleep 0.8
dock_open_menu
ui_tap_text "Lock keys"
sleep 0.8
if wait_capture_active; then
    pass "Lock keys back on re-enables capture: $(last_capture_state)"
else
    fail "capture did not re-enable after toggling lock on: $(last_capture_state)"
fi
dock_close_menu
sleep 0.3
keyinject "META_LEFT:125:DOWN,R:19:DOWN,R:19:UP,META_LEFT:125:UP" >/dev/null
if wait_launcher 1 4; then pass "Super+R works again after re-enabling lock"; else fail "Super+R after re-enable"; fi
close_launcher
wait_capture_active || true
if adb shell "run-as $PKG cat shared_prefs/brazo.xml" 2>/dev/null | grep -q 'name="keys_locked" value="true"'; then
    pass "keys_locked=true persisted after toggle round trip"
else
    fail "keys_locked=true not persisted"
fi

say "== centered translucent Shortcuts sheet with all Brazo bindings =="
dock_open_menu
ui_tap_text "Shortcuts"
sleep 0.8
ui_dump
ui_xml > "$EV/03-shortcuts.txt"
SHORTCUTS_OK=1
for needle in "Keyboard shortcuts" "Super = Windows / Meta key" "Left Alt also acts as Super" "Close shortcuts"; do
    grep -qF "$needle" "$EV/03-shortcuts.txt" || { echo "missing shortcuts text: $needle" | tee -a "$LOG"; SHORTCUTS_OK=0; }
done
for row in \
  "Super plus R: Open app launcher (fuzzel)" \
  "Super plus Return: Open terminal (Kitty)" \
  "Super plus B: Open Firefox" \
  "Super plus E: Open Files (Luciole)" \
  "Super plus Z: Open Zed editor" \
  "Super plus Q: Close focused window" \
  "Super plus V: Toggle floating window" \
  "Super plus ← ↑ ↓ →: Focus window in direction" \
  "Super plus Shift plus left-drag: Move focused window" \
  "Super plus Shift plus right-drag: Resize focused window" \
  "Super plus 1 … 0: Switch to workspace 1–10" \
  "Super plus Shift plus 1 … 0: Move window to workspace 1–10" \
  "Super plus wheel: Previous / next workspace" \
  "Super plus Shift plus M: Exit the Linux session" \
  "Left Alt plus any key: Acts as the Super / Meta key"; do
    grep -qF "content-desc=\"$row" "$EV/03-shortcuts.txt" || { echo "missing shortcut row: $row" | tee -a "$LOG"; SHORTCUTS_OK=0; }
done
if [ "$SHORTCUTS_OK" = 1 ]; then
    pass "Shortcuts sheet lists all 15 Brazo key bindings and notes"
else
    fail "Shortcuts sheet missing labels/rows"
fi
PANEL_BOUNDS="$(grep -o 'class="android.widget.ScrollView"[^>]*bounds="\[[0-9]*,[0-9]*\]\[[0-9]*,[0-9]*\]"' "$EV/03-shortcuts.txt" | head -1 \
    | sed -n 's/.*\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p')"
if [ -n "$PANEL_BOUNDS" ]; then
    set -- $PANEL_BOUNDS
    CX=$(( ($1 + $3) / 2 )); CY=$(( ($2 + $4) / 2 ))
    W=$(( $3 - $1 )); H=$(( $4 - $2 ))
    echo "shortcuts_panel_bounds=$PANEL_BOUNDS center=${CX},${CY} size=${W}x${H}" >> "$EV/03-shortcuts.txt"
    if [ "$CX" -ge 1276 ] && [ "$CX" -le 1284 ] && [ "$CY" -ge 796 ] && [ "$CY" -le 804 ] && \
       [ "$W" -ge 1600 ] && [ "$H" -ge 600 ] && [ "$H" -le 1500 ]; then
        pass "Shortcuts sheet centered at ${CX},${CY} (${W}x${H} px)"
    else
        fail "Shortcuts sheet bounds not centered/fitted: $PANEL_BOUNDS"
    fi
else
    fail "could not read Shortcuts sheet bounds"
fi
# Background is 0x59 alpha (35%), more translucent than keys panel 0x99 (60%)
# and wvkbd alpha 180/255 (71%); record the design constants for evidence.
grep -n "shortcutsPanelColor\|keysPanelColor" \
    "$ROOT/android/app/src/main/java/dev/fervflow/brazonative/ShellOverlay.kt" >> "$EV/03-shortcuts.txt"
shot 03-shortcuts
ui_tap_desc "Close shortcuts"
sleep 0.5
ui_dump
if ! ui_xml | grep -q 'text="Keyboard shortcuts"'; then
    pass "Shortcuts sheet closes with its X button"
else
    fail "Shortcuts sheet did not close"
fi

say "== summary =="
PASSES="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAILS="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "passes=$PASSES fails=$FAILS" | tee -a "$SUMMARY" "$LOG"
[ "$FAILS" = 0 ]
