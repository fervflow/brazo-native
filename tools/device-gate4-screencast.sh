#!/usr/bin/env bash
# Gate 4 carry-over: full ScreenCast portal handshake validation.
# Uses /usr/local/bin/brazo-screencast-probe (single D-Bus connection:
# CreateSession -> SelectSources(monitor) -> Start -> Close) with a temporary
# fake picker configured via xdph.conf so the interactive share-picker step is
# deterministic. Restores the previous xdph config and skips the fake picker
# afterwards. Requires an active session.
# usage: tools/device-gate4-screencast.sh [evidence_dir]
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-23-gate4-evidence/screencast}"
mkdir -p "$EV"
PKG=dev.fervflow.brazonative
LOG="$EV/screencast.log"
SUMMARY="$EV/screencast-summary.txt"
: > "$LOG"; : > "$SUMMARY"
say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }

if ! adb shell "run-as $PKG test -s files/run/session-ready" 2>/dev/null; then
    adb shell "am start -n $PKG/.MainActivity --ez start_session true --es session_log session.log" >/dev/null 2>&1 || true
    for _ in $(seq 1 250); do
        adb shell "run-as $PKG test -s files/run/session-ready" 2>/dev/null && break
        sleep 0.2
    done
fi

GUEST_CMD="$(cat <<'GUEST'
. /etc/brazo/brazo-env.sh
. /data/user/0/dev.fervflow.brazonative/files/run/session-env.sh
export HYPRLAND_INSTANCE_SIGNATURE=$(ls -t $XDG_RUNTIME_DIR/hypr | head -1)
TMP=/tmp/brazo-run/tmp; mkdir -p "$TMP"
BACKUP=""
if [ -f "$HOME/.config/hypr/xdph.conf" ]; then
    cp "$HOME/.config/hypr/xdph.conf" "$TMP/xdph.conf.bak"
    BACKUP=1
fi
kill_xdph() {
python3 - <<'PY'
import os, signal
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
    toks = [t.decode('utf-8', 'replace') for t in raw.split(b'\0') if t]
    prog = ''
    for i, t in enumerate(toks):
        if t == '--argv0' and i + 1 < len(toks):
            prog = toks[i + 1]
            break
    if 'xdg-desktop-portal-hyprland' in prog:
        try:
            os.kill(pid, signal.SIGTERM)
            print('killed_xdph=%d' % pid)
        except Exception:
            pass
PY
    sleep 0.8
}
kill_xdph
cat > "$TMP/fake-picker" <<'PY'
#!/usr/bin/env python3
import os
s = os.environ.get("XDPH_OUTPUT_SHARING_LIST", "").strip()
if not s:
    print("[SELECTION]/")
    raise SystemExit(1)
first = s.split(";")[0]
num, rest = first.split(":", 1)
n = int(num)
name = rest[:n]
print(f"[SELECTION]/screen:{name}")
PY
chmod +x "$TMP/fake-picker"
mkdir -p "$HOME/.config/hypr"
cat > "$HOME/.config/hypr/xdph.conf" <<'CONF'
screencopy {
    custom_picker_binary = /tmp/brazo-run/tmp/fake-picker
}
CONF
gdbus call --session --dest org.freedesktop.impl.portal.PermissionStore \
  --object-path /org/freedesktop/impl/portal/PermissionStore \
  --method org.freedesktop.impl.portal.PermissionStore.SetPermission \
  screencast true screencast "" '["yes"]' >/dev/null 2>&1 || true
if [ -S /tmp/brazo-run/pipewire-0 ]; then echo "pipewire_socket=ok"; else echo "pipewire_socket=missing"; fi
brazo-screencast-probe
rc=$?
echo "probe_rc=$rc"
if [ -n "$BACKUP" ]; then
    mv "$TMP/xdph.conf.bak" "$HOME/.config/hypr/xdph.conf"
else
    rm -f "$HOME/.config/hypr/xdph.conf"
fi
rm -f "$TMP/fake-picker"
kill_xdph
exit $rc
GUEST
)"

say "== running ScreenCast portal handshake probe =="
OUT="$("$ROOT/tools/device-gate3-guest.sh" "$GUEST_CMD" 60000 g4-screencast.txt 2>&1)"
echo "$OUT" | tee -a "$LOG"
echo "$OUT" | awk '/^STDOUT_BEGIN/{p=1;next}/^STDOUT_END/{p=0}p' > "$EV/probe-output.txt"
BODY="$(cat "$EV/probe-output.txt")"
if echo "$BODY" | grep -q '^pipewire_socket=ok$' && \
   echo "$BODY" | grep -q '^create_response=0$' && \
   echo "$BODY" | grep -q '^select_response=0$' && \
   echo "$BODY" | grep -q '^start_response=0$' && \
   echo "$BODY" | grep -q '^streams=1$' && \
   echo "$BODY" | grep -q '^stream0_size=2560x1600$' && \
   echo "$BODY" | grep -q '^close=ok$' && \
   echo "$BODY" | grep -q '^SCREENCAST_OK$'; then
    pass "ScreenCast portal handshake CreateSession/SelectSources/Start returns a 2560x1600 PipeWire stream"
else
    fail "ScreenCast portal handshake"
fi
PASS_COUNT="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAIL_COUNT="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "PASS=$PASS_COUNT FAIL=$FAIL_COUNT" | tee -a "$SUMMARY" "$LOG"
[ "$FAIL_COUNT" = 0 ]
