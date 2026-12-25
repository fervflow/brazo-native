#!/usr/bin/env bash
# Gate 4.1 display mode functional test on the connected Redmi tablet:
# resolution presets, scale presets (16:10, clean-divisor compatible),
# live Hyprland scale reload, host Wayland output resize, scaled touch input,
# floating keyboard handle mapping, and persisted settings across restart.
# usage: tools/device-gate41-display.sh [evidence_dir]
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-24-gate41-evidence/functional}"
SHOTS="$EV/screenshots"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
mkdir -p "$EV" "$SHOTS"
LOG="$EV/functional.log"
SUMMARY="$EV/functional-summary.txt"
: > "$LOG"; : > "$SUMMARY"

say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }
shot() { adb exec-out screencap -p > "$SHOTS/$1.png"; }

ENV_PREFIX='. /etc/brazo/brazo-env.sh; . /data/user/0/dev.fervflow.brazonative/files/run/session-env.sh; export TMPDIR=/tmp/brazo-run/tmp; mkdir -p "$TMPDIR"; '
guest() { "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g41-guest.txt}" 2>&1 | tee -a "$LOG"; }
guest_out() {
    "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g41-guest.txt}" 2>&1 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tee -a "$LOG"
}
guest_env_out() { guest_out "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g41-guest.txt}"; }
app_intent() { adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true; }

UI_XML=/tmp/opencode/g41-ui.xml
UI_NODES=/tmp/opencode/g41-ui.nodes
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
dock_open_menu() { ui_tap_desc "Brazo controls" && sleep 0.8 && ui_dump; }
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
            sleep 0.5; return 0
        fi
        sleep 0.2
    done
    return 1
}
monitor_res() {
    guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl monitors 2>/dev/null | sed -n "s/^[[:space:]]*\([0-9]*x[0-9]*\)@.*/\1/p" | head -1
' 10000 g41-mon.txt | tr -d '\r ' | head -1
}
monitor_scale() {
    guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl monitors 2>/dev/null | awk "/^[ \t]*scale:/{print \$2; exit}"
' 10000 g41-scale.txt | tr -d '\r ' | head -1
}
scale_eq() { awk -v a="$1" -v b="$2" 'BEGIN { d = a - b; if (d < 0) d = -d; exit !(d < 0.002) }'; }
layer_line() {
    guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
hyprctl layers 2>/dev/null | grep "namespace: wlroots" | head -1
' 10000 "$1"
}
read_osk_geom() { adb shell "run-as $PKG cat files/run/osk.geom 2>/dev/null" | tr -d '\r'; }
read_osk_conf() { adb shell "run-as $PKG cat files/run/osk.conf 2>/dev/null" | tr -d '\r'; }
read_display_conf() { adb shell "run-as $PKG cat files/run/display.conf 2>/dev/null" | tr -d '\r'; }
geom_field() { echo "$1" | sed -n "s/^$2=//p" | head -1; }

say "== setup: clean prefs/display state, start Gate 4.1 session =="
app_intent --ez stop_session true
wait_session_stopped 25 || true
adb shell am force-stop "$PKG"
sleep 1
adb shell "run-as $PKG rm -f shared_prefs/brazo.xml files/run/osk.geom files/run/wvkbd.hidden files/run/display.conf" 2>/dev/null || true
adb shell "rm -f $EXT/*.txt" 2>/dev/null || true
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation 1" >/dev/null
ACTIVE="$(adb shell "run-as $PKG cat files/state/active_image.txt" | tr -d '\r')"
PREVIOUS="$(adb shell "run-as $PKG cat files/state/previous_image.txt" | tr -d '\r')"
VERSION="$(adb shell dumpsys package $PKG | grep -m1 versionName | tr -d '\r' | awk '{print $1}')"
EXPECT_VERSION="${EXPECT_APK_VERSION:-0.6.0-gate4.1}"
echo "active=$ACTIVE previous=$PREVIOUS apk=$VERSION" | tee -a "$LOG"
if [[ "$ACTIVE" == gate4.1-* || "$ACTIVE" == gate4.2-* ]] && [[ "$VERSION" == "versionName=$EXPECT_VERSION" ]]; then
    pass "Gate 4.1 image active ($ACTIVE, previous $PREVIOUS) and APK $EXPECT_VERSION"
else
    fail "expected gate4.1-* image and APK $EXPECT_VERSION (got active=$ACTIVE apk=$VERSION)"
fi
app_intent --ez start_session true --es session_log session.log --es result session-start.txt
if wait_session_ready 250; then sleep 1.5; pass "session ready"; else fail "session ready"; fi

say "== default display state and DISPLAY menu controls =="
RES0="$(monitor_res)"
SCALE0="$(monitor_scale)"
DISP_CONF0="$(read_display_conf)"
echo "default_res=$RES0 default_scale=$SCALE0 display_conf=[$DISP_CONF0]" >> "$EV/01-display.txt"
if [ "$RES0" = "2560x1600" ] && scale_eq "$SCALE0" 1.0; then
    pass "default output is native 2560x1600 at scale 1.0"
else
    fail "default output (res=$RES0 scale=$SCALE0)"
fi
dock_open_menu
ui_xml > "$EV/01-menu.txt"
MENU_OK=1
for label in "DISPLAY" "Resolution" "Scale" "2560×1600" "2240×1400" "1920×1200" \
             "1600×1000" "1280×800" "960×600" "100%" "125%" "133%" "160%" "200%" \
             "Brazo Native" "Keyboard" "Keys"; do
    if ! grep -qF "text=\"$label\"" "$EV/01-menu.txt"; then
        echo "missing display/menu label: $label" | tee -a "$LOG"
        MENU_OK=0
    fi
done
RATIO_OK=1
for r in 2560x1600 2240x1400 1920x1200 1600x1000 1280x800 960x600; do
    w="${r%x*}"; h="${r#*x}"
    [ $((w * 10)) -eq $((h * 16)) ] || RATIO_OK=0
done
if [ "$MENU_OK" = 1 ] && [ "$RATIO_OK" = 1 ]; then
    pass "floating menu exposes DISPLAY resolution (6× 16:10 presets) and scale (100/125/133/160/200%) controls"
else
    fail "DISPLAY menu controls (menu_ok=$MENU_OK ratio_ok=$RATIO_OK)"
fi
shot 01-menu-display

say "== resolution change to 1920x1200 and scaled touch input =="
ui_tap_text "1920×1200"
sleep 3
RES1="$(monitor_res)"
SCALE1="$(monitor_scale)"
CONF1="$(read_display_conf)"
echo "after_res_1920: res=$RES1 scale=$SCALE1 conf=[$CONF1]" >> "$EV/02-resolution.txt"
if [ "$RES1" = "1920x1200" ] && scale_eq "$SCALE1" 1.0 && \
   echo "$CONF1" | grep -q '^WIDTH=1920$' && echo "$CONF1" | grep -q '^HEIGHT=1200$'; then
    pass "resolution preset changes the live guest output to 1920x1200"
else
    fail "resolution preset 1920x1200 (res=$RES1 scale=$SCALE1 conf=$CONF1)"
fi
ui_dump
if grep -qF 'text="Brazo Native"' "$UI_NODES"; then
    pass "floating menu stays open across a live resolution change"
else
    fail "menu closed on resolution change"
fi
shot 02-res-1920-menu
# Enable keyboard at 1920x1200, verify docked geometry and touch scaling.
ui_tap_text "Keyboard"
sleep 2.5
GEOM1="$(read_osk_geom)"
LAYER1="$(layer_line 02-layer-1920.txt)"
echo "1920_geom=$GEOM1" >> "$EV/02-resolution.txt"
echo "1920_layer=$LAYER1" >> "$EV/02-resolution.txt"
if echo "$GEOM1" | grep -q '^x=0$' && echo "$GEOM1" | grep -q '^y=950$' && \
   echo "$GEOM1" | grep -q '^w=1920$' && echo "$GEOM1" | grep -q '^h=250$' && \
   echo "$LAYER1" | grep -q 'xywh: 0 950 1920 250'; then
    pass "docked keyboard geometry follows the 1920x1200 output (0,950 1920x250)"
else
    fail "docked keyboard geometry at 1920x1200 (geom=$GEOM1 layer=$LAYER1)"
fi
ui_tap_desc "Brazo controls"
sleep 0.8
read -r PK_X1 PK_Y1 PK_X2 PK_Y2 < <(ui_bounds_desc "Close keyboard")
echo "close_pill_at_1920=$PK_X1 $PK_Y1 $PK_X2 $PK_Y2" >> "$EV/02-resolution.txt"
if [ -n "$PK_X1" ] && [ "$PK_Y1" -ge 1100 ] && [ "$PK_Y2" -le 1350 ] && [ "$PK_X2" -le 2560 ]; then
    pass "keyboard close pill is mapped onto the scaled docked keyboard top edge"
else
    fail "keyboard close pill mapping at 1920x1200 ($PK_X1 $PK_Y1 $PK_X2 $PK_Y2)"
fi
shot 03-res1920-keyboard
# Touch q on the guest keyboard: guest logical (96,1054) -> tablet screen (128,1406).
adb shell input tap 1000 300
sleep 0.4
shot 03-touch-before
adb shell input tap 128 1406
sleep 0.6
shot 03-touch-after
magick "$SHOTS/03-touch-before.png" -crop 2560x400+0+0 +repage /tmp/opencode/g41-tb.png
magick "$SHOTS/03-touch-after.png" -crop 2560x400+0+0 +repage /tmp/opencode/g41-ta.png
DIFF="$(magick compare -metric AE /tmp/opencode/g41-tb.png /tmp/opencode/g41-ta.png null: 2>&1 | awk '{print $1}')"
DIFF_INT="${DIFF%.*}"
echo "touch_scaled_typing_diff=$DIFF" >> "$EV/02-resolution.txt"
if [ -n "${DIFF_INT:-}" ] && [ "$DIFF_INT" -gt 10 ]; then
    pass "touch coordinates scale with the 1920x1200 output (floating/docked key taps reach wvkbd)"
else
    fail "scaled touch typing did not change Kitty (diff=$DIFF)"
fi

say "== live scale changes at 1920x1200 and native resolution =="
dock_open_menu
ui_tap_text "125%"
sleep 4
RES2="$(monitor_res)"
SCALE2="$(monitor_scale)"
GEOM2="$(read_osk_geom)"
LAYER2="$(layer_line 04-layer-scale125.txt)"
echo "1920_scale125: res=$RES2 scale=$SCALE2 geom=[$GEOM2] layer=$LAYER2" >> "$EV/03-scale.txt"
if [ "$RES2" = "1920x1200" ] && scale_eq "$SCALE2" 1.25 && \
   echo "$GEOM2" | grep -q '^y=710$' && echo "$GEOM2" | grep -q '^w=1536$' && \
   echo "$LAYER2" | grep -q 'xywh: 0 710 1536 250'; then
    pass "live 125% scale on 1920x1200 reflows wvkbd to logical 1536x960 (x=0 y=710 w=1536 h=250)"
else
    fail "live 125% scale at 1920x1200 (res=$RES2 scale=$SCALE2 geom=$GEOM2 layer=$LAYER2)"
fi
shot 04-res1920-scale125
# Back to native resolution at 125%; then exercise every scale preset.
ui_tap_text "2560×1600"
sleep 3
CADENCE_OK=1
for spec in "125%:1.25:2048:1030" "133%:1.3333334:1920:950" "160%:1.6:1600:750" "200%:2.0:1280:550" "100%:1.0:2560:1350"; do
    IFS=: read -r label want_scale want_w want_y <<<"$spec"
    ui_tap_text "$label"
    sleep 3.2
    r="$(monitor_res)"
    s="$(monitor_scale)"
    g="$(read_osk_geom)"
    l="$(layer_line "03-layer-${label%-}.txt")"
    gw="$(geom_field "$g" w)"
    gy="$(geom_field "$g" y)"
    echo "native_scale_$label: res=$r scale=$s geom_w=$gw geom_y=$gy layer=[$l]" >> "$EV/03-scale.txt"
    if [ "$r" != "2560x1600" ] || ! scale_eq "$s" "$want_scale" || \
       [ "$gw" != "$want_w" ] || [ "$gy" != "$want_y" ] || \
       ! echo "$l" | grep -q "xywh: 0 $want_y $want_w 250"; then
        echo "scale preset mismatch $label: res=$r scale=$s geom=$g layer=$l" | tee -a "$LOG"
        CADENCE_OK=0
    fi
done
if [ "$CADENCE_OK" = 1 ]; then
    pass "scale presets 125/133/160/200/100% apply as clean integer divisors on native 2560x1600"
else
    fail "scale preset ladder"
fi
# Resolution ladder at 125%: verify every preset stays 16:10 and keeps scale 1.25.
ui_tap_text "125%"
sleep 3
RESOL_OK=1
for spec in "2560×1600:2560x1600:2048:1030" "2240×1400:2240x1400:1792:870" \
            "1920×1200:1920x1200:1536:710" "1600×1000:1600x1000:1280:550" \
            "1280×800:1280x800:1024:390" "960×600:960x600:768:230"; do
    IFS=: read -r label want_res want_w want_y <<<"$spec"
    ui_tap_text "$label"
    sleep 3.2
    r="$(monitor_res)"
    s="$(monitor_scale)"
    g="$(read_osk_geom)"
    l="$(layer_line "03-rlayer-${want_res}.txt")"
    gw="$(geom_field "$g" w)"
    gy="$(geom_field "$g" y)"
    echo "res_$label: res=$r scale=$s geom_w=$gw geom_y=$gy layer=[$l]" >> "$EV/03-scale.txt"
    if [ "$r" != "$want_res" ] || ! scale_eq "$s" 1.25 || \
       [ "$gw" != "$want_w" ] || [ "$gy" != "$want_y" ] || \
       ! echo "$l" | grep -q "xywh: 0 $want_y $want_w 250"; then
        echo "resolution preset mismatch $label: res=$r scale=$s geom=$g layer=$l" | tee -a "$LOG"
        RESOL_OK=0
    fi
done
if [ "$RESOL_OK" = 1 ]; then
    pass "all six resolution presets keep scale 1.25 and update output/wvkbd geometry cleanly"
else
    fail "resolution preset ladder at scale 1.25"
fi

say "== combined 1920x1200 @ 133% and floating keyboard mapping =="
ui_tap_text "1920×1200"
sleep 3
ui_tap_text "133%"
sleep 4
RESC="$(monitor_res)"
SCALEC="$(monitor_scale)"
GEOMC="$(read_osk_geom)"
LAYERC="$(layer_line 05-layer-combo.txt)"
echo "combo: res=$RESC scale=$SCALEC geom=[$GEOMC] layer=$LAYERC" >> "$EV/04-combo.txt"
if [ "$RESC" = "1920x1200" ] && scale_eq "$SCALEC" 1.3333334 && \
   echo "$GEOMC" | grep -q '^y=650$' && echo "$GEOMC" | grep -q '^w=1440$' && \
   echo "$LAYERC" | grep -q 'xywh: 0 650 1440 250'; then
    pass "combined 1920x1200 @ 133% gives logical 1440x900 and full-width wvkbd geometry"
else
    fail "combined resolution/scale (res=$RESC scale=$SCALEC geom=$GEOMC layer=$LAYERC)"
fi
shot 05-combo-docked
ui_tap_text "Floating"
sleep 3
GEOMF="$(read_osk_geom)"
LAYERF="$(layer_line 05-layer-floating.txt)"
FX="$(geom_field "$GEOMF" x)"
FY="$(geom_field "$GEOMF" y)"
FW="$(geom_field "$GEOMF" w)"
FH="$(geom_field "$GEOMF" h)"
echo "combo_floating: geom=[$GEOMF] layer=$LAYERF" >> "$EV/04-combo.txt"
if echo "$GEOMF" | grep -q '^float=1$' && [ "$FW" = "1036" ] && [ "$FH" = "250" ] && \
   echo "$LAYERF" | grep -q "xywh: $FX $FY 1036 250"; then
    pass "floating keyboard at 1920x1200 @ 133% uses logical geometry ($FX,$FY 1036x250)"
else
    fail "floating keyboard geometry at combo (geom=$GEOMF layer=$LAYERF)"
fi
ui_tap_desc "Brazo controls"
sleep 0.6
read -r MV_X1 MV_Y1 MV_X2 MV_Y2 < <(ui_bounds_desc "Move floating keyboard")
read -r CL_X1 CL_Y1 CL_X2 CL_Y2 < <(ui_bounds_desc "Close keyboard")
# Logical output is 1440x900 -> screen scale 2560/1440 = 16/9.
WANT_CX="$(awk -v x="$FX" -v w="$FW" 'BEGIN { printf "%d", (x + w / 2.0) * 2560.0 / 1440.0 }')"
WANT_KB_TOP="$(awk -v y="$FY" 'BEGIN { printf "%d", y * 1600.0 / 900.0 }')"
GOT_CX=$(( (MV_X1 + CL_X2) / 2 ))
echo "combo_handle: move=$MV_X1 $MV_Y1 $MV_X2 $MV_Y2 close=$CL_X1 $CL_Y1 $CL_X2 $CL_Y2 want_cx=$WANT_CX kb_top=$WANT_KB_TOP" >> "$EV/04-combo.txt"
if [ -n "$MV_X1" ] && [ -n "$CL_X1" ] && \
   [ $(( GOT_CX - WANT_CX )) -ge -6 ] && [ $(( GOT_CX - WANT_CX )) -le 6 ] && \
   [ "$MV_Y2" -le "$WANT_KB_TOP" ] && [ "$CL_Y2" -le "$WANT_KB_TOP" ]; then
    pass "floating keyboard move/close handle maps to the scaled keyboard top edge"
else
    fail "floating handle mapping at combo (got_cx=$GOT_CX want=$WANT_CX handle_y2=$MV_Y2 kb_top=$WANT_KB_TOP)"
fi
shot 05-combo-floating
# Drag the move handle; geometry/FIFO must be in logical (1440x900) coordinates.
adb shell input swipe $(( (MV_X1 + MV_X2) / 2 )) $(( (MV_Y1 + MV_Y2) / 2 )) 700 500 700
sleep 1
GEOMM="$(read_osk_geom)"
LAYERM="$(layer_line 05-layer-floating-moved.txt)"
CONFM="$(read_osk_conf)"
MX="$(geom_field "$GEOMM" x)"
MY="$(geom_field "$GEOMM" y)"
echo "combo_moved: geom=[$GEOMM] layer=$LAYERM conf=[$CONFM]" >> "$EV/04-combo.txt"
if [ -n "$MX" ] && [ -n "$MY" ] && { [ "$MX" != "$FX" ] || [ "$MY" != "$FY" ]; } && \
   echo "$LAYERM" | grep -q "xywh: $MX $MY 1036 250" && \
   echo "$CONFM" | grep -q "^FLOAT_X=$MX$" && echo "$CONFM" | grep -q "^FLOAT_Y=$MY$"; then
    pass "dragging the floating handle writes logical coordinates and persists ($MX,$MY)"
else
    fail "floating handle drag at combo (geom=$GEOMM layer=$LAYERM conf=$CONFM)"
fi
# Focus Kitty and tap a floating key using the combined logical->screen mapping.
adb shell input tap 900 250
sleep 0.4
shot 05-touch-before
QX="$(awk -v x="$MX" -v w="$FW" 'BEGIN { printf "%d", (x + w / 20.0) * 2560.0 / 1440.0 }')"
QY="$(awk -v y="$MY" -v h="$FH" 'BEGIN { printf "%d", (y + h * 5.0 / 12.0) * 1600.0 / 900.0 }')"
adb shell input tap "$QX" "$QY"
sleep 0.6
shot 05-touch-after
magick "$SHOTS/05-touch-before.png" -crop 2560x400+0+0 +repage /tmp/opencode/g41-cb.png
magick "$SHOTS/05-touch-after.png" -crop 2560x400+0+0 +repage /tmp/opencode/g41-ca.png
DIFF2="$(magick compare -metric AE /tmp/opencode/g41-cb.png /tmp/opencode/g41-ca.png null: 2>&1 | awk '{print $1}')"
DIFF2_INT="${DIFF2%.*}"
echo "combo_touch_tap=$QX,$QY diff=$DIFF2" >> "$EV/04-combo.txt"
if [ -n "${DIFF2_INT:-}" ] && [ "$DIFF2_INT" -gt 10 ]; then
    pass "touch on the combined-resolution/scaled floating keyboard types into Kitty"
else
    fail "combined scaled touch tap failed (diff=$DIFF2)"
fi

say "== persistence across session restart and app relaunch =="
dock_open_menu
ui_tap_text "Docked"
sleep 3
ui_tap_text "1600×1000"
sleep 3
ui_tap_text "125%"
sleep 4
RESP="$(monitor_res)"
SCALEP="$(monitor_scale)"
echo "before_restart: res=$RESP scale=$SCALEP conf=[$(read_display_conf)]" >> "$EV/05-persist.txt"
if [ "$RESP" = "1600x1000" ] && scale_eq "$SCALEP" 1.25; then
    pass "selected 1600x1000 @ 125% applied before restart"
else
    fail "pre-restart settings (res=$RESP scale=$SCALEP)"
fi
adb shell input keyevent KEYCODE_ESCAPE
app_intent --ez stop_session true
wait_session_stopped 25 || true
adb shell am force-stop "$PKG"
sleep 1
app_intent --ez start_session true --es session_log session.log --es result session-start2.txt
if wait_session_ready 250; then sleep 1.5; pass "session restarted after force-stop"; else fail "session restart"; fi
RESR="$(monitor_res)"
SCALER="$(monitor_scale)"
CONFR="$(read_display_conf)"
echo "after_restart: res=$RESR scale=$SCALER conf=[$CONFR]" >> "$EV/05-persist.txt"
if [ "$RESR" = "1600x1000" ] && scale_eq "$SCALER" 1.25 && \
   echo "$CONFR" | grep -q '^SCALE=1.25$'; then
    pass "resolution and scale persist across clean stop + app relaunch (1600x1000 @ 125%)"
else
    fail "persistence after restart (res=$RESR scale=$SCALER conf=$CONFR)"
fi
shot 06-restarted
dock_open_menu
ui_tap_text "Keyboard"
sleep 2.5
GEOMR="$(read_osk_geom)"
LAYERR="$(layer_line 05-layer-restarted-keyboard.txt)"
echo "restarted_keyboard_geom=[$GEOMR] layer=$LAYERR" >> "$EV/05-persist.txt"
if echo "$GEOMR" | grep -q '^w=1280$' && echo "$GEOMR" | grep -q '^y=550$' && \
   echo "$GEOMR" | grep -q '^h=250$' && echo "$LAYERR" | grep -q 'xywh: 0 550 1280 250'; then
    pass "wvkbd restarts with geometry matching the restored 1600x1000 @ 125% logical output"
else
    fail "restarted keyboard geometry (geom=$GEOMR layer=$LAYERR)"
fi

say "== reset display mode to native 2560x1600 @ 100% =="
ui_tap_text "2560×1600"
sleep 3
ui_tap_text "100%"
sleep 4
RESZ="$(monitor_res)"
SCALEZ="$(monitor_scale)"
GEOMZ="$(read_osk_geom)"
echo "reset: res=$RESZ scale=$SCALEZ geom=[$GEOMZ]" >> "$EV/05-persist.txt"
if [ "$RESZ" = "2560x1600" ] && scale_eq "$SCALEZ" 1.0 && \
   echo "$GEOMZ" | grep -q '^w=2560$' && echo "$GEOMZ" | grep -q '^y=1350$'; then
    pass "display mode resets cleanly to native 2560x1600 @ 100%"
else
    fail "reset to native display mode (res=$RESZ scale=$SCALEZ geom=$GEOMZ)"
fi
shot 07-reset-native
adb shell input keyevent KEYCODE_ESCAPE
app_intent --ez stop_session true
wait_session_stopped 20 || true

say "== summary =="
PASS_COUNT="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAIL_COUNT="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "PASS=$PASS_COUNT FAIL=$FAIL_COUNT" | tee -a "$SUMMARY" "$LOG"
[ "$FAIL_COUNT" = 0 ]
