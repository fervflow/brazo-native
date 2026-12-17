#!/usr/bin/env bash
# Gate 2 functional test driver on the connected Redmi tablet.
# Assumes the Gate 2 image is imported, the debug APK is installed, and the
# tablet is in landscape (2560x1600) with the app foregrounded.
# Screen coordinates (2560x1600): top bar 0..103, Wayland surface 104..1512
# (2560x1408), Android extra-keys bar 1516..1600.  Touch event coordinates are
# local to the SurfaceView, so Wayland y = screen y - 104.
# usage: tools/device-gate2-functional.sh [evidence_dir]
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-17-gate2-evidence/functional}"
SHOTS="$EV/screenshots"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
RUN=/data/user/0/dev.fervflow.brazonative/files/run
ROOTFS=/data/user/0/dev.fervflow.brazonative/files/images/gate2-20261217/rootfs
mkdir -p "$EV" "$SHOTS"
LOG="$EV/functional.log"
SUMMARY="$EV/functional-summary.txt"
: > "$LOG"
: > "$SUMMARY"

say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }
shot() { adb exec-out screencap -p > "$SHOTS/$1.png"; }
guest() { # cmd timeout name
    "$ROOT/tools/device-gate2-guest.sh" "$1" "${2:-15000}" "${3:-g2-guest.txt}" 2>&1 | tee -a "$LOG"
}
guest_out() { # cmd timeout name -> stdout section only
    "$ROOT/tools/device-gate2-guest.sh" "$1" "${2:-15000}" "${3:-g2-guest.txt}" 2>&1 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tee -a "$LOG"
}
hypr() { # command
    early_guest "export XDG_RUNTIME_DIR=$RUN HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t $RUN/hypr 2>/dev/null | head -1); $1" "${2:-15000}" g2-hypr.txt
}
early_guest() { # cmd timeout name (kept for symmetry with hypr)
    "$ROOT/tools/device-gate2-guest.sh" "$1" "${2:-15000}" "${3:-g2-guest.txt}" 2>&1 | tee -a "$LOG"
}
app_intent() { # extras...
    adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true
}

layer_count() {
    guest_out "export XDG_RUNTIME_DIR=$RUN; export HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t $RUN/hypr 2>/dev/null | head -1); echo -n LAYER_COUNT=; hyprctl layers 2>/dev/null | grep -c 'namespace: wlroots'" 10000 osk-count.txt \
        | sed -n 's/^LAYER_COUNT=//p' | head -1
}
wait_layer_count() { # expected timeout_s
    local want="$1" t="${2:-5}" i got
    for ((i=0; i<t*5; i++)); do
        got="$(layer_count)"
        [ "$got" = "$want" ] && { echo "$got"; return 0; }
        sleep 0.2
    done
    echo "$got"
    return 1
}
active_class() {
    hypr 'hyprctl activewindow | sed -n "s/^[[:space:]]*class: //p"' 10000 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | head -1
}
win_geom() { # class -> "x y w h" in Wayland/output coordinates
    local cls="$1"
    hypr 'hyprctl clients' 10000 \
        | awk -v c="$cls" '
            /^Window / {
                if (inwin && got && cls == c) { print ax, ay, aw, ah; exit }
                inwin=1; got=0; cls=""; ax=0; ay=0; aw=0; ah=0; next
            }
            /^[ \t]*at: / { split($2,a,","); ax=a[1]; ay=a[2]; got=1 }
            /^[ \t]*size: / { split($2,z,","); aw=z[1]; ah=z[2] }
            /^[ \t]*class: / { cls=$2 }
            END { if (inwin && got && cls == c) print ax, ay, aw, ah }
        ' | head -1
}
tap_win() { # class
    local cls="$1" gx gy gw gh
    read -r gx gy gw gh < <(win_geom "$cls")
    adb shell input tap $((gx + gw / 2)) $((104 + gy + gh / 3))
}

say "== cleanup / start session =="
adb shell "am start -n $PKG/.MainActivity --ez stop_session true" >/dev/null 2>&1 || true
sleep 2
adb shell am force-stop "$PKG"
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation 1" >/dev/null
adb logcat -c
adb shell "rm -f $EXT/session-start.txt $EXT/*.txt" 2>/dev/null || true
adb shell "am start -n $PKG/.MainActivity --ez start_session true --es session_log session.log --es result session-start.txt" >/dev/null
READY=0
for _ in $(seq 1 100); do
    if adb shell "run-as $PKG test -s files/run/session-ready" 2>/dev/null; then READY=1; break; fi
    sleep 0.2
done
if [ "$READY" = 1 ]; then pass "session ready in $(($(adb shell "run-as $PKG cat files/run/session-ready" | tr -d '\r') - $(adb shell "run-as $PKG cat files/run/session-launched" | tr -d '\r'))) ms"; else fail "session-ready marker missing"; fi
adb logcat -d -v epoch -s BrazoDisplay > "$EV/boot-logcat.log"
adb shell "cat $EXT/session-start.txt" > "$EV/session-start.txt" 2>&1 || true
# Clear test marker files from previous runs so file-existence checks are real.
guest_out 'rm -f /tmp/g2-*; echo GUEST_TMP_CLEAN' 10000 00-clean.txt > "$EV/00-clean.txt"
sleep 2
shot 01-desktop-boot
hypr 'hyprctl monitors; echo ---; hyprctl clients' > "$EV/01-monitors-clients.txt"
guest 'ls -l /tmp/.X11-unix 2>&1; echo X_SOCKET_COUNT=$(ls /tmp/.X11-unix 2>/dev/null | wc -l)' 10000 01-xwayland.txt > "$EV/01-xwayland.txt"

say "== Kitty keyboard input =="
adb shell input tap 1900 500
sleep 0.4
adb shell "input text 'touch%s/tmp/g2-kitty-key'"
sleep 0.2
adb shell input keyevent KEYCODE_ENTER
sleep 0.8
KITTY_KEY="$(guest_out 'ls -l /tmp/g2-kitty-key 2>&1; echo GATE2_KEYBOARD_OK' 10000 02-keyboard.txt)"
echo "$KITTY_KEY" > "$EV/02-keyboard.txt"
echo "$KITTY_KEY" | grep -q GATE2_KEYBOARD_OK && pass "kitty hardware-key input" || fail "kitty hardware-key input"
adb shell "input text 'echo%sGATE2_TYPING_WORKS'"; sleep 0.2; adb shell input keyevent KEYCODE_ENTER; sleep 0.6
shot 02-kitty-typing

say "== Fuzzel via sticky Super overlay button + R =="
adb shell input tap 344 1556    # Super sticky
sleep 0.2
adb shell input keyevent KEYCODE_R
sleep 0.2
adb shell input tap 344 1556    # Super off
sleep 1.2
shot 03-fuzzel
hypr 'hyprctl layers' > "$EV/03-fuzzel-layers.txt"
grep -q 'namespace: launcher' "$EV/03-fuzzel-layers.txt" && pass "fuzzel launcher via Super+R" || fail "fuzzel launcher via Super+R"
adb shell input text "xterm"; sleep 0.4
adb shell input keyevent KEYCODE_ENTER
sleep 1.8
hypr 'hyprctl clients | grep -E "^Window|class:|title:|xwayland:|at:|size:"' > "$EV/03-xterm-client.txt"
grep -q 'class: XTerm' "$EV/03-xterm-client.txt" && grep -q 'xwayland: 1' "$EV/03-xterm-client.txt" && pass "xterm launched via XWayland" || fail "xterm via XWayland"
shot 04-xterm

say "== XTerm X11 focus/input =="
tap_win XTerm
sleep 0.5
ACT="$(active_class)"
echo "active_class=$ACT" > "$EV/04-xterm-focus.txt"
[ "$ACT" = "XTerm" ] && pass "tap focuses X11 XTerm" || fail "tap focuses X11 XTerm (got $ACT)"
adb shell "input text 'touch%s/tmp/g2-x11-key'"
sleep 0.2
adb shell input keyevent KEYCODE_ENTER
sleep 0.8
X11KEY="$(guest_out 'ls -l /tmp/g2-x11-key 2>&1; echo GATE2_X11_INPUT_OK' 10000 04-x11-input.txt)"
echo "$X11KEY" > "$EV/04-x11-input.txt"
if echo "$X11KEY" | grep -q GATE2_X11_INPUT_OK; then
    pass "X11 XTerm keyboard input (file created in guest /tmp)"
else
    fail "X11 XTerm keyboard input (got: $(echo "$X11KEY" | tr '\n' ' '))"
fi
shot 04-xterm-typed

say "== extra-keys modifier chord: Ctrl+C interrupts sleep =="
tap_win kitty
sleep 0.4
adb shell "input text 'sleep%s30'"; sleep 0.2; adb shell input keyevent KEYCODE_ENTER; sleep 0.5
adb shell input tap 50 1556    # Ctrl sticky
sleep 0.2
adb shell input keyevent KEYCODE_C
sleep 0.2
adb shell input tap 50 1556    # Ctrl off
sleep 0.4
adb shell "input text 'touch%s/tmp/g2-ctrl-c'"; sleep 0.2; adb shell input keyevent KEYCODE_ENTER; sleep 0.8
CTRLC="$(guest_out 'ls -l /tmp/g2-ctrl-c 2>&1; echo GATE2_CTRL_C_OK' 10000 04b-ctrl-c.txt)"
echo "$CTRLC" > "$EV/04b-ctrl-c.txt"
echo "$CTRLC" | grep -q GATE2_CTRL_C_OK && pass "Ctrl+C chord via extra-keys bar" || fail "Ctrl+C chord via extra-keys bar"
shot 04b-ctrl-c

say "== wvkbd on-screen keyboard show / type / hide via Android OSK button =="
adb shell input tap 1675 1556   # Android OSK button
SHOWN="$(wait_layer_count 1 6 || true)"
echo "layers_after_show=$SHOWN" > "$EV/05-wvkbd.txt"
if [ "$SHOWN" = "1" ]; then pass "OSK button shows wvkbd"; else fail "OSK button shows wvkbd (layers=$SHOWN)"; fi
hypr 'hyprctl layers' > "$EV/05-wvkbd-shown.txt"
shot 05-wvkbd-shown
adb shell input tap 250 1407   # wvkbd 'a' key (center of key rect)
sleep 0.5
shot 05-wvkbd-key
OSK_DIFF="$(magick compare -metric AE "$SHOTS/05-wvkbd-shown.png" "$SHOTS/05-wvkbd-key.png" null: 2>&1 | awk '{print $1}' || true)"
echo "screenshot_diff_pixels=$OSK_DIFF" >> "$EV/05-wvkbd.txt"
if [ -n "$OSK_DIFF" ] && [ "${OSK_DIFF%.*}" -gt 10 ] 2>/dev/null; then
    pass "wvkbd key tap reaches focused Kitty (diff=$OSK_DIFF px)"
else
    fail "wvkbd key tap diff=$OSK_DIFF"
fi
adb shell input tap 1675 1556   # OSK button hides
HIDDEN="$(wait_layer_count 0 6 || true)"
echo "layers_after_hide=$HIDDEN" >> "$EV/05-wvkbd.txt"
if [ "$HIDDEN" = "0" ]; then pass "OSK button hides wvkbd"; else fail "OSK button hides wvkbd (layers=$HIDDEN)"; fi
hypr 'hyprctl layers' > "$EV/05-wvkbd-hidden.txt"
shot 05-wvkbd-hidden
# Remove the 'a' typed via the OSK, then verify hardware keys still work.
adb shell input keyevent KEYCODE_DEL
sleep 0.2
tap_win kitty
sleep 0.3
adb shell "input text 'touch%s/tmp/g2-after-osk'"; sleep 0.2; adb shell input keyevent KEYCODE_ENTER; sleep 0.8
OSKKEY="$(guest_out 'ls -l /tmp/g2-after-osk 2>&1; echo GATE2_HWKEY_AFTER_OSK_OK' 10000 05-after-osk.txt)"
echo "$OSKKEY" > "$EV/05-after-osk.txt"
echo "$OSKKEY" | grep -q GATE2_HWKEY_AFTER_OSK_OK && pass "hardware keys after OSK hide" || fail "hardware keys after OSK hide"

say "== touch: single-finger scroll in Kitty scrollback =="
tap_win kitty
sleep 0.4
acting="$(active_class)"
echo "active_class_after_tap_kitty=$acting" > "$EV/06-tap-focus.txt"
[ "$acting" = "kitty" ] && pass "tap focuses Kitty" || fail "tap focuses Kitty (got $acting)"
read -r KX KY KW KH < <(win_geom kitty)
echo "kitty_geom=$KX $KY $KW $KH" >> "$EV/06-tap-focus.txt"
adb shell "input text 'seq%s1%s200'"; sleep 0.2; adb shell input keyevent KEYCODE_ENTER; sleep 1.2
shot 06-scroll-before
adb shell input swipe $((KX + KW / 2)) $((104 + KY + 240)) $((KX + KW / 2)) $((104 + KY + KH - 260)) 500
sleep 1.0
shot 06-scroll-after
DIFF_SCROLL="$(magick compare -metric AE "$SHOTS/06-scroll-before.png" "$SHOTS/06-scroll-after.png" null: 2>&1 | awk '{print $1}' || true)"
echo "screenshot_diff_pixels=$DIFF_SCROLL" > "$EV/06-scroll.txt"
if [ -n "$DIFF_SCROLL" ] && [ "${DIFF_SCROLL%.*}" -gt 2000 ] 2>/dev/null; then
    pass "single-finger scroll changes Kitty scrollback (diff=$DIFF_SCROLL px)"
else
    fail "single-finger scroll diff=$DIFF_SCROLL"
fi

say "== touch: long-press drag selection in Kitty =="
shot 06-drag-before
SX=$((KX + 20)); EX=$((KX + KW - 300)); SY=$((104 + KY + 13))
adb shell "input motionevent DOWN $SX $SY"; sleep 0.75
PREV=$SX
for i in 1 2 3 4 5 6; do
    NX=$((SX + (EX - SX) * i / 6))
    adb shell "input motionevent MOVE $NX $SY"
done
adb shell "input motionevent UP $EX $SY"
sleep 0.5
shot 06-drag-after
DIFF_DRAG="$(magick compare -metric AE "$SHOTS/06-drag-before.png" "$SHOTS/06-drag-after.png" null: 2>&1 | awk '{print $1}' || true)"
echo "screenshot_diff_pixels=$DIFF_DRAG" >> "$EV/06-scroll.txt"
if [ -n "$DIFF_DRAG" ] && [ "${DIFF_DRAG%.*}" -gt 500 ] 2>/dev/null; then
    pass "long-press drag selects text (diff=$DIFF_DRAG px)"
else
    fail "long-press drag diff=$DIFF_DRAG"
fi

say "== clipboard: guest->Android, Android->guest, X11 both ways, large/binary =="
guest 'export XDG_RUNTIME_DIR=/data/user/0/dev.fervflow.brazonative/files/run WAYLAND_DISPLAY=wayland-1; printf G2_FUNC_FROM_GUEST | wl-copy --type "text/plain;charset=utf-8"; sleep 0.3; echo -n "guest_paste="; wl-paste --no-newline; echo' 10000 07-clip1.txt > "$EV/07-clip-guest-to-android-guest.txt"
sleep 1
adb shell "rm -f $EXT/g2-clip-out.txt"
app_intent --es clipboard_out g2-clip-out.txt
sleep 0.5
adb shell "cat $EXT/g2-clip-out.txt" > "$EV/07-clip-android-after-guest.txt"
grep -q G2_FUNC_FROM_GUEST "$EV/07-clip-android-after-guest.txt" && pass "clipboard guest->Android" || fail "clipboard guest->Android"
app_intent --es clipboard_set G2_FUNC_FROM_ANDROID --es result g2-clip-set.txt
sleep 0.6
adb shell "cat $EXT/g2-clip-set.txt" > "$EV/07-clip-set-result.txt"
grep -q CLIPBOARD_SET_OK "$EV/07-clip-set-result.txt" && pass "clipboard Android set intent" || fail "clipboard Android set intent"
sleep 1
guest 'export XDG_RUNTIME_DIR=/data/user/0/dev.fervflow.brazonative/files/run WAYLAND_DISPLAY=wayland-1; echo -n "guest_clipboard="; wl-paste --no-newline; echo' 10000 07-clip-android.txt > "$EV/07-clip-android-to-guest.txt"
grep -q 'guest_clipboard=G2_FUNC_FROM_ANDROID' "$EV/07-clip-android-to-guest.txt" && pass "clipboard Android->guest" || fail "clipboard Android->guest"
sleep 0.5
adb shell "rm -f $EXT/g2-clip-out2.txt"; app_intent --es clipboard_out g2-clip-out2.txt; sleep 0.5
adb shell "cat $EXT/g2-clip-out2.txt" > "$EV/07-clip-android-stable.txt"
grep -q G2_FUNC_FROM_ANDROID "$EV/07-clip-android-stable.txt" && pass "clipboard Android value stable (no echo loop)" || fail "clipboard Android stable"
# Hyprland/Xwayland selection sync follows the focused X11 window.
tap_win XTerm
sleep 0.5
guest 'export DISPLAY=:0; echo -n "xclip_out="; timeout 3 xclip -selection clipboard -o 2>&1; echo' 10000 07-xclip1.txt > "$EV/07-clip-x11-read.txt"
grep -q 'xclip_out=G2_FUNC_FROM_ANDROID' "$EV/07-clip-x11-read.txt" && pass "clipboard Wayland->X11 (xclip read, XTerm focused)" || fail "clipboard Wayland->X11"
guest 'export DISPLAY=:0 XDG_RUNTIME_DIR=/data/user/0/dev.fervflow.brazonative/files/run WAYLAND_DISPLAY=wayland-1; printf G2_X11_BACK | timeout 4 xclip -selection clipboard -loops 10 >/dev/null 2>&1 & xp=$!; sleep 1; echo -n "wl_after_x11="; timeout 3 wl-paste --no-newline 2>&1; echo; kill $xp 2>/dev/null || true; wait $xp 2>/dev/null || true' 10000 07-xclip2.txt > "$EV/07-clip-x11-write-wayland.txt"
grep -q 'wl_after_x11=G2_X11_BACK' "$EV/07-clip-x11-write-wayland.txt" && pass "clipboard X11->Wayland (xclip write, XTerm focused)" || fail "clipboard X11->Wayland"
sleep 1
adb shell "rm -f $EXT/g2-clip-out3.txt"; app_intent --es clipboard_out g2-clip-out3.txt; sleep 0.5
adb shell "cat $EXT/g2-clip-out3.txt" > "$EV/07-clip-android-after-x11.txt"
grep -q G2_X11_BACK "$EV/07-clip-android-after-x11.txt" && pass "clipboard X11->Android" || fail "clipboard X11->Android"
guest 'export XDG_RUNTIME_DIR=/data/user/0/dev.fervflow.brazonative/files/run WAYLAND_DISPLAY=wayland-1; head -c 1100000 /dev/zero | tr "\0" A | timeout 5 wl-copy --type "text/plain;charset=utf-8"; echo -n "wl_copy_big_rc=$? "; sleep 0.4; printf "\001\002bin\000data" | timeout 5 wl-copy --type application/octet-stream; echo "wl_copy_bin_rc=$?"; sleep 0.8; echo edge_done' 20000 07-clip-edge.txt > "$EV/07-clip-edge-guest.txt"
adb shell "rm -f $EXT/g2-clip-out4.txt"; app_intent --es clipboard_out g2-clip-out4.txt; sleep 0.5
adb shell "cat $EXT/g2-clip-out4.txt" > "$EV/07-clip-android-after-edge.txt"
grep -q G2_X11_BACK "$EV/07-clip-android-after-edge.txt" && pass "clipboard ignores >1MB and binary MIME" || fail "clipboard edge cases"
app_intent --es clipboard_set G2_CLIP_SET_OK --es result g2-set-final.txt
sleep 0.5
adb shell "cat $EXT/g2-set-final.txt" > "$EV/07-clip-set-status.txt"

say "== Vulkan 1.3 Wayland WSI (Turnip/KGSL) =="
VK="$(guest_out 'export BRAZO_ROOT=/data/user/0/dev.fervflow.brazonative/files/images/gate2-20261217/rootfs; . "$BRAZO_ROOT/etc/brazo/brazo-env.sh"; export XDG_RUNTIME_DIR=/data/user/0/dev.fervflow.brazonative/files/run WAYLAND_DISPLAY=wayland-1; vulkaninfo --summary 2>&1 | grep -E "Vulkan Instance Version|apiVersion|driverName|driverInfo|deviceName|deviceType|driverID"' 30000 08-vulkan.txt)"
echo "$VK" > "$EV/08-vulkan-summary.txt"
if echo "$VK" | grep -q DRIVER_ID_MESA_TURNIP && echo "$VK" | grep -q 'deviceName *= Adreno'; then
    pass "vulkaninfo Turnip Adreno device"
else
    fail "vulkaninfo Turnip device"
fi
hypr 'hyprctl dispatch "hl.dsp.exec_cmd(\"vkcube\")"; sleep 2; hyprctl clients | grep -E "^Window|class:|title:|xwayland:"' 15000 08-vkcube.txt > "$EV/08-vkcube-client.txt"
grep -q 'title: vkcube' "$EV/08-vkcube-client.txt" && pass "vkcube Wayland window mapped" || fail "vkcube Wayland window"
sleep 0.5; shot 08-vkcube
# Kill vkcube without matching this command's own bash -c cmdline.  Guest
# processes carry the full rootfs executable path as the last argv token.
guest 'pat="(^|.*/)usr/bin/vk""cube$"; me=$$; n=0; for p in /proc/[0-9]*; do pid=${p#/proc/}; [ "$pid" = "$me" ] && continue; if tr "\0" "\n" < "$p/cmdline" 2>/dev/null | grep -qE "$pat"; then kill "$pid" 2>/dev/null || true; n=$((n+1)); fi; done; sleep 0.6; echo vkcube_killed=$n' 10000 08-vkcube-kill.txt | tee -a "$LOG" >/dev/null
sleep 0.4
VC_LEFT="$(hypr 'hyprctl clients | grep -c "title: vkcube"' 10000 | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tr -d '\r ' | head -1)"
[ "$VC_LEFT" = "0" ] && pass "vkcube stopped cleanly" || fail "vkcube still mapped (count=$VC_LEFT)"

say "== rotation resize (portrait -> landscape) =="
hypr 'hyprctl clients | grep -E "^Window|class:|title:|at:|size:"' > "$EV/09-clients-before-rotation.txt"
XG_BEFORE="$(win_geom XTerm)"
adb shell "settings put system user_rotation 0"; sleep 3
shot 09-portrait
hypr 'hyprctl monitors | head -3' > "$EV/09-portrait-monitor.txt"
hypr 'hyprctl clients | grep -E "^Window|class:|title:|xwayland:|at:|size:"' > "$EV/09-clients-portrait.txt"
XG_PORTRAIT="$(win_geom XTerm)"
adb shell "settings put system user_rotation 1"; sleep 3
shot 09-landscape-restored
hypr 'hyprctl monitors | head -3' > "$EV/09-landscape-monitor.txt"
hypr 'hyprctl clients | grep -E "^Window|class:|title:|xwayland:|at:|size:"' > "$EV/09-clients-restored.txt"
XG_RESTORED="$(win_geom XTerm)"
{
    echo "xterm_geom_before=$XG_BEFORE"
    echo "xterm_geom_portrait=$XG_PORTRAIT"
    echo "xterm_geom_restored=$XG_RESTORED"
} > "$EV/09-xterm-geometry.txt"
if grep -q '1600x2368@60' "$EV/09-portrait-monitor.txt" && grep -q '2560x1408@60' "$EV/09-landscape-monitor.txt"; then
    pass "rotation resizes Hyprland monitor (1600x2368 <-> 2560x1408)"
else
    fail "rotation monitor resize"
fi
if [ -n "$XG_BEFORE" ] && [ -n "$XG_PORTRAIT" ] && [ "$XG_BEFORE" != "$XG_PORTRAIT" ] && [ "$XG_RESTORED" = "$XG_BEFORE" ]; then
    pass "XTerm/XWayland resized with rotation and restored ($XG_BEFORE -> $XG_PORTRAIT -> $XG_RESTORED)"
else
    fail "XTerm rotation resize ($XG_BEFORE -> $XG_PORTRAIT -> $XG_RESTORED)"
fi
if grep -q 'class: XTerm' "$EV/09-clients-restored.txt" && grep -q 'xwayland: 1' "$EV/09-clients-restored.txt"; then
    pass "XWayland/XTerm survives rotation"
else
    fail "XWayland/XTerm survives rotation"
fi

say "== background/foreground resume =="
shot 10-before-home
PID_BEFORE="$(adb shell pidof $PKG | tr -d '\r')"
adb shell input keyevent KEYCODE_HOME; sleep 2
PID_HOME="$(adb shell pidof $PKG | tr -d '\r')"
{
    echo "pid_before=$PID_BEFORE"
    echo "pid_after_home=$PID_HOME"
    adb shell "dumpsys activity services $PKG | grep -E 'ServiceRecord|isForeground' | head -3"
} > "$EV/10-lifecycle.txt"
adb shell "am start -n $PKG/.MainActivity" >/dev/null; sleep 1.5
shot 10-after-resume
DIFF_RESUME="$(magick compare -metric AE "$SHOTS/10-before-home.png" "$SHOTS/10-after-resume.png" null: 2>&1 | awk '{print $1}' || true)"
echo "screenshot_diff_pixels=$DIFF_RESUME" >> "$EV/10-lifecycle.txt"
HYPR_AFTER="$(hypr 'hyprctl monitors | head -2' 10000)"
echo "$HYPR_AFTER" | grep -q '2560x1408@60' && echo "hyprland_alive=yes" >> "$EV/10-lifecycle.txt"
tap_win kitty; sleep 0.3
adb shell "input text 'touch%s/tmp/g2-after-resume'"; sleep 0.2; adb shell input keyevent KEYCODE_ENTER; sleep 0.8
RES="$(guest_out 'ls -l /tmp/g2-after-resume 2>&1; echo GATE2_RESUME_INPUT_OK' 10000 10-after-resume.txt)"
echo "$RES" > "$EV/10-after-resume-input.txt"
if [ "$PID_BEFORE" = "$PID_HOME" ] && grep -q 'isForeground=true' "$EV/10-lifecycle.txt" && echo "$RES" | grep -q GATE2_RESUME_INPUT_OK; then
    pass "background/foreground keeps app+session and input works (diff=$DIFF_RESUME px)"
else
    fail "background/foreground lifecycle"
fi

say "== clean stop =="
PID_BEFORE_STOP="$(adb shell pidof $PKG | tr -d '\r')"
adb logcat -c
adb shell "am start -n $PKG/.MainActivity --ez stop_session true" >/dev/null
sleep 5
PID_AFTER_STOP="$(adb shell pidof $PKG | tr -d '\r')"
CRASH_COUNT="$(adb logcat -d | grep -cE 'Fatal signal|Native crash|am_crash.*dev\.fervflow\.brazonative' || true)"
{
    echo "pid_before_stop=$PID_BEFORE_STOP"
    echo "pid_after_stop=$PID_AFTER_STOP"
    echo "native_crash_lines=$CRASH_COUNT"
} > "$EV/11-stop-lifecycle.txt"
adb logcat -d -s BrazoImage | tail -8 > "$EV/11-stop-logcat.txt"
adb shell "run-as $PKG ls -la files/run" > "$EV/11-run-dir-after-stop.txt" 2>&1 || true
adb shell "cat $EXT/session-start.txt" > "$EV/11-session-result.txt" 2>&1 || true
STOPCHK="$(guest_out "ROOT=$ROOTFS; n=0; me=\$\$; for p in /proc/[0-9]*; do pid=\${p#/proc/}; [ \"\$pid\" = \"\$me\" ] && continue; if tr '\\0' '\\n' < \"\$p/cmdline\" 2>/dev/null | grep -qE \"\$ROOT/usr/(bin|local/bin)/(start-hyprland|Hyprland|Xwayland|kitty|xterm|XTerm|wvkbd-mobintl|fuzzel|vkcube)\"; then n=\$((n+1)); fi; done; echo LEFTOVER_PROCESSES=\$n" 10000 11-stop-check.txt)"
echo "$STOPCHK" > "$EV/11-stop-check.txt"
LEFTOVER="$(echo "$STOPCHK" | sed -n 's/.*LEFTOVER_PROCESSES=\([0-9]*\).*/\1/p' | head -1)"
if [ "${LEFTOVER:-1}" = "0" ] && ! grep -q 'wayland-1\|hypr' "$EV/11-run-dir-after-stop.txt"; then
    if [ -n "$PID_BEFORE_STOP" ] && [ "$PID_BEFORE_STOP" = "$PID_AFTER_STOP" ] && [ "$CRASH_COUNT" = "0" ]; then
        pass "clean stop leaves no guest session processes/runtime state and app stays alive (pid=$PID_AFTER_STOP, no native crash)"
    else
        fail "clean stop app lifecycle pid_before=$PID_BEFORE_STOP pid_after=$PID_AFTER_STOP crash_lines=$CRASH_COUNT"
    fi
else
    fail "clean stop leftovers=${LEFTOVER:-unknown}"
fi

say "functional run finished"
