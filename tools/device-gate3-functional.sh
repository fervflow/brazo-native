#!/usr/bin/env bash
# Gate 3 daily-driver functional test driver on the connected Redmi tablet.
# Assumes the final Gate 3 image is imported, the final debug APK is installed,
# and the tablet is in landscape (2560x1600). Expects a clean persistent home
# for the dotfiles first-run check (the caller may wipe files/home first).
# usage: tools/device-gate3-functional.sh [evidence_dir]
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-22-gate3-portals-evidence/functional}"
SHOTS="$EV/screenshots"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
RUN=/data/user/0/$PKG/files/run
FILES=/data/user/0/$PKG/files
mkdir -p "$EV" "$SHOTS"
LOG="$EV/functional.log"
SUMMARY="$EV/functional-summary.txt"
: > "$LOG"
: > "$SUMMARY"

say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }
shot() { adb exec-out screencap -p > "$SHOTS/$1.png"; }
ui_dump() { adb shell uiautomator dump /data/local/tmp/brazo-ui.xml >/dev/null 2>&1 || true; }
ui_bounds_text() { # exact text -> x1 y1 x2 y2
    ui_dump
    adb shell cat /data/local/tmp/brazo-ui.xml 2>/dev/null | tr '>' '\n' \
        | grep -F "text=\"$1\"" | head -1 \
        | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p'
}
ui_bounds_desc() { # content-desc prefix -> x1 y1 x2 y2
    ui_dump
    adb shell cat /data/local/tmp/brazo-ui.xml 2>/dev/null | tr '>' '\n' \
        | grep -F "content-desc=\"$1" | head -1 \
        | sed -n 's/.*bounds="\[\([0-9]*\),\([0-9]*\)\]\[\([0-9]*\),\([0-9]*\)\]".*/\1 \2 \3 \4/p'
}
tap_bounds() { # x1 y1 x2 y2
    adb shell input tap $(( ($1 + $3) / 2 )) $(( ($2 + $4) / 2 ))
}
ui_tap_text() { # exact text
    local b; b="$(ui_bounds_text "$1")"
    [ -n "$b" ] || { echo "ui_tap_text: not found: $1" >&2; return 1; }
    tap_bounds $b
}
ui_tap_desc() { # content-desc prefix
    local b; b="$(ui_bounds_desc "$1")"
    [ -n "$b" ] || { echo "ui_tap_desc: not found: $1" >&2; return 1; }
    tap_bounds $b
}
dock_open_menu() { ui_tap_desc "Brazo controls" && sleep 0.7; }

ENV_PREFIX='. /etc/brazo/brazo-env.sh; . /data/user/0/dev.fervflow.brazonative/files/run/session-env.sh; export TMPDIR=/tmp/brazo-run/tmp; mkdir -p "$TMPDIR"; '
guest() { # cmd timeout name
    "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g3-guest.txt}" 2>&1 | tee -a "$LOG"
}
guest_env() { guest "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g3-guest.txt}"; }
guest_out() { # cmd timeout name -> stdout only
    "$ROOT/tools/device-gate3-guest.sh" "$1" "${2:-15000}" "${3:-g3-guest.txt}" 2>&1 \
        | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' | tee -a "$LOG"
}
guest_env_out() { guest_out "${ENV_PREFIX} $1" "${2:-15000}" "${3:-g3-guest.txt}"; }
hypr() { guest_env "export HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t /tmp/brazo-run/hypr 2>/dev/null | head -1); $1" "${2:-15000}" "${3:-g3-hypr.txt}"; }
hypr_out() {
    guest_env_out "export HYPRLAND_INSTANCE_SIGNATURE=\$(ls -t /tmp/brazo-run/hypr 2>/dev/null | head -1); $1" "${2:-15000}" "${3:-g3-hypr.txt}"
}
app_intent() { adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true; }
wait_file() { # path timeout_s
    local f="$1" t="${2:-15}" i
    for ((i=0; i<t*5; i++)); do
        adb shell test -f "$f" 2>/dev/null && return 0
        sleep 0.2
    done
    return 1
}

layer_count() {
    hypr_out 'hyprctl layers 2>/dev/null | grep -c "namespace: wlroots"' 10000 g3-osk.txt \
        | tr -d '\r ' | head -1
}
wait_layer() { # expected timeout_s
    local want="$1" t="${2:-5}" i got
    for ((i=0; i<t*5; i++)); do
        got="$(layer_count)"
        [ "$got" = "$want" ] && { echo "$got"; return 0; }
        sleep 0.2
    done
    echo "$got"
    return 1
}
win_geom() { # class -> "x y w h"
    local cls="$1"
    hypr_out 'hyprctl clients' 10000 g3-clients.txt \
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
kill_argv0() { # substring of the guest executable path in --argv0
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
        raw = open('/proc/%s/cmdline' % name, 'rb').read()
    except Exception:
        continue
    toks = [t.decode('utf-8', 'replace') for t in raw.split(b'\\0') if t]
    prog = ''
    for i, t in enumerate(toks):
        if t == '--argv0' and i + 1 < len(toks):
            prog = toks[i + 1]
            break
    if prog and needle in prog:
        try:
            os.kill(pid, signal.SIGKILL)
        except Exception:
            pass
PY
echo killed=$needle" 15000 99-kill.txt >/dev/null 2>&1 || true
    sleep 1
}

wait_session_stopped() { # timeout_s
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
start_session_bg() {
    adb shell "am start -n $PKG/.MainActivity --ez start_session true --es session_log session.log --es result session-start.txt" >/dev/null 2>&1 || true
}
wait_session_ready() { # tries
    local tries="${1:-200}" i
    for ((i=0; i<tries; i++)); do
        if adb shell "run-as $PKG test -s files/run/session-ready" 2>/dev/null; then return 0; fi
        sleep 0.2
    done
    return 1
}

say "== clean start of the Gate 3 session =="
adb shell "am start -n $PKG/.MainActivity --ez stop_session true" >/dev/null 2>&1 || true
wait_session_stopped 25 || true
adb shell am force-stop "$PKG"
sleep 1
adb shell "run-as $PKG rm -f files/run/session-ready files/run/session-launched files/run/session-env.sh" 2>/dev/null || true
adb shell "settings put system accelerometer_rotation 0; settings put system user_rotation 1" >/dev/null
adb shell "rm -f $EXT/session-start.txt $EXT/*.txt" 2>/dev/null || true
adb logcat -c
T0="$(adb shell date +%s%3N | tr -d '\r')"
start_session_bg
READY=0
if wait_session_ready 250; then READY=1; fi
T1="$(adb shell date +%s%3N | tr -d '\r')"
sleep 1.5
ACTIVE="$(adb shell "run-as $PKG cat files/state/active_image.txt 2>/dev/null" | tr -d '\r')"
PREVIOUS="$(adb shell "run-as $PKG cat files/state/previous_image.txt 2>/dev/null" | tr -d '\r')"
if [ "$READY" = 1 ]; then pass "session ready (active=$ACTIVE previous=$PREVIOUS, cold wall $((T1 - T0)) ms)"; else fail "session-ready marker missing"; fi
echo "active_image=$ACTIVE" > "$EV/01-session.txt"
echo "previous_image=$PREVIOUS" >> "$EV/01-session.txt"
echo "ready_wall_ms=$((T1 - T0))" >> "$EV/01-session.txt"
adb shell "run-as $PKG cat files/run/session-ready" | tr -d '\r' >> "$EV/01-session.txt" 2>/dev/null || true
echo >> "$EV/01-session.txt"
adb shell "run-as $PKG cat files/run/session-launched" | tr -d '\r' >> "$EV/01-session.txt" 2>/dev/null || true
echo >> "$EV/01-session.txt"
adb shell "cat $EXT/session-start.txt" > "$EV/session-start.txt" 2>&1 || true
shot 01-desktop-boot
hypr_out 'hyprctl monitors; echo ---; hyprctl clients' > "$EV/01-monitors-clients.txt"

say "== environment, stack versions and no-proot check =="
ENVOUT="$(guest_env_out '
echo "kernel=$(uname -srm)"
echo "id=$(id)"
. /etc/os-release; echo "os=$PRETTY_NAME"
echo "HOME=$HOME XDG_RUNTIME_DIR=$XDG_RUNTIME_DIR WAYLAND_DISPLAY=$WAYLAND_DISPLAY DISPLAY=$DISPLAY"
echo "PULSE_SERVER=$PULSE_SERVER"
echo "EDITOR=$EDITOR VISUAL=$VISUAL BROWSER=$BROWSER"
echo "PLAYWRIGHT_BROWSERS_PATH=$PLAYWRIGHT_BROWSERS_PATH MOZ_SHM_NO_SEALS=$MOZ_SHM_NO_SEALS"
echo "hook_sha256=$(sha256sum /usr/lib/libbrazo-hook.so | awk "{print \$1}")"
echo "hook_size=$(stat -c %s /usr/lib/libbrazo-hook.so)"
echo "bravo_dotfiles=$(command -v brazo-dotfiles)"
echo "home_owner=$(stat -c "%u:%g" "$HOME")"
echo "nerd_fonts=$(fc-list | grep -c "JetBrainsMono Nerd Font")"
' 25000 01-env.txt)"
echo "$ENVOUT" > "$EV/01-env.txt"
echo "$ENVOUT" | grep -q 'hook_size=' && pass "guest environment and hook present" || fail "guest environment"

VERS="$(guest_env_out '
set +e
printf "zed: "; zed --version 2>&1 | head -1
printf "firefox: "; firefox --version 2>&1 | head -1
printf "luciole: "; luciole --version 2>&1 | head -1
printf "kitty: "; kitty --version 2>&1 | head -1
printf "fuzzel: "; fuzzel --version 2>&1 | head -1
printf "wvkbd: "; wvkbd-mobintl --version 2>&1 | head -1
printf "zsh: "; zsh --version 2>&1 | head -1
printf "git: "; git --version 2>&1 | head -1
printf "mise: "; mise --version 2>&1 | head -1
printf "node: "; node --version 2>&1 | head -1
printf "npm: "; npm --version 2>&1 | head -1
printf "pnpm: "; pnpm --version 2>&1 | head -1
printf "opencode: "; opencode --version 2>&1 | head -1
printf "playwright: "; playwright --version 2>&1 | head -1
printf "python3: "; python3 --version 2>&1 | head -1
printf "gcc: "; gcc --version 2>&1 | head -1
printf "g++: "; g++ --version 2>&1 | head -1
printf "make: "; make --version 2>&1 | head -1
printf "cmake: "; cmake --version 2>&1 | head -1
printf "pulseaudio: "; pulseaudio --version 2>&1 | head -1
printf "starship: "; starship --version 2>&1 | head -1
printf "eza_path: "; command -v eza || echo absent
printf "zoxide_path: "; command -v zoxide || echo absent
printf "brazo_help_path: "; command -v brazo-help || echo absent
printf "pipewire_path: "; command -v pipewire || echo absent
printf "wireplumber_path: "; command -v wireplumber || echo absent
printf "grim_path: "; command -v grim || echo absent
printf "xdph_path: "; if [ -x /usr/libexec/xdg-desktop-portal-hyprland ]; then echo /usr/libexec/xdg-desktop-portal-hyprland; else echo absent; fi
printf "xdph_version: "; /usr/libexec/xdg-desktop-portal-hyprland --version 2>&1 | head -1
printf "oh-my-posh: "; if command -v oh-my-posh >/dev/null 2>&1; then echo present; else echo absent; fi
' 30000 02-versions.txt)"
echo "$VERS" > "$EV/02-stack-versions.txt"
if echo "$VERS" | grep -q '^zed:' && echo "$VERS" | grep -q '^firefox:' && \
   echo "$VERS" | grep -q '^luciole:' && echo "$VERS" | grep -q '^node: v26' && \
   echo "$VERS" | grep -q '^playwright:' && echo "$VERS" | grep -q '^starship: starship 1\.28\.1' && \
   echo "$VERS" | grep -q '^eza_path: /usr/bin/eza' && echo "$VERS" | grep -q '^zoxide_path: /usr/bin/zoxide' && \
   echo "$VERS" | grep -q '^brazo_help_path: /usr/local/bin/brazo-help' && \
   echo "$VERS" | grep -q '^pipewire_path: /usr/bin/pipewire' && \
   echo "$VERS" | grep -q '^wireplumber_path: /usr/bin/wireplumber' && \
   echo "$VERS" | grep -q '^grim_path: /usr/bin/grim' && \
   echo "$VERS" | grep -q '^xdph_path: /usr/libexec/xdg-desktop-portal-hyprland' && \
   echo "$VERS" | grep -q '^xdph_version: xdg-desktop-portal-hyprland v1\.5\.0' && \
   echo "$VERS" | grep -q '^oh-my-posh: absent'; then
    pass "fixed stack binaries and dev toolchain report versions (Starship, eza, zoxide, PipeWire, XDPH; Oh My Posh absent)"
else
    fail "fixed stack version check"
fi

adb shell 'ps -A -o PID,PPID,NAME,ARGS' > "$EV/03-host-processes.txt" 2>&1 || true
if ! grep -Eiq '(^|[ /])(proot|termux|termux-x11)([ /]|$)' "$EV/03-host-processes.txt"; then
    pass "no proot/Termux/Termux:X11 in host process tree"
else
    fail "proot/Termux found in host process tree"
fi
adb shell "logcat -d -v epoch -s BrazoDisplay BrazoImage BrazoAudio" > "$EV/03-boot-logcat.log" 2>&1 || true

say "== network and toolchain compile/run in persistent home =="
NET="$(guest_env_out '
printf "dns="; getent hosts example.com 2>&1 | head -1
printf "https="; curl -fsS -o /dev/null -w "%{http_code}\n" --max-time 15 https://example.com 2>&1 | tail -1
' 30000 04-network.txt)"
echo "$NET" > "$EV/04-network.txt"
if echo "$NET" | grep -q 'https=200'; then pass "guest network DNS + HTTPS works"; else fail "guest network HTTPS"; fi

BUILD="$(guest_env_out '
mkdir -p "$HOME/gate3-demo"; cd "$HOME/gate3-demo"
cat > hello.c <<"C"
#include <stdio.h>
int main(void) { puts("GATE3_C_BUILD_OK"); return 0; }
C
cat > hello.py <<"PY"
print("GATE3_PYTHON_OK")
PY
cat > hello.mjs <<"JS"
console.log("GATE3_NODE_OK " + process.version);
JS
gcc -O2 hello.c -o hello && ./hello; echo "compile_run_rc=$?"
python3 hello.py; node hello.mjs
git init -q repo && cd repo && git config user.email gate3@example.invalid && git config user.name Gate3 && echo one > a.txt && git add a.txt && git commit -qm init && git log --oneline -1
' 30000 04-toolchain.txt)"
echo "$BUILD" > "$EV/04-toolchain-build.txt"
if echo "$BUILD" | grep -q GATE3_C_BUILD_OK && echo "$BUILD" | grep -q 'compile_run_rc=0' && \
   echo "$BUILD" | grep -q GATE3_PYTHON_OK && echo "$BUILD" | grep -q GATE3_NODE_OK && \
   echo "$BUILD" | grep -q 'init'; then
    pass "guest compilers/Node/Python and git compile/run in persistent home"
else
    fail "guest compile/run in persistent home"
fi

say "== dotfiles (external fervflow/dotfiles) + zsh + Starship + direct home exec =="
DOT="$(guest_env_out '
brazo-dotfiles apply 2>&1 | tail -25
echo "dotfiles_commit=$(git -C "$HOME/dotfiles" rev-parse HEAD 2>/dev/null)"
ls -l "$HOME/.zshrc" "$HOME/.config/zsh/conf.d/50-aliases.zsh" "$HOME/.config/kitty/kitty.conf" "$HOME/.config/kitty/brazo-theme.conf" "$HOME/.config/kitty/fer.conf" "$HOME/.config/git/fer.gitconfig" 2>&1
(cd "$HOME/dotfiles" && ./dotfiles list > /tmp/g3-direct.out 2> /tmp/g3-direct.err; echo "direct_dotfiles_rc=$?"; head -2 /tmp/g3-direct.out; echo "direct_err_lines=$(wc -l < /tmp/g3-direct.err)")
printf "#!/usr/bin/env bash\necho HOME_SCRIPT_DIRECT_OK\n" > "$HOME/direct-script.sh" && chmod +x "$HOME/direct-script.sh" && (cd "$HOME" && ./direct-script.sh); echo "direct_script_rc=$?"
printf "echo HOME_NOSHEBANG_OK\n" > "$HOME/plain-script.sh" && chmod +x "$HOME/plain-script.sh" && (cd "$HOME" && ./plain-script.sh); echo "plain_script_rc=$?"
rm -f "$HOME/direct-script.sh" "$HOME/plain-script.sh"
zsh -ic "echo ALIAS_LL=\$(alias ll); echo EZA=\$(command -v eza); echo ZOXIDE=\$(command -v zoxide); echo PLUGIN_GIT=\$(whence -w gst); echo PLUGIN_EXTRACT=\$(whence -w extract); echo PLUGIN_FZF_TAB=\$(whence -w fzf-tab-complete); echo PLUGIN_AUTOSUGGEST=\$(whence -w _zsh_autosuggest_start); echo BRAZO_HELP=\$(brazo-help | head -1); echo ZSH_INTERACTIVE_OK; echo DOTFILES_PROMPT=\$DOTFILES_PROMPT; cd \$HOME/dotfiles && ./dotfiles list >/dev/null; echo ZSH_DOTFILES_RC=\$?" > /tmp/g3-zsh.out 2> /tmp/g3-zsh.err; echo "zsh_rc=$?"; cat /tmp/g3-zsh.out; echo "zsh_err_lines=$(wc -l < /tmp/g3-zsh.err)"
starship --version | head -1; echo "starship_rc=$?"
starship init zsh > /tmp/g3-starship-init.out 2> /tmp/g3-starship-init.err; echo "starship_init_rc=$? starship_init_bytes=$(wc -c < /tmp/g3-starship-init.out) starship_init_err=$(head -1 /tmp/g3-starship-init.err)"
brazo-dotfiles status 2>&1 | tail -15
' 180000 05-dotfiles.txt)"
echo "$DOT" > "$EV/05-dotfiles.txt"
if echo "$DOT" | grep -q 'DOTFILES_OK commit=92741106d7143878fe17fbacbedef736fd6c1bd0' && \
   echo "$DOT" | grep -q 'zsh_rc=0' && echo "$DOT" | grep -q 'mise.*applied' && \
   ! echo "$DOT" | grep -q 'incomplete'; then
    pass "dotfiles applied at pinned commit; zsh interactive clean; dotfiles status clean"
else
    fail "dotfiles/zsh check"
fi
if echo "$DOT" | grep -q 'ZSH_INTERACTIVE_OK' && echo "$DOT" | grep -q 'DOTFILES_PROMPT=starship' && \
   echo "$DOT" | grep -q '^starship 1\.28\.1' && echo "$DOT" | grep -q 'starship_init_rc=0.*starship_init_bytes=[1-9]'; then
    pass "zsh + Starship prompt works"
else
    fail "Starship/zsh prompt"
fi
if echo "$DOT" | grep -q 'ALIAS_LL=.*eza' && echo "$DOT" | grep -q 'EZA=/usr/bin/eza' && \
   echo "$DOT" | grep -q 'ZOXIDE=/usr/bin/zoxide' && \
   echo "$DOT" | grep -q 'PLUGIN_GIT=gst: alias' && echo "$DOT" | grep -q 'PLUGIN_EXTRACT=extract: function' && \
   echo "$DOT" | grep -q 'PLUGIN_FZF_TAB=fzf-tab-complete: function' && \
   echo "$DOT" | grep -q 'PLUGIN_AUTOSUGGEST=_zsh_autosuggest_start: function' && \
   echo "$DOT" | grep -q 'BRAZO_HELP=# Brazo Native'; then
    pass "zsh aliases (eza ll), zoxide and Antidote plugins work; brazo-help available"
else
    fail "zsh aliases/Antidote plugins"
fi
if echo "$DOT" | grep -q 'direct_dotfiles_rc=0' && echo "$DOT" | grep -q 'direct_err_lines=0' && \
   echo "$DOT" | grep -q 'HOME_SCRIPT_DIRECT_OK' && echo "$DOT" | grep -q 'direct_script_rc=0' && \
   echo "$DOT" | grep -q 'HOME_NOSHEBANG_OK' && echo "$DOT" | grep -q 'plain_script_rc=0' && \
   echo "$DOT" | grep -q 'ZSH_DOTFILES_RC=0'; then
    pass "direct exec in persistent home: cloned ./dotfiles, shebang and shebang-less scripts (hook ENOEXEC)"
else
    fail "direct exec in persistent home"
fi

say "== audio: guest PulseAudio -> host AAudio =="
AUD="$(guest_env_out '
python3 - <<"PY"
import wave, struct, math
with wave.open("/tmp/brazo-run/tmp/g3-tone.wav", "wb") as w:
    w.setnchannels(2); w.setsampwidth(2); w.setframerate(48000)
    w.writeframes(b"".join(struct.pack("<hh", int(4000*math.sin(i*0.1)), int(4000*math.sin(i*0.1))) for i in range(9600)))
PY
pactl info 2>&1 | grep -E "Server Name|Default Sink" | head -2
pactl list sinks short 2>&1 | head -2
timeout 10 paplay /tmp/brazo-run/tmp/g3-tone.wav; echo "paplay_rc=$?"
' 20000 06-audio.txt)"
echo "$AUD" > "$EV/06-audio.txt"
adb shell "logcat -d -s BrazoAudio" > "$EV/06-audio-logcat.txt" 2>&1 || true
if echo "$AUD" | grep -q 'paplay_rc=0' && echo "$AUD" | grep -q 'module-pipe-sink' && grep -q 'AAudio stream started' "$EV/06-audio-logcat.txt"; then
    pass "PulseAudio pipe sink + paplay + AAudio stream"
else
    fail "audio bridge"
fi

say "== OSK: Android floating menu controls and tablet layouts =="
dock_open_menu
ui_tap_text "Keyboard"
OSK_SHOW="$(wait_layer 1 6 || true)"
ui_tap_text "Keyboard"
OSK_HIDE="$(wait_layer 0 6 || true)"
UI_OSK="$(guest_env_out '
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t /tmp/brazo-run/hypr | head -1)
export XDG_RUNTIME_DIR=/tmp/brazo-run
brazo-osk-toggle show >/dev/null 2>&1; sleep 0.8
echo "status_after_show=$(brazo-osk-toggle status)"
hyprctl layers | grep "namespace: wlroots" | head -1
brazo-osk-config split normal docked 0 0 >/dev/null 2>&1; sleep 0.8
echo "split_normal=$(hyprctl layers | grep "namespace: wlroots" | head -1)"
brazo-osk-config left compact docked 0 0 >/dev/null 2>&1; sleep 0.8
echo "left_compact=$(hyprctl layers | grep "namespace: wlroots" | head -1)"
brazo-osk-config right large docked 0 0 >/dev/null 2>&1; sleep 0.8
echo "right_large=$(hyprctl layers | grep "namespace: wlroots" | head -1)"
brazo-osk-config full normal docked 0 0 >/dev/null 2>&1; sleep 0.8
echo "full_normal=$(hyprctl layers | grep "namespace: wlroots" | head -1)"
brazo-osk-toggle hide >/dev/null 2>&1
' 20000 07-osk-geometry.txt)"
echo "layers_after_menu_show=$OSK_SHOW" > "$EV/07-osk.txt"
echo "layers_after_menu_hide=$OSK_HIDE" >> "$EV/07-osk.txt"
echo "$UI_OSK" >> "$EV/07-osk.txt"
if [ "$OSK_SHOW" = "1" ] && [ "$OSK_HIDE" = "0" ]; then pass "floating-menu Keyboard chip shows/hides wvkbd"; else fail "OSK toggle show=$OSK_SHOW hide=$OSK_HIDE"; fi
if echo "$UI_OSK" | grep -q 'left_compact=.*xywh: 0 1400 819 200' && \
   echo "$UI_OSK" | grep -q 'right_large=.*xywh: 1741 1280 819 320' && \
   echo "$UI_OSK" | grep -q 'full_normal=.*xywh: 0 1350 2560 250' && \
   echo "$UI_OSK" | grep -q 'split_normal=.*xywh: 0 1350 2560 250'; then
    pass "OSK full/left/right/split + compact/large geometry (full-screen output)"
else
    fail "OSK tablet layout geometry"
fi
shot 07-osk-full
# The floating menu already exposes keyboard controls directly (no dialog).
ui_dump
adb shell cat /data/local/tmp/brazo-ui.xml 2>/dev/null | tr '>' '\n' > "$EV/07-menu-nodes.txt" || true
adb shell cat /data/local/tmp/brazo-ui.xml 2>/dev/null | grep -o 'text="[^"]*"' > "$EV/07-menu.txt" || true
if grep -q 'Rollback to previous image' "$EV/07-menu.txt" && \
   grep -q 'Install or update image from URL' "$EV/07-menu.txt" && \
   grep -q 'Floating' "$EV/07-menu.txt" && \
   grep -q 'Split' "$EV/07-menu.txt" && \
   grep -q 'Compact' "$EV/07-menu.txt"; then
    pass "floating menu exposes image/session actions and keyboard layout/size/placement directly"
else
    fail "floating menu entries"
fi
shot 07-menu
ui_tap_desc "Brazo controls"
sleep 0.5

say "== Kitty terminal input =="
read -r KX KY KW KH < <(win_geom kitty)
echo "kitty_geom=$KX $KY $KW $KH" > "$EV/08-kitty.txt"
adb shell input tap $((KX + KW / 2)) $((KY + KH / 2))
sleep 0.4
adb shell "input text 'touch%s/tmp/brazo-run/tmp/g3-kitty-key'"
sleep 0.2
adb shell input keyevent KEYCODE_ENTER
sleep 0.7
KITTYCHK="$(guest_env_out 'ls -l /tmp/brazo-run/tmp/g3-kitty-key 2>&1; echo GATE3_KITTY_OK' 10000 08-kitty-check.txt)"
echo "$KITTYCHK" >> "$EV/08-kitty.txt"
if echo "$KITTYCHK" | grep -q 'g3-kitty-key' && echo "$KITTYCHK" | grep -q GATE3_KITTY_OK; then pass "Kitty hardware-key input executes command"; else fail "Kitty input"; fi
shot 08-kitty

say "== Zed: Vulkan/Wayland, edit/save, portal runtime, zbus/Secret Service =="
ZED="$(guest_env_out '
SIG=$(ls -t /tmp/brazo-run/hypr | head -1); export HYPRLAND_INSTANCE_SIGNATURE=$SIG
mkdir -p "$HOME/gate3-demo"
printf "hello zed\n" > "$HOME/gate3-demo/zed-edit.txt"
rm -f "$HOME/.local/share/zed/logs/Zed.log"
(setsid zed --foreground "$HOME/gate3-demo/zed-edit.txt" > /tmp/brazo-run/tmp/zed-run.log 2>&1 < /dev/null &)
for i in $(seq 1 60); do hyprctl clients 2>/dev/null | grep -q "class: dev.zed.Zed" && break; sleep 0.25; done
sleep 4
echo "clients:"; hyprctl clients | grep -E "Window |class:|title:|at:|size:" | head -30
' 30000 09-zed-launch.txt)"
echo "$ZED" > "$EV/09-zed-launch.txt"
if echo "$ZED" | grep -q 'class: dev.zed.Zed'; then pass "Zed window mapped (Wayland/Vulkan)"; else fail "Zed window"; fi
read -r ZX ZY ZW ZH < <(win_geom dev.zed.Zed)
echo "zed_geom=$ZX $ZY $ZW $ZH" >> "$EV/09-zed-launch.txt"
# Accept Zed's Restricted Mode prompt if present (first file in an untrusted dir).
for _ in 1 2; do
    adb shell input tap $((ZX + ZW * 67 / 100)) $((ZY + ZH * 231 / 1000))
    sleep 1
done
adb shell input tap $((ZX + ZW * 14 / 100)) $((ZY + 130))
sleep 0.3
adb shell input keyevent KEYCODE_MOVE_END
sleep 0.2
adb shell "input text ZEDGATE3SAVED"
sleep 0.4
dock_open_menu
ui_tap_text "Keys"
ui_tap_desc "Brazo controls"
sleep 0.5
# Move the floating keys panel to the lower-left so the Zed text area is clear.
read -r HX1 HY1 HX2 HY2 < <(ui_bounds_desc "Move extra keys")
adb shell input swipe $(( (HX1 + HX2) / 2 )) $(( (HY1 + HY2) / 2 )) 200 1440 600
sleep 0.5
ui_tap_text "Ctrl"
sleep 0.2
adb shell input keyevent KEYCODE_S
sleep 0.2
ui_tap_text "Ctrl"
sleep 1
dock_open_menu
ui_tap_text "Keys"
ui_tap_desc "Brazo controls"
sleep 0.5
shot 09-zed
ZEDFILE="$(guest_env_out 'cat "$HOME/gate3-demo/zed-edit.txt"; echo; echo "zbus_errors=$(grep -acE "D-Bus handshake|EXTERNAL rejected|zbus error" "$HOME/.local/share/zed/logs/Zed.log" 2>/dev/null || true)"; grep -a "wayland_backend" "$HOME/.local/share/zed/logs/Zed.log" 2>/dev/null | head -2' 10000 09-zed-edit.txt)"
echo "$ZEDFILE" > "$EV/09-zed-edit-save.txt"
if echo "$ZEDFILE" | grep -q ZEDGATE3SAVED; then pass "Zed opens file, saves edit from tablet keyboard/Ctrl+S"; else fail "Zed edit/save"; fi
if echo "$ZEDFILE" | grep -q 'zbus_errors=0'; then pass "Zed zbus/Secret Service D-Bus handshake clean"; else fail "Zed zbus errors"; fi
SECRET="$(guest_env_out 'printf G3SECRET | secret-tool store --label=gate3 service brazo account zed >/dev/null 2>&1; secret-tool lookup service brazo account zed 2>&1' 10000 09-secret.txt)"
echo "$SECRET" > "$EV/09-secret-service.txt"
if echo "$SECRET" | grep -q G3SECRET; then pass "Secret Service store/lookup"; else fail "Secret Service"; fi
kill_argv0 "/opt/zed/"
sleep 0.5

say "== Firefox: Wayland, shared memory workaround, page load, persistent profile =="
FF="$(guest_env_out '
SIG=$(ls -t /tmp/brazo-run/hypr | head -1); export HYPRLAND_INSTANCE_SIGNATURE=$SIG
mkdir -p "$HOME/gate3-demo"
cat > "$HOME/gate3-demo/gate3-firefox.html" <<"HTML"
<!doctype html><html><head><title>Gate3 Firefox Page</title></head>
<body style="background:#ffffff;color:#000000;font-family:sans-serif;font-size:44px;padding:40px">
<h1>Gate3 Firefox Page</h1><p>Hello from the tablet browser</p></body></html>
HTML
(setsid firefox --new-window "file://$HOME/gate3-demo/gate3-firefox.html" > /tmp/brazo-run/tmp/firefox-run.log 2>&1 < /dev/null &)
for i in $(seq 1 60); do hyprctl clients 2>/dev/null | grep -q "class: firefox" && break; sleep 0.5; done
sleep 4
' 30000 10-firefox-first.txt)"
# Seed the profile to skip the first-run Terms/Welcome modal, then restart Firefox.
guest_env 'python3 - <<"PY"
import os
base = os.path.expanduser("~/.config/mozilla/firefox")
ini = os.path.join(base, "profiles.ini")
prefs = """user_pref("termsofuse.bypassNotification", true);
user_pref("browser.aboutwelcome.enabled", false);
user_pref("browser.startup.homepage_override.mstone", "ignore");
user_pref("datareporting.policy.dataSubmissionPolicyBypassNotification", true);
"""
if os.path.exists(ini):
    for line in open(ini):
        if line.startswith("Path="):
            d = os.path.join(base, line.split("=", 1)[1].strip())
            if os.path.isdir(d):
                open(os.path.join(d, "user.js"), "w").write(prefs)
PY' 15000 10-firefox-prefs.txt >/dev/null 2>&1 || true
kill_argv0 "/usr/lib/firefox/"
sleep 0.5
FF2="$(guest_env_out '
SIG=$(ls -t /tmp/brazo-run/hypr | head -1); export HYPRLAND_INSTANCE_SIGNATURE=$SIG
(setsid firefox --new-window "file://$HOME/gate3-demo/gate3-firefox.html" > /tmp/brazo-run/tmp/firefox-run2.log 2>&1 < /dev/null &)
for i in $(seq 1 80); do
    hyprctl clients 2>/dev/null | grep -qi "class: firefox" && hyprctl clients 2>/dev/null | grep -q "Gate3 Firefox Page" && break
    sleep 0.5
done
sleep 2
hyprctl clients | grep -E "Window |class:|title:" | head -30
echo "--- log"; tail -10 /tmp/brazo-run/tmp/firefox-run2.log
echo "--- profile"; ls -l "$HOME/.config/mozilla/firefox/profiles.ini"; find "$HOME/.config/mozilla/firefox" -maxdepth 2 -name prefs.js | head -2
' 35000 10-firefox.txt)"
echo "$FF2" > "$EV/10-firefox.txt"
if echo "$FF2" | grep -q 'class: firefox' && echo "$FF2" | grep -q 'Gate3 Firefox Page'; then pass "Firefox Wayland window loads local page"; else fail "Firefox page"; fi
if ! echo "$FF2" | grep -qi 'IPDL protocol error'; then pass "Firefox no shared-memory tab crash"; else fail "Firefox tab crash"; fi
if echo "$FF2" | grep -q 'profiles.ini' && echo "$FF2" | grep -q 'prefs.js'; then pass "Firefox profile stored in persistent home"; else fail "Firefox profile persistence"; fi
shot 10-firefox
kill_argv0 "/usr/lib/firefox/"
sleep 0.5

say "== Luciole file manager: Wayland/OpenGL ES, listing =="
LUC="$(guest_env_out '
SIG=$(ls -t /tmp/brazo-run/hypr | head -1); export HYPRLAND_INSTANCE_SIGNATURE=$SIG
mkdir -p "$HOME/gate3-demo/files"; echo one > "$HOME/gate3-demo/files/one.txt"; echo two > "$HOME/gate3-demo/files/two.txt"
(setsid luciole "$HOME/gate3-demo/files" > /tmp/brazo-run/tmp/luciole-run.log 2>&1 < /dev/null &)
for i in $(seq 1 60); do hyprctl clients 2>/dev/null | grep -q "class: dev.noctalia.luciole" && break; sleep 0.25; done
sleep 2
hyprctl clients | grep -E "Window |class:|title:" | head -30
grep -E "OpenGL ES vendor|renderer=|EGL .*initialized" /tmp/brazo-run/tmp/luciole-run.log | tail -4
' 30000 11-luciole.txt)"
echo "$LUC" > "$EV/11-luciole.txt"
if echo "$LUC" | grep -q 'class: dev.noctalia.luciole' && echo "$LUC" | grep -q 'Gate3Files\|files' && echo "$LUC" | grep -q 'Adreno'; then
    pass "Luciole window and OpenGL ES Adreno renderer"
else
    fail "Luciole"
fi
shot 11-luciole
kill_argv0 "/usr/bin/luciole"
sleep 0.5

say "== portal FileChooser + portal service =="
PORTAL="$(guest_env_out '
SIG=$(ls -t /tmp/brazo-run/hypr | head -1); export HYPRLAND_INSTANCE_SIGNATURE=$SIG
gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop \
  --method org.freedesktop.portal.FileChooser.OpenFile "" "" "{\"handle_token\": <\"gate3func\">, \"multiple\": <false>, \"directory\": <false>}" 2>&1 | head -2
sleep 1.5
hyprctl clients | grep -E "Window |class:|title:" | head -30
' 20000 12-portal.txt)"
echo "$PORTAL" > "$EV/12-portal.txt"
if echo "$PORTAL" | grep -q 'xdg-desktop-portal' && echo "$PORTAL" | grep -q 'xdg-desktop-portal-gtk'; then
    pass "xdg-desktop-portal FileChooser opens GTK dialog"
else
    fail "portal FileChooser dialog"
fi
shot 12-portal-filechooser
adb shell input keyevent KEYCODE_ESCAPE
sleep 1
PORTAL_AFTER="$(hypr_out 'hyprctl clients | grep -c "class: xdg-desktop-portal-gtk"' 10000 12-portal-after.txt | tr -d '\r ' | head -1)"
echo "portal_windows_after_escape=$PORTAL_AFTER" >> "$EV/12-portal.txt"
if [ "$PORTAL_AFTER" = "0" ]; then pass "portal FileChooser closes"; else fail "portal dialog close"; fi

say "== portal Screenshot/ScreenCast (xdg-desktop-portal-hyprland + PipeWire) =="
SCREEN="$(guest_env_out '
SIG=$(ls -t /tmp/brazo-run/hypr | head -1); export HYPRLAND_INSTANCE_SIGNATURE=$SIG
if [ -S /tmp/brazo-run/pipewire-0 ]; then echo "pipewire_socket=ok"; else echo "pipewire_socket=missing"; fi
gdbus introspect --session --dest org.freedesktop.impl.portal.desktop.hyprland \
  --object-path /org/freedesktop/portal/desktop 2>&1 | grep -E "interface org.freedesktop.impl.portal.(Screenshot|ScreenCast)" | head -4
rm -f /tmp/brazo-run/hypr/xdph_screenshot_*.png
gdbus call --session --dest org.freedesktop.impl.portal.PermissionStore --object-path /org/freedesktop/impl/portal/PermissionStore \
  --method org.freedesktop.impl.portal.PermissionStore.SetPermission screenshot true screenshot "" "[\"yes\"]" >/dev/null 2>&1 || true
gdbus call --session --dest org.freedesktop.portal.Desktop --object-path /org/freedesktop/portal/desktop \
  --method org.freedesktop.portal.Screenshot.Screenshot "" "{\"handle_token\": <\"gate3shot\">, \"interactive\": <false>}" 2>&1 | head -1
for i in $(seq 1 50); do ls /tmp/brazo-run/hypr/xdph_screenshot_*.png >/dev/null 2>&1 && break; sleep 0.2; done
ls -l /tmp/brazo-run/hypr/xdph_screenshot_*.png 2>/dev/null | head -2
' 30000 12b-portal-screenshot.txt)"
echo "$SCREEN" > "$EV/12b-portal-screenshot.txt"
if echo "$SCREEN" | grep -q 'pipewire_socket=ok' && \
   echo "$SCREEN" | grep -q 'interface org.freedesktop.impl.portal.Screenshot' && \
   echo "$SCREEN" | grep -q 'interface org.freedesktop.impl.portal.ScreenCast' && \
   echo "$SCREEN" | grep -q "objectpath '/org/freedesktop/portal/desktop/request" && \
   echo "$SCREEN" | grep -q 'xdph_screenshot_.*png'; then
    pass "portal Screenshot works via xdg-desktop-portal-hyprland; ScreenCast interface + PipeWire socket present"
else
    fail "portal Screenshot/ScreenCast"
fi

say "== Playwright Chromium =="
PW="$(guest_env_out '
export NODE_PATH=/opt/brazo/node/lib/node_modules
node - <<"JS"
const { chromium } = require("playwright");
(async () => {
  const b = await chromium.launch({ headless: true, args: ["--no-sandbox", "--disable-dev-shm-usage"] });
  const p = await b.newPage();
  await p.setContent("<h1>Playwright works</h1><script>document.title = \"ok\"</script>");
  console.log("title=" + await p.title());
  console.log("h1=" + await p.textContent("h1"));
  await p.screenshot({ path: process.env.HOME + "/gate3-demo/playwright.png" });
  await b.close();
  console.log("PLAYWRIGHT_OK");
})().catch(e => { console.error("PLAYWRIGHT_FAIL", e); process.exit(1); });
JS
echo "playwright_rc=$?"
' 60000 13-playwright.txt)"
echo "$PW" > "$EV/13-playwright.txt"
if echo "$PW" | grep -q 'PLAYWRIGHT_OK' && echo "$PW" | grep -q 'h1=Playwright works'; then pass "Playwright Chromium launch/page/screenshot"; else fail "Playwright Chromium"; fi
adb exec-out run-as "$PKG" cat files/home/gate3-demo/playwright.png > "$SHOTS/13-playwright.png" 2>/dev/null || true

say "== clipboard bridge =="
app_intent --es clipboard_set GATE3_CLIP_OK --es result g3-clip-set.txt
wait_file "$EXT/g3-clip-set.txt" 5 || true
CLIPSET="$(adb shell "cat $EXT/g3-clip-set.txt" 2>/dev/null | tr -d '\r')"
CLIPIN="$(guest_env_out 'wl-paste --no-newline 2>&1' 10000 14-clip-in.txt | tr -d '\r\n')"
echo "$CLIPSET" > "$EV/14-clipboard.txt"
echo "guest_read=$CLIPIN" >> "$EV/14-clipboard.txt"
guest_env 'printf GATE3_CLIP_BACK | wl-copy --type "text/plain;charset=utf-8"' 10000 14-clip-copy.txt >/dev/null 2>&1 || true
sleep 1
app_intent --es clipboard_out g3-clip-out.txt
wait_file "$EXT/g3-clip-out.txt" 5 || true
CLIPOUT="$(adb shell "cat $EXT/g3-clip-out.txt" 2>/dev/null | tr -d '\r')"
echo "$CLIPOUT" >> "$EV/14-clipboard.txt"
if echo "$CLIPSET" | grep -q CLIPBOARD_SET_OK && [ "$CLIPIN" = "GATE3_CLIP_OK" ] && echo "$CLIPOUT" | grep -q GATE3_CLIP_BACK; then
    pass "clipboard Android<->guest"
else
    fail "clipboard bridge"
fi

say "== measurements snapshot =="
{
    echo "=== dumpsys meminfo ($PKG) ==="
    adb shell "dumpsys meminfo $PKG" 2>/dev/null | head -45
    echo "=== dumpsys battery ==="
    adb shell "dumpsys battery" 2>/dev/null | grep -E 'level|temperature|status|voltage' | head -10
    echo "=== dumpsys cpuinfo (top) ==="
    adb shell "dumpsys cpuinfo" 2>/dev/null | head -20
    echo "=== session ready/launched ==="
    echo "ready=$(adb shell "run-as $PKG cat files/run/session-ready" 2>/dev/null | tr -d '\r')"
    echo "launched=$(adb shell "run-as $PKG cat files/run/session-launched" 2>/dev/null | tr -d '\r')"
} > "$EV/15-measurements.txt" 2>&1

say "== persistent home across clean stop/start =="
MARK="GATE3_PERSIST_$(date +%s)"
guest_env "printf '%s\\n' '$MARK' > \"\$HOME/gate3-demo/persist.txt\"; cat \"\$HOME/gate3-demo/persist.txt\"" 10000 16-persist-write.txt > "$EV/16-persist-before.txt" 2>&1 || true
adb shell "am start -n $PKG/.MainActivity --ez stop_session true" >/dev/null 2>&1 || true
wait_session_stopped 25 || true
adb shell "run-as $PKG ls files/run" > "$EV/16-run-after-stop.txt" 2>&1 || true
start_session_bg
READY2=0
if wait_session_ready 250; then READY2=1; fi
sleep 1
PERSIST="$(guest_env_out 'cat "$HOME/gate3-demo/persist.txt" 2>&1; ls "$HOME/.config/mozilla/firefox/profiles.ini" "$HOME/.zshrc" 2>&1' 15000 16-persist-after.txt)"
echo "$PERSIST" > "$EV/16-persist-after.txt"
if [ "$READY2" = 1 ] && echo "$PERSIST" | grep -q "$MARK" && echo "$PERSIST" | grep -q profiles.ini; then
    pass "persistent home survives clean session stop/start (user data + dotfiles + Firefox profile)"
else
    fail "persistent home across session restart"
fi
adb shell 'ps -A -o PID,PPID,NAME,ARGS' > "$EV/16-host-processes.txt" 2>&1 || true
if ! grep -Eiq '(^|[ /])(proot|termux|termux-x11)([ /]|$)' "$EV/16-host-processes.txt"; then
    pass "no proot/Termux/X11 wrapper after session restart"
else
    fail "proot/Termux after restart"
fi

say "== summary =="
PASS_COUNT="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAIL_COUNT="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "PASS=$PASS_COUNT FAIL=$FAIL_COUNT" | tee -a "$SUMMARY" "$LOG"
[ "$FAIL_COUNT" = 0 ]
