#!/usr/bin/env bash
# Gate 4.2 presentation-sync regression test on the connected Redmi tablet.
# Verifies the nested Wayland/SHM presentation path no longer shows frames one
# render late:
#   1. fuzzel filter updates on the same key frame instead of staying stale;
#   2. Kitty (cursor blink disabled) shows a typed key without a catch-up frame;
#   3. a floating wvkbd shown for the first time renders its keys immediately.
# usage: tools/device-gate4-presentation-sync.sh [evidence_dir]
set -u

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-25-gate4-presentation-sync-evidence/functional}"
SHOTS="$EV/screenshots"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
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
guest() { "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g42-guest.txt}" 2>&1 | tee -a "$LOG"; }
guest_out() {
    "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g42-guest.txt}" 2>&1 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tee -a "$LOG"
}
guest_env() { guest "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g42-guest.txt}"; }
guest_env_out() { guest_out "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g42-guest.txt}"; }
app_intent() { adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true; }

HYPR='export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr 2>/dev/null | head -1); '

UI_XML=/tmp/opencode/g42-ui.xml
UI_NODES=/tmp/opencode/g42-ui.nodes
ui_dump() {
    adb shell uiautomator dump /data/local/tmp/brazo-ui.xml >/dev/null 2>&1 || true
    adb shell cat /data/local/tmp/brazo-ui.xml > "$UI_XML" 2>/dev/null || true
    tr '>' '\n' < "$UI_XML" > "$UI_NODES"
}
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
dock_open_menu() { ui_tap_desc "Brazo controls" && sleep 0.7 && ui_dump; }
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
kill_guest() { # needle: terminate guest processes whose argv contains needle
    local needle="$1"
    guest_env "python3 - <<'PY'
import os, signal
needle = '''$needle'''
me = os.getpid()
for name in os.listdir('/proc'):
    if not name.isdigit():
        continue
    pid = int(name)
    if pid == me:
        continue
    try:
        raw = open('/proc/%d/cmdline' % pid, 'rb').read()
    except Exception:
        continue
    toks = [t.decode('utf-8', 'replace') for t in raw.split(b'\0') if t]
    if any(needle in t for t in toks):
        try:
            os.kill(pid, signal.SIGTERM)
        except Exception:
            pass
PY
sleep 0.4" 10000 kill-guest.txt >/dev/null 2>&1 || true
}
read_osk_geom() { adb shell "run-as $PKG cat files/run/osk.geom 2>/dev/null" | tr -d '\r'; }
read_osk_conf() { adb shell "run-as $PKG cat files/run/osk.conf 2>/dev/null" | tr -d '\r'; }
geom_field() { echo "$1" | sed -n "s/^$2=//p" | head -1; }
layer_line() {
    guest_env_out "${HYPR}hyprctl layers 2>/dev/null | grep \"namespace: $1\" | head -1" 10000 "$2"
}
wait_layer_name() { # namespace timeout_s
    local ns="$1" t="${2:-10}" i line
    for ((i=0; i<t*5; i++)); do
        line="$(layer_line "$ns" "$ns-layer.txt" | tr -d '\r')"
        [ -n "$line" ] && { echo "$line"; return 0; }
        sleep 0.2
    done
    return 1
}
crop_diff() { # img1 img2 WxH+X+Y
    magick "$1" -crop "$3" +repage /tmp/opencode/g42-a.png
    magick "$2" -crop "$3" +repage /tmp/opencode/g42-b.png
    magick compare -metric AE /tmp/opencode/g42-a.png /tmp/opencode/g42-b.png null: 2>&1 | awk '{print $1}'
}
dark_ratio() { # img x y w h -> fraction of dark pixels (0..1)
    magick "$1" -crop "${4}x${5}+${2}+${3}" +repage -colorspace gray -threshold 70% \
        -format '%[fx:1-mean]' info:
}
stddev_crop() { # img x y w h
    magick "$1" -crop "${4}x${5}+${2}+${3}" +repage -colorspace gray \
        -format '%[fx:standard_deviation]' info:
}

say "== setup: stop old session, clean prefs, start Gate 4 session =="
app_intent --ez stop_session true
wait_session_stopped 25 || true
adb shell am force-stop "$PKG"
sleep 1
adb shell "run-as $PKG rm -f shared_prefs/brazo.xml files/run/osk.geom files/run/wvkbd.hidden files/run/display.conf" 2>/dev/null || true
adb shell "rm -f $EXT/*.txt" 2>/dev/null || true
adb shell "input keyevent KEYCODE_WAKEUP" >/dev/null 2>&1 || true
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation 1" >/dev/null
ACTIVE="$(adb shell "run-as $PKG cat files/state/active_image.txt" | tr -d '\r')"
PREVIOUS="$(adb shell "run-as $PKG cat files/state/previous_image.txt 2>/dev/null" | tr -d '\r')"
VERSION="$(adb shell dumpsys package $PKG | grep -m1 versionName | tr -d '\r' | awk '{print $1}')"
echo "active=$ACTIVE previous=$PREVIOUS apk=$VERSION" | tee -a "$LOG"
echo "active=$ACTIVE previous=$PREVIOUS apk_version=$VERSION" > "$EV/active-image.txt"
app_intent --ez start_session true --es session_log session.log --es result session-start.txt
if wait_session_ready 250; then sleep 1.5; pass "session ready"; else fail "session ready"; fi

say "== fuzzel: display updates on the same key frame =="
# Remove the startup Kitty so its cursor blink cannot generate catch-up frames.
kill_guest "/usr/bin/kitty"
kill_guest "/usr/bin/fuzzel"
guest_env "${HYPR}cat > /tmp/brazo-run/sync-fuzzel.sh <<'SH'
#!/bin/sh
exec fuzzel
SH
chmod +x /tmp/brazo-run/sync-fuzzel.sh
hyprctl dispatch \"hl.dsp.exec_cmd(\\\"/tmp/brazo-run/sync-fuzzel.sh\\\")\"" 10000 01-fuzzel-launch.txt >/dev/null 2>&1
LAYER="$(wait_layer_name launcher 8 | tr -d '\r' || true)"
echo "layer=$LAYER" > "$EV/01-fuzzel.txt"
if [ -z "$LAYER" ]; then
    fail "fuzzel layer appeared"
else
    read -r FX FY FW FH < <(echo "$LAYER" | sed -n 's/.*xywh: \([0-9-]*\) \([0-9-]*\) \([0-9]*\) \([0-9]*\).*/\1 \2 \3 \4/p')
    echo "fuzzel_xywh=$FX $FY $FW $FH" >> "$EV/01-fuzzel.txt"
    sleep 0.5
    shot 01-fuzzel-before
    # The list area is below the input row and inset from the rounded border.
    LX=$((FX + FW / 10))
    LY=$((FY + FH * 22 / 100))
    LW=$((FW - FW / 5))
    LH=$((FH - FH * 22 / 100 - 8))
    BEFORE="$(dark_ratio "$SHOTS/01-fuzzel-before.png" "$LX" "$LY" "$LW" "$LH")"
    adb shell input keyevent KEYCODE_Q
    sleep 0.35
    shot 01-fuzzel-after-q
    AFTER="$(dark_ratio "$SHOTS/01-fuzzel-after-q.png" "$LX" "$LY" "$LW" "$LH")"
    WIN_MEAN="$(magick "$SHOTS/01-fuzzel-after-q.png" -crop "${FW}x${FH}+${FX}+${FY}" +repage -format '%[fx:mean]' info: 2>/dev/null || echo 0)"
    echo "fuzzel_list_dark_ratio_before=$BEFORE after_q=$AFTER window_mean=$WIN_MEAN list=${LW}x${LH}+${LX}+${LY}" >> "$EV/01-fuzzel.txt"
    # Filtering to "q" empties the list; the window must be rendered and the
    # displayed list must already be empty on that key frame.
    if awk -v a="$AFTER" -v m="$WIN_MEAN" 'BEGIN { exit !(m > 0.5 && a < 0.004) }'; then
        pass "fuzzel filter updates visually on the key frame (list dark ratio $BEFORE -> $AFTER, window mean $WIN_MEAN)"
    else
        fail "fuzzel display stayed stale after filter key (list dark ratio $BEFORE -> $AFTER, window mean $WIN_MEAN)"
    fi
    adb shell input keyevent KEYCODE_ESCAPE
    sleep 0.4
fi

say "== Kitty: typed key is visible immediately (cursor blink disabled) =="
kill_guest "/usr/bin/kitty"
guest_env "${HYPR}cat > /tmp/brazo-run/sync-kitty.sh <<'SH'
#!/bin/sh
exec kitty --override cursor_blink_interval=0 --title SYNC_KITTY
SH
chmod +x /tmp/brazo-run/sync-kitty.sh
hyprctl dispatch \"hl.dsp.exec_cmd(\\\"/tmp/brazo-run/sync-kitty.sh\\\")\"" 10000 02-kitty-launch.txt >/dev/null 2>&1
KGEO=""
for i in $(seq 1 50); do
    KGEO="$(guest_env_out "${HYPR}hyprctl clients -j 2>/dev/null" 10000 02-kitty-clients.txt | python3 -c '
import json,sys
try: data=json.load(sys.stdin)
except Exception: sys.exit(0)
for c in data:
    if "SYNC_KITTY" in (c.get("title") or ""):
        x,y=c.get("at",[0,0]); w,h=c.get("size",[0,0])
        print(x,y,w,h); break
' 2>/dev/null | tr -d '\r' | head -1)"
    [ -n "$KGEO" ] && break
    sleep 0.2
done
echo "kitty_geom=$KGEO" > "$EV/02-kitty.txt"
if [ -z "$KGEO" ]; then
    fail "Kitty window SYNC_KITTY appeared"
else
    read -r KX KY KW KH < <(echo "$KGEO")
    # Focus the window and wait for a stable frame.
    adb shell input tap $((KX + KW / 2)) $((KY + KH / 2))
    sleep 0.8
    ACTIVE_WIN="$(guest_env_out "${HYPR}hyprctl activewindow -j 2>/dev/null" 10000 02-activewindow.txt | python3 -c 'import json,sys
try: d=json.load(sys.stdin); print((d.get("title") or "")+" | "+(d.get("class") or ""))
except Exception: pass' | tr -d '\r')"
    echo "active_window=$ACTIVE_WIN" >> "$EV/02-kitty.txt"
    shot 02-kitty-before
    PW=$(( KW > 1400 ? 1400 : KW - 20 ))
    KCROP="${PW}x220+$((KX + 10))+$((KY + 10))"
    adb shell input keyevent KEYCODE_X
    sleep 0.45
    shot 02-kitty-after-x
    DIFF_X="$(crop_diff "$SHOTS/02-kitty-before.png" "$SHOTS/02-kitty-after-x.png" "$KCROP" | awk '{print $1}')"
    DIFF_X="${DIFF_X%.*}"
    adb shell input keyevent KEYCODE_Y
    sleep 0.45
    shot 02-kitty-after-y
    DIFF_Y="$(crop_diff "$SHOTS/02-kitty-after-x.png" "$SHOTS/02-kitty-after-y.png" "$KCROP" | awk '{print $1}')"
    DIFF_Y="${DIFF_Y%.*}"
    echo "kitty_x_diff=$DIFF_X kitty_y_diff=$DIFF_Y crop=$KCROP" >> "$EV/02-kitty.txt"
    tesseract "$SHOTS/02-kitty-after-y.png" stdout 2>/dev/null | tr '\n' ' ' | head -c 400 > "$EV/02-kitty-ocr.txt" || true
    if [ -n "${DIFF_X:-}" ] && [ "$DIFF_X" -gt 20 ] && [ -n "${DIFF_Y:-}" ] && [ "$DIFF_Y" -gt 20 ]; then
        pass "Kitty shows each typed key on the same frame (diff x=$DIFF_X px, y=$DIFF_Y px)"
    else
        fail "Kitty display did not show a typed key immediately (diff x=${DIFF_X:-0} px, y=${DIFF_Y:-0} px)"
    fi
    kill_guest "/usr/bin/kitty"
fi

say "== floating wvkbd: first show renders keys immediately =="
# Configure floating keyboard once through the real UI, then restart the
# session so the next Keyboard toggle is a first-show floating keyboard.
dock_open_menu
ui_tap_text "Keyboard"
sleep 2.5
ui_tap_text "Floating"
sleep 2.5
ui_tap_desc "Brazo controls"
sleep 0.5
CONF_SETUP="$(read_osk_conf)"
echo "configured_conf=[$CONF_SETUP]" > "$EV/03-floating-osk.txt"
app_intent --ez stop_session true
wait_session_stopped 25 || true
sleep 1
adb shell "run-as $PKG rm -f files/run/osk.geom files/run/wvkbd.hidden" 2>/dev/null || true
app_intent --ez start_session true --es session_log session.log --es result session-start-2.txt
if wait_session_ready 250; then sleep 1.2; else fail "session ready for floating keyboard test"; fi
# Kill the startup Kitty so no cursor blink can trigger an extra render while
# we measure the floating keyboard's first frame.
kill_guest "/usr/bin/kitty"
# Open the menu, cache the Keyboard and edge-dock button bounds.
dock_open_menu
ui_dump
KB_BOUNDS="$(ui_bounds_text "Keyboard")"
DOCK_BOUNDS="$(ui_bounds_desc "Brazo controls")"
if [ -z "$KB_BOUNDS" ] || [ -z "$DOCK_BOUNDS" ]; then
    fail "keyboard/dock controls found in menu"
else
    # Start the floating keyboard and immediately close the Android menu
    # overlay so the keyboard area is visible, without any guest input.
    tap_bounds $KB_BOUNDS
    tap_bounds $DOCK_BOUNDS
    GEOM=""
    for i in $(seq 1 60); do
        GEOM="$(read_osk_geom)"
        echo "$GEOM" | grep -q '^x=' && break
        sleep 0.1
    done
    # Give wvkbd time to map and draw its first frame; nothing else redraws
    # the guest desktop while Kitty is absent.
    sleep 0.45
    shot 03-floating-first
    # Force an extra output render without changing the keyboard content: a
    # screencopy request makes Hyprland render an output frame.
    guest_env "${HYPR}grim /tmp/brazo-run/sync-extra.png >/dev/null 2>&1; rm -f /tmp/brazo-run/sync-extra.png" 10000 03-extra-grim.txt >/dev/null 2>&1 || true
    sleep 0.45
    shot 03-floating-after-extra
    LAYER_F="$(wait_layer_name wlroots 8 | tr -d '\r' || true)"
    echo "first_show_geom=[$GEOM]" >> "$EV/03-floating-osk.txt"
    echo "first_show_layer=$LAYER_F" >> "$EV/03-floating-osk.txt"
    if [ -z "$GEOM" ] || [ -z "$LAYER_F" ]; then
        fail "floating keyboard appeared"
    else
        OX="$(geom_field "$GEOM" x)"; OY="$(geom_field "$GEOM" y)"
        OW="$(geom_field "$GEOM" w)"; OH="$(geom_field "$GEOM" h)"
        echo "first_show_xywh=$OX $OY $OW $OH" >> "$EV/03-floating-osk.txt"
        STDEV="$(stddev_crop "$SHOTS/03-floating-first.png" "$OX" "$OY" "$OW" "$OH")"
        magick "$SHOTS/03-floating-first.png" -crop "${OW}x${OH}+${OX}+${OY}" +repage /tmp/opencode/g42-osk-first.png
        OCR_FIRST="$(tesseract /tmp/opencode/g42-osk-first.png stdout 2>/dev/null | tr '\n' ' ' | head -c 300 || true)"
        STDEV_EXTRA="$(stddev_crop "$SHOTS/03-floating-after-extra.png" "$OX" "$OY" "$OW" "$OH")"
        OCR_EXTRA="$(tesseract "$SHOTS/03-floating-after-extra.png" stdout 2>/dev/null | tr '\n' ' ' | head -c 300 || true)"
        magick "$SHOTS/03-floating-after-extra.png" -crop "${OW}x${OH}+${OX}+${OY}" +repage /tmp/opencode/g42-osk-extra.png
        OCR_CROP="$(tesseract /tmp/opencode/g42-osk-extra.png stdout 2>/dev/null | tr '\n' ' ' | head -c 120 || true)"
        DIFF_F="$(crop_diff "$SHOTS/03-floating-first.png" "$SHOTS/03-floating-after-extra.png" "${OW}x${OH}+${OX}+${OY}" | awk '{print $1}')"
        DIFF_F="${DIFF_F%.*}"
        TOTAL=$((OW * OH))
        echo "first_show_stddev=$STDEV extra_stddev=$STDEV_EXTRA diff_vs_extra=$DIFF_F total_px=$TOTAL" >> "$EV/03-floating-osk.txt"
        echo "ocr_first=$OCR_FIRST" >> "$EV/03-floating-osk.txt"
        echo "ocr_extra=$OCR_EXTRA" >> "$EV/03-floating-osk.txt"
        echo "ocr_keyboard_crop=$OCR_CROP" >> "$EV/03-floating-osk.txt"
        if [ -n "${DIFF_F:-}" ] && [ -n "${STDEV:-}" ] && \
           awk -v d="$DIFF_F" -v t="$TOTAL" -v s="$STDEV" 'BEGIN { exit !(s > 0.02 && d < t * 0.02) }'; then
            pass "floating keyboard first show already renders keys (stddev=$STDEV, diff vs extra frame=$DIFF_F px)"
        else
            fail "floating keyboard first show was stale/blank (stddev=$STDEV, diff vs extra frame=${DIFF_F:-?} of $TOTAL px)"
        fi
    fi
fi

say "== summary =="
PASS_COUNT="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAIL_COUNT="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "PASS=$PASS_COUNT FAIL=$FAIL_COUNT" | tee -a "$SUMMARY" "$LOG"
app_intent --ez stop_session true
wait_session_stopped 20 || true
[ "$FAIL_COUNT" = 0 ]
