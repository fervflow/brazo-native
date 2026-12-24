#!/usr/bin/env bash
# Gate 4 functional test driver on the connected Redmi tablet.
# Verifies the floating shell UI, floating/docked translucent wvkbd controls,
# extra-keys panel, output card and menu-driven session/image actions.
# Assumes the final Gate 4 image is imported, the final debug APK is installed,
# and the tablet is in landscape (2560x1600).
# usage: tools/device-gate4-functional.sh [evidence_dir]
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-23-gate4-evidence/functional}"
SHOTS="$EV/screenshots"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
RUN=/data/user/0/$PKG/files/run
mkdir -p "$EV" "$SHOTS"
LOG="$EV/functional.log"
SUMMARY="$EV/functional-summary.txt"
: > "$LOG"
: > "$SUMMARY"

say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }
shot() { adb exec-out screencap -p > "$SHOTS/$1.png"; }

ENV_PREFIX='. /etc/brazo/brazo-env.sh; . /data/user/0/dev.fervflow.brazonative/files/run/session-env.sh; export TMPDIR=/tmp/brazo-run/tmp; mkdir -p "$TMPDIR"; '
guest() { "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g4-guest.txt}" 2>&1 | tee -a "$LOG"; }
guest_out() {
    "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g4-guest.txt}" 2>&1 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tee -a "$LOG"
}
guest_env() { guest "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g4-guest.txt}"; }
guest_env_out() { guest_out "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g4-guest.txt}"; }
app_intent() { adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true; }

UI_XML=/tmp/opencode/brazo-ui.xml
UI_NODES=/tmp/opencode/brazo-ui.nodes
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
ui_bounds_class() { # exact class name (e.g. android.widget.SeekBar)
    ui_dump
    grep -F "class=\"$1\"" "$UI_NODES" | head -1 \
        | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p'
}
wait_ui_text() { # text timeout_s
    local text="$1" t="${2:-15}" i
    for ((i=0; i<t*4; i++)); do
        ui_dump
        grep -qF "text=\"$text\"" "$UI_NODES" && return 0
        sleep 0.25
    done
    return 1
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
dock_open_menu() { ui_tap_desc "Brazo controls" && sleep 0.7; }
wait_file() {
    local f="$1" t="${2:-15}" i
    for ((i=0; i<t*5; i++)); do
        adb shell test -f "$f" 2>/dev/null && return 0
        sleep 0.2
    done
    return 1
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
layer_line() {
    guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl layers 2>/dev/null | grep "namespace: wlroots" | head -1
' 10000 "$1"
}
read_osk_geom() { adb shell "run-as $PKG cat files/run/osk.geom 2>/dev/null" | tr -d '\r'; }
read_osk_conf() { adb shell "run-as $PKG cat files/run/osk.conf 2>/dev/null" | tr -d '\r'; }
wvkbd_cmdline() {
    guest_env_out '
python3 - <<"PY"
import os
for name in os.listdir("/proc"):
    if not name.isdigit(): continue
    try: raw = open("/proc/%s/cmdline" % name, "rb").read()
    except Exception: continue
    toks = [t.decode("utf-8", "replace") for t in raw.split(b"\0") if t]
    if "wvkbd-mobintl" in toks:
        print(" ".join(toks))
        break
PY
' 10000 "$1"
}
kitty_size() {
    guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl clients 2>/dev/null | awk "/^Window /{if(inw&&cls==\"kitty\"){print sz; exit}} /^[ \t]*size: /{sz=\$2} /^[ \t]*class: /{cls=\$2; inw=1} END{if(inw&&cls==\"kitty\") print sz}"
' 10000 "$1"
}

say "== setup: stop old session, clean test prefs, start Gate 4 session =="
adb shell "am start -n $PKG/.MainActivity --ez stop_session true" >/dev/null 2>&1 || true
wait_session_stopped 25 || true
adb shell am force-stop "$PKG"
sleep 1
adb shell "run-as $PKG rm -f shared_prefs/brazo.xml files/run/osk.geom files/run/wvkbd.hidden" 2>/dev/null || true
adb shell "rm -f $EXT/*.txt" 2>/dev/null || true
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation 1" >/dev/null
adb shell "run-as $PKG cat files/state/active_image.txt" | tr -d '\r' > "$EV/active-image.txt" 2>/dev/null || true
ACTIVE="$(cat "$EV/active-image.txt")"
PREVIOUS="$(adb shell "run-as $PKG cat files/state/previous_image.txt 2>/dev/null" | tr -d '\r')"
VERSION="$(adb shell dumpsys package $PKG | grep -m1 versionName | tr -d '\r' | awk '{print $1}')"
echo "active=$ACTIVE previous=$PREVIOUS apk=$VERSION" | tee -a "$LOG"
EXPECT_APK_VERSION="${EXPECT_APK_VERSION:-0.5.1-gate4}"
if [[ "$ACTIVE" == gate4* && "$VERSION" == "versionName=$EXPECT_APK_VERSION" ]]; then
    pass "Gate 4 image active ($ACTIVE, previous $PREVIOUS) and APK $EXPECT_APK_VERSION"
else
    fail "expected gate4* image and APK $EXPECT_APK_VERSION (got active=$ACTIVE apk=$VERSION)"
fi
app_intent --ez start_session true --es session_log session.log --es result session-start.txt
if wait_session_ready 250; then sleep 1.5; pass "session ready"; else fail "session ready"; fi
KITTY_FULL="$(kitty_size 01-kitty-size.txt)"
echo "kitty_full_desktop=$KITTY_FULL" > "$EV/01-kitty.txt"

say "== full-screen surface + floating dock (no top/bottom bars) =="
ui_dump
ui_xml > "$EV/01-ui-closed.txt"
if ui_xml | grep -q 'class="android.view.SurfaceView".*bounds="\[0,0\]\[2560,1600\]"'; then
    pass "SurfaceView is full-screen [0,0][2560,1600]"
else
    fail "SurfaceView not full-screen"
fi
if ! ui_xml | grep -q 'text="Keyboard"\|text="Keys"\|text="Menu"\|text="Start"' && \
   ui_xml | grep -q 'content-desc="Brazo controls:'; then
    pass "no permanent top bar or bottom keys bar; only the edge dock control is visible"
else
    fail "old bars still visible or dock missing"
fi
shot 01-desktop-fullscreen

say "== floating dock opens one menu with status and all controls =="
dock_open_menu
ui_dump
ui_xml > "$EV/02-ui-menu.txt"
grep -o 'text="[^"]*"' "$UI_NODES" > "$EV/02-menu-labels.txt" || true
MENU_OK=1
for label in "Brazo Native" "Keyboard" "Keys" "Full" "Left" "Right" "Split" "Compact" "Normal" "Large" "Docked" "Floating" \
             "Import image from external files" "Install or update image from URL" "Rollback to previous image" \
             "Storage and images" "Export logs" "Erase persistent home"; do
    if ! grep -qF "text=\"$label\"" "$EV/02-ui-menu.txt"; then
        echo "missing menu label: $label" | tee -a "$LOG"
        MENU_OK=0
    fi
done
if [ "$MENU_OK" = 1 ] && ui_xml | grep -q "Image $ACTIVE. Session running."; then
    pass "floating menu shows image status, session, keyboard controls and all image actions directly"
else
    fail "floating menu incomplete"
fi
if ! ui_xml | grep -q 'text="Menu"'; then
    pass "no nested Menu button"
else
    fail "nested Menu button still present"
fi
shot 02-floating-menu
ui_tap_desc "Brazo controls"
sleep 0.5

say "== floating extra-keys panel: toggle, drag, style =="
dock_open_menu
ui_tap_text "Keys"
ui_tap_desc "Brazo controls"
sleep 0.6
ui_dump
ui_xml > "$EV/03-keys-visible.txt"
if ui_xml | grep -q 'text="Ctrl"' && ui_xml | grep -q 'text="Super"' && \
   ui_xml | grep -q 'text="Enter"' && ui_xml | grep -q 'text="F11"' && \
   ui_xml | grep -q 'text="Del"' && ui_xml | grep -q 'text="OSK"' && \
   ui_xml | grep -q 'content-desc="Move extra keys"' && \
   ui_xml | grep -q 'content-desc="Close extra keys"'; then
    pass "floating extra-keys panel shows grid keys, move handle and close button"
else
    fail "extra-keys panel"
fi
shot 03-keys-panel
read -r KH_X1 KH_Y1 KH_X2 KH_Y2 < <(ui_bounds_desc "Move extra keys")
read -r KC_X1 KC_Y1 KC_X2 KC_Y2 < <(ui_bounds_text "Ctrl")
adb shell input swipe $(( (KH_X1 + KH_X2) / 2 )) $(( (KH_Y1 + KH_Y2) / 2 )) 180 1440 600
sleep 0.8
read -r NC_X1 NC_Y1 NC_X2 NC_Y2 < <(ui_bounds_text "Ctrl")
echo "keys_ctrl_before=$KC_X1 $KC_Y1 $KC_X2 $KC_Y2 after=$NC_X1 $NC_Y1 $NC_X2 $NC_Y2" | tee -a "$LOG"
if [ -n "$NC_X1" ] && { [ "$NC_X1" != "$KC_X1" ] || [ "$NC_Y1" != "$KC_Y1" ]; } && [ "$NC_Y1" -gt 900 ]; then
    pass "extra-keys panel drag handle moves the floating panel"
else
    fail "extra-keys panel drag (before=$KC_X1,$KC_Y1 after=$NC_X1,$NC_Y1)"
fi
shot 04-keys-dragged
ui_tap_desc "Close extra keys"
sleep 0.5
if ! ui_bounds_text "Ctrl" | grep -q .; then
    pass "extra-keys close button hides the floating panel"
else
    fail "extra-keys close button did not hide panel"
fi

say "== docked keyboard modes: narrower one-hand keys and larger split gap =="
dock_open_menu
ui_tap_text "Keyboard"
sleep 2.5
GEOM="$(read_osk_geom)"
echo "docked_full_geom=$GEOM" >> "$EV/05-osk-docked.txt"
LAYER="$(layer_line 05-layer-docked.txt)"
echo "docked_full_layer=$LAYER" >> "$EV/05-osk-docked.txt"
shot 05-osk-docked-full
if echo "$GEOM" | grep -q '^w=2560$' && echo "$GEOM" | grep -q '^float=0$' && \
   echo "$LAYER" | grep -q 'xywh: 0 1350 2560 250'; then
    pass "docked full normal keyboard geometry (full-screen output, no bars)"
else
    fail "docked full keyboard geometry (geom=$GEOM layer=$LAYER)"
fi
ui_tap_text "Left"
sleep 2.5
LAYER_L="$(layer_line 05-layer-left.txt)"
GEOM_L="$(read_osk_geom)"
echo "docked_left_layer=$LAYER_L" >> "$EV/05-osk-docked.txt"
ui_tap_text "Right"
sleep 2.5
LAYER_R="$(layer_line 05-layer-right.txt)"
GEOM_R="$(read_osk_geom)"
echo "docked_right_layer=$LAYER_R" >> "$EV/05-osk-docked.txt"
if echo "$LAYER_L" | grep -q 'xywh: 0 1350 819 250' && \
   echo "$LAYER_R" | grep -q 'xywh: 1741 1350 819 250'; then
    pass "one-handed left/right layouts use narrow 32% width keys (819px)"
else
    fail "one-hand layout widths (left=$LAYER_L right=$LAYER_R)"
fi
ui_tap_text "Split"
sleep 2.5
LAYER_S="$(layer_line 05-layer-split.txt)"
GEOM_S="$(read_osk_geom)"
CMD_S="$(wvkbd_cmdline 05-cmd-split.txt)"
echo "docked_split_layer=$LAYER_S" >> "$EV/05-osk-docked.txt"
echo "docked_split_cmd=$CMD_S" >> "$EV/05-osk-docked.txt"
echo "docked_split_geom=$GEOM_S" >> "$EV/05-osk-docked.txt"
shot 06-osk-split
if echo "$LAYER_S" | grep -q 'xywh: 0 1350 2560 250' && \
   echo "$CMD_S" | grep -q -- '--split' && echo "$CMD_S" | grep -q -- '--split-gap-percent 32'; then
    pass "split layout retains full width with a wider 32% default center gap"
else
    fail "split layout gap configuration (layer=$LAYER_S cmd=$CMD_S)"
fi
# Slider changes the split gap live without restarting wvkbd.
ui_dump
if grep -qF 'text="Split gap"' "$UI_NODES" && grep -qF 'text="32%"' "$UI_NODES"; then
    PID_BEFORE="$(echo "$LAYER_S" | grep -o 'pid: [0-9]*' | head -1)"
    read -r SB_X1 SB_Y1 SB_X2 SB_Y2 < <(ui_bounds_class "android.widget.SeekBar")
    adb shell input swipe $(( SB_X1 + (SB_X2 - SB_X1) * 6 / 10 )) $(( (SB_Y1 + SB_Y2) / 2 )) \
        $(( SB_X1 + (SB_X2 - SB_X1) * 3 / 10 )) $(( (SB_Y1 + SB_Y2) / 2 )) 700
    sleep 1
    CONF_SL="$(read_osk_conf)"
    LAYER_SL="$(layer_line 05-layer-split-slider.txt)"
    PID_AFTER="$(echo "$LAYER_SL" | grep -o 'pid: [0-9]*' | head -1)"
    GAP_SL="$(echo "$CONF_SL" | sed -n 's/^SPLIT_GAP=//p')"
    echo "split_slider_pid_before=$PID_BEFORE after=$PID_AFTER gap=$GAP_SL" >> "$EV/05-osk-docked.txt"
    if [ "$PID_BEFORE" = "$PID_AFTER" ] && [ -n "$GAP_SL" ] && [ "$GAP_SL" != "32" ] && \
       [ "$GAP_SL" -ge 8 ] && [ "$GAP_SL" -le 48 ]; then
        pass "split gap slider adjusts the gap live without restarting wvkbd (gap=$GAP_SL%)"
    else
        fail "split gap slider (pid $PID_BEFORE -> $PID_AFTER, gap=$GAP_SL)"
    fi
    shot 06b-osk-split-slider
else
    fail "split gap slider missing (Split gap / 32%)"
fi
ui_tap_text "Full"
sleep 2.5
ui_tap_text "Normal"
sleep 2.5
ui_tap_text "Compact"
sleep 2.5
LAYER_C="$(layer_line 05-layer-compact.txt)"
if echo "$LAYER_C" | grep -q 'xywh: 0 1400 2560 200'; then
    pass "keyboard height presets still work in the floating menu (compact 200)"
else
    fail "compact height geometry ($LAYER_C)"
fi
ui_tap_text "Normal"
sleep 2.5

say "== floating keyboard: translucent overlay, move handle, live drag =="
KITTY_BEFORE="$(kitty_size 06-kitty-before.txt)"
echo "kitty_before=$KITTY_BEFORE" >> "$EV/07-osk-floating.txt"
ui_tap_text "Floating"
sleep 3
ui_tap_desc "Brazo controls"
sleep 0.5
GEOM_F="$(read_osk_geom)"
LAYER_F="$(layer_line 07-layer-floating.txt)"
CMD_F="$(wvkbd_cmdline 07-cmd-floating.txt)"
CONF_F="$(read_osk_conf)"
KITTY_DURING="$(kitty_size 07-kitty-during.txt)"
echo "floating_geom=$GEOM_F" >> "$EV/07-osk-floating.txt"
echo "floating_layer=$LAYER_F" >> "$EV/07-osk-floating.txt"
echo "floating_cmd=$CMD_F" >> "$EV/07-osk-floating.txt"
echo "floating_conf=$CONF_F" >> "$EV/07-osk-floating.txt"
echo "kitty_during=$KITTY_DURING" >> "$EV/07-osk-floating.txt"
shot 07-osk-floating
if echo "$GEOM_F" | grep -q '^float=1$' && echo "$GEOM_F" | grep -q '^x=358$' && \
   echo "$GEOM_F" | grep -q '^y=1088$' && echo "$GEOM_F" | grep -q '^w=1843$' && \
   echo "$GEOM_F" | grep -q '^h=250$' && \
   echo "$LAYER_F" | grep -q 'xywh: 358 1088 1843 250'; then
    pass "floating keyboard geometry (72% width at saved position, exclusive zone 0)"
else
    fail "floating keyboard geometry (geom=$GEOM_F layer=$LAYER_F)"
fi
if echo "$CMD_F" | grep -q -- '--float' && echo "$CMD_F" | grep -q -- '--alpha 180' && \
   echo "$CMD_F" | grep -q -- '--ctl-file' && echo "$CMD_F" | grep -q -- '--geom-file'; then
    pass "floating keyboard runs translucent (--alpha 180) with control FIFO and geometry reporting"
else
    fail "floating keyboard flags ($CMD_F)"
fi
if [ "$KITTY_DURING" = "$KITTY_FULL" ]; then
    pass "floating keyboard does not reserve desktop space (Kitty stays $KITTY_DURING; docked was $KITTY_BEFORE)"
else
    fail "floating keyboard changed Kitty size (full=$KITTY_FULL docked=$KITTY_BEFORE floating=$KITTY_DURING)"
fi
read -r HB_X1 HB_Y1 HB_X2 HB_Y2 < <(ui_bounds_desc "Move floating keyboard")
read -r CB_X1 CB_Y1 CB_X2 CB_Y2 < <(ui_bounds_desc "Close keyboard")
echo "handle_bounds=$HB_X1 $HB_Y1 $HB_X2 $HB_Y2 close_bounds=$CB_X1 $CB_Y1 $CB_X2 $CB_Y2" >> "$EV/07-osk-floating.txt"
if [ -n "$HB_X1" ] && [ -n "$CB_X1" ] && \
   [ "$HB_Y2" -le 1088 ] && [ "$CB_Y2" -le 1088 ] && \
   [ $(( (HB_X1 + HB_X2) / 2 )) -ge 1160 ] && [ $(( (HB_X1 + HB_X2) / 2 )) -le 1300 ]; then
    pass "floating keyboard move+close handle sits above the keyboard top edge"
else
    fail "floating keyboard handle missing/misplaced (move=$HB_X1,$HB_Y1,$HB_X2,$HB_Y2 close=$CB_X1,$CB_Y1,$CB_X2,$CB_Y2)"
fi
adb shell input swipe $(( (HB_X1 + HB_X2) / 2 )) $(( (HB_Y1 + HB_Y2) / 2 )) 1000 700 700
sleep 1
GEOM_M="$(read_osk_geom)"
LAYER_M="$(layer_line 07-layer-moved.txt)"
CONF_M="$(read_osk_conf)"
echo "moved_geom=$GEOM_M" >> "$EV/07-osk-floating.txt"
echo "moved_layer=$LAYER_M" >> "$EV/07-osk-floating.txt"
echo "moved_conf=$CONF_M" >> "$EV/07-osk-floating.txt"
MX="$(echo "$GEOM_M" | sed -n 's/^x=//p')"
MY="$(echo "$GEOM_M" | sed -n 's/^y=//p')"
if [ -n "$MX" ] && [ -n "$MY" ] && [ "$MX" != 358 ] && [ "$MY" != 1088 ] && \
   echo "$LAYER_M" | grep -q "xywh: $MX $MY 1843 250" && \
   echo "$CONF_M" | grep -q "^FLOAT_X=$MX$" && echo "$CONF_M" | grep -q "^FLOAT_Y=$MY$"; then
    pass "dragging the handle moves the floating keyboard live and persists its position ($MX,$MY)"
else
    fail "floating keyboard drag (geom=$GEOM_M layer=$LAYER_M conf=$CONF_M)"
fi
shot 08-osk-floating-moved
# Focus Kitty and verify a floating-keyboard touch key reaches it (screenshot diff
# in the terminal area above the keyboard, as in the Gate 2 wvkbd check).
read -r KX KY KW KH < <(guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl clients 2>/dev/null | awk "/^Window /{if(inw&&cls==\"kitty\"){print ax, ay, aw, ah; exit}} /^[ \t]*at: /{split(\$2,a,\",\"); ax=a[1]; ay=a[2]; got=1} /^[ \t]*size: /{split(\$2,z,\",\"); aw=z[1]; ah=z[2]} /^[ \t]*class: /{cls=\$2; inw=1} END{if(inw&&cls==\"kitty\") print ax, ay, aw, ah}"
' 10000 08-kitty-geom.txt | tr -d '\r')
echo "kitty_geom=$KX $KY $KW $KH" >> "$EV/07-osk-floating.txt"
if [ -n "${KX:-}" ]; then
    adb shell input tap $((KX + KW / 2)) $((KY + 200))
    sleep 0.4
    shot 08-float-key-before
    FKB="$(read_osk_geom)"
    FX="$(echo "$FKB" | sed -n 's/^x=//p')"
    FY="$(echo "$FKB" | sed -n 's/^y=//p')"
    FW="$(echo "$FKB" | sed -n 's/^w=//p')"
    FH="$(echo "$FKB" | sed -n 's/^h=//p')"
    # Full layout, qwerty row: q is the first key of the third row.
    QX=$((FX + FW / 20))
    QY=$((FY + FH * 5 / 12))
    adb shell input tap "$QX" "$QY"
    sleep 0.6
    shot 08-float-key-after
    magick "$SHOTS/08-float-key-before.png" -crop 2560x400+0+0 +repage /tmp/opencode/g4-fkb.png
    magick "$SHOTS/08-float-key-after.png" -crop 2560x400+0+0 +repage /tmp/opencode/g4-fka.png
    DIFF="$(magick compare -metric AE /tmp/opencode/g4-fkb.png /tmp/opencode/g4-fka.png null: 2>&1 | awk '{print $1}')"
    DIFF_INT="${DIFF%.*}"
    echo "floating_key_tap=$QX,$QY screenshot_diff=$DIFF" >> "$EV/07-osk-floating.txt"
    if [ -n "${DIFF_INT:-}" ] && [ "$DIFF_INT" -gt 10 ]; then
        pass "touch on floating transparent keyboard types into Kitty (diff=$DIFF px)"
    else
        fail "floating keyboard key tap did not change Kitty terminal (diff=$DIFF)"
    fi
else
    fail "could not read Kitty geometry for floating typing test"
fi
# Sticky Super from the extra-keys panel must combine with a floating wvkbd key.
dock_open_menu
ui_tap_text "Keys"
ui_tap_desc "Brazo controls"
sleep 0.6
# Move the keys panel away from the keyboard area before tapping Super.
read -r KS_X1 KS_Y1 KS_X2 KS_Y2 < <(ui_bounds_desc "Move extra keys")
adb shell input swipe $(( (KS_X1 + KS_X2) / 2 )) $(( (KS_Y1 + KS_Y2) / 2 )) 1500 140 600
sleep 0.5
adb shell input tap $((KX + KW / 2)) $((KY + 200))
sleep 0.3
ui_tap_text "Super"
sleep 0.5
FKB2="$(read_osk_geom)"
RX="$(echo "$FKB2" | sed -n 's/^x=//p')"
RY="$(echo "$FKB2" | sed -n 's/^y=//p')"
RW="$(echo "$FKB2" | sed -n 's/^w=//p')"
RH="$(echo "$FKB2" | sed -n 's/^h=//p')"
# Full layout: r is the 4th key of the qwerty row (third row).
adb shell input tap $((RX + RW * 7 / 20)) $((RY + RH * 5 / 12))
sleep 1.5
LAUNCHERS="$(guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl layers 2>/dev/null | grep -c "namespace: launcher" || true
' 10000 08-sticky-super.txt | tr -d '\r ' | head -1)"
echo "sticky_super_r_launcher_layers=$LAUNCHERS" >> "$EV/07-osk-floating.txt"
if [ "${LAUNCHERS:-0}" -ge 1 ] 2>/dev/null; then
    pass "sticky Super + floating wvkbd letter reaches Hyprland bindings (fuzzel launched)"
else
    fail "sticky Super + floating wvkbd letter did not launch fuzzel (layers=$LAUNCHERS)"
fi
shot 08-sticky-super-fuzzel
adb shell input keyevent KEYCODE_ESCAPE
sleep 0.5
ui_tap_text "Super"
sleep 0.3
ui_tap_desc "Close extra keys"
sleep 0.4

dock_open_menu
ui_tap_text "Docked"
sleep 3
ui_tap_desc "Brazo controls"
sleep 0.5
LAYER_D="$(layer_line 08-layer-docked-again.txt)"
GEOM_D="$(read_osk_geom)"
echo "back_to_docked_geom=$GEOM_D" >> "$EV/07-osk-floating.txt"
if echo "$GEOM_D" | grep -q '^float=0$' && echo "$GEOM_D" | grep -q '^w=2560$' && \
   echo "$LAYER_D" | grep -q 'xywh: 0 1350 2560 250' && ! ui_bounds_desc "Move floating keyboard" | grep -q . && \
   ui_bounds_desc "Close keyboard" | grep -q .; then
    pass "Docked switch restores docked geometry, hides move handle and shows keyboard close button"
else
    fail "switching back to docked (geom=$GEOM_D layer=$LAYER_D)"
fi
ui_tap_desc "Close keyboard"
sleep 1.5
if ! ui_bounds_desc "Close keyboard" | grep -q . && ! layer_line 08-layer-hidden.txt | grep -q 'namespace: wlroots'; then
    pass "keyboard close button hides wvkbd and its handle bar"
else
    fail "keyboard close button"
fi
# Keyboard config is disabled while keyboard is hidden and tapping it explains why.
adb logcat -c
dock_open_menu
ui_tap_text "Compact"
shot 08-disabled-keyboard-config
sleep 0.3
CONF_DIS="$(read_osk_conf)"
HINT_LOG="$(adb logcat -d -s BrazoImage | grep -c 'hint: Enable the keyboard to change these settings.' || true)"
echo "disabled_hint_log=$HINT_LOG conf=$CONF_DIS" >> "$EV/08-disabled-keyboard-config.txt"
if [ "${HINT_LOG:-0}" -ge 1 ] && echo "$CONF_DIS" | grep -q '^SIZE=normal$'; then
    pass "keyboard config controls are disabled when keyboard is hidden and show a hint toast"
else
    fail "disabled keyboard config gating (hint_log=$HINT_LOG conf=$CONF_DIS)"
fi
ui_tap_desc "Brazo controls"
sleep 0.4

say "== output card: Storage and images action and close =="
dock_open_menu
ui_tap_text "Storage and images"
wait_ui_text "Output" 25 || true
ui_xml > "$EV/09-output-card.txt"
if grep -qF 'text="Output"' "$UI_NODES" && grep -qF "active: $ACTIVE" "$UI_NODES"; then
    pass "Storage and images opens the floating output card with active/previous info"
else
    fail "output card content"
fi
shot 09-output-card
ui_tap_desc "Close output"
sleep 0.8
if ! ui_bounds_text "Output" | grep -q .; then
    pass "output card closes"
else
    fail "output card did not close"
fi

say "== edge dock drag snaps to the left side and menu opens inward =="
read -r DB_X1 DB_Y1 DB_X2 DB_Y2 < <(ui_bounds_desc "Brazo controls")
adb shell input swipe $(( (DB_X1 + DB_X2) / 2 )) $(( (DB_Y1 + DB_Y2) / 2 )) 10 600 700
sleep 0.8
read -r DA_X1 DA_Y1 DA_X2 DA_Y2 < <(ui_bounds_desc "Brazo controls")
echo "dock_before=$DB_X1 $DB_Y1 $DB_X2 $DB_Y2 after=$DA_X1 $DA_Y1 $DA_X2 $DA_Y2" >> "$EV/10-dock.txt"
if [ -n "$DA_X1" ] && [ "$DA_X1" = "0" ] && [ "$DA_Y2" -lt 1000 ]; then
    pass "dock drags and snaps to the left screen edge"
else
    fail "dock drag/snap (before=$DB_X1,$DB_Y1 after=$DA_X1,$DA_Y1)"
fi
dock_open_menu
ui_dump
ui_xml > "$EV/10-menu-left.txt"
MB="$(ui_bounds_text "Brazo Native" | awk '{print $1}')"
echo "menu_title_x_on_left=$MB" >> "$EV/10-dock.txt"
if [ -n "$MB" ] && [ "$MB" -lt 1280 ]; then
    pass "menu opens inward from the left-side dock"
else
    fail "menu side after dock snap (x=$MB)"
fi
shot 10-menu-left

say "== menu Start/Stop and rollback actions =="
ui_tap_text "Stop"
wait_session_stopped 30 || true
sleep 0.8
ui_dump
ui_xml > "$EV/11-stopped-menu.txt"
if ui_xml | grep -q 'text="Start"' && ui_xml | grep -q 'Session stopped.'; then
    pass "menu Stop ends the session and flips the control to Start"
else
    fail "session stop via menu"
fi
ui_tap_desc "Brazo controls"
sleep 0.4
# Marker in persistent home must survive rollback/return.
guest_env "printf 'G4_HOME_MARKER\n' > \"\$HOME/gate4-home-marker.txt\"" 10000 11-marker.txt >/dev/null 2>&1 || true
dock_open_menu
ui_tap_text "Rollback to previous image"
sleep 8
ACTIVE_R="$(adb shell "run-as $PKG cat files/state/active_image.txt" | tr -d '\r')"
echo "after_rollback=$ACTIVE_R" > "$EV/12-rollback.txt"
if [ -n "$PREVIOUS" ] && [ "$ACTIVE_R" = "$PREVIOUS" ]; then
    pass "menu Rollback switches to the previous image ($ACTIVE_R)"
else
    fail "menu Rollback did not switch image (active=$ACTIVE_R previous=$PREVIOUS)"
fi
dock_open_menu
ui_tap_text "Rollback to previous image"
sleep 8
ACTIVE_B="$(adb shell "run-as $PKG cat files/state/active_image.txt" | tr -d '\r')"
echo "after_rollback_back=$ACTIVE_B" >> "$EV/12-rollback.txt"
MARKER="$(guest_env_out 'cat "$HOME/gate4-home-marker.txt" 2>&1' 10000 12-marker-check.txt | tr -d '\r\n')"
if [ "$ACTIVE_B" = "$ACTIVE" ] && [ "$MARKER" = "G4_HOME_MARKER" ]; then
    pass "rollback back to Gate 4 works and persistent home marker is preserved"
else
    fail "rollback back/home preservation (active=$ACTIVE_B marker=$MARKER)"
fi
# Leave the device stopped but ready for the regression suite.
adb shell "am start -n $PKG/.MainActivity --ez stop_session true" >/dev/null 2>&1 || true
wait_session_stopped 20 || true

say "== summary =="
PASS_COUNT="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAIL_COUNT="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "PASS=$PASS_COUNT FAIL=$FAIL_COUNT" | tee -a "$SUMMARY" "$LOG"
[ "$FAIL_COUNT" = 0 ]
