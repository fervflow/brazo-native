#!/usr/bin/env bash
# Gate 3 WP5 update/rollback/error-path test driver.
# Uses a localhost reverse tunnel and Range-capable HTTP server to test:
#   rollback to previous Gate 2 image and back, resumable URL download+import,
#   wrong signature, wrong archive checksum, low free space, runtime ABI mismatch,
#   and persistent home preservation across every switch.
# usage: tools/device-gate3-update.sh [evidence_dir]
set -uo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

EV="${1:-$ROOT/research/2026-12-20-gate3-followup-eza-evidence/update}"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
PKG=dev.fervflow.brazonative
GATE3_ID="${GATE3_IMAGE_ID:-gate3-20261220c}"
PORT=18080
BASE="http://localhost:$PORT"
SERVE="/tmp/opencode/gate3-update-serve"
SERVER_LOG="/tmp/opencode/gate3-update-server.log"
mkdir -p "$EV"
LOG="$EV/update.log"
SUMMARY="$EV/update-summary.txt"
: > "$LOG"
: > "$SUMMARY"

say() { echo "[$(date +%H:%M:%S)] $*" | tee -a "$LOG"; }
pass() { echo "PASS $*" | tee -a "$SUMMARY" "$LOG"; }
fail() { echo "FAIL $*" | tee -a "$SUMMARY" "$LOG"; }
wait_file() { # path timeout_s
    local f="$1" t="${2:-20}" i
    for ((i=0; i<t*5; i++)); do
        adb shell test -f "$f" 2>/dev/null && return 0
        sleep 0.2
    done
    return 1
}
wait_session_stopped() {
    local i
    for ((i=0; i<25*5; i++)); do
        adb shell "run-as $PKG test -e files/run/session-ready" 2>/dev/null || { sleep 0.5; return 0; }
        sleep 0.2
    done
    return 1
}
active() { adb shell "run-as $PKG cat files/state/active_image.txt 2>/dev/null" | tr -d '\r'; }
previous() { adb shell "run-as $PKG cat files/state/previous_image.txt 2>/dev/null" | tr -d '\r'; }
home_marker() { adb shell "run-as $PKG cat files/home/gate3-demo/update-persist.txt 2>/dev/null" | tr -d '\r'; }
start_app_intent() {
    adb shell "am start -n $PKG/.MainActivity $*" >/dev/null 2>&1 || true
}
wait_result() { # filename
    adb shell "rm -f $EXT/$1" 2>/dev/null || true
}
read_result() { # filename
    adb shell "cat $EXT/$1" 2>/dev/null | tr -d '\r'
}
sign_manifest() { # in out
    openssl pkeyutl -sign -rawin -inkey "$ROOT/.toolchain/signing/brazo-dev-ed25519.pem" -in "$1" -out "$2"
}

say "== prepare local HTTP server and clean app session =="
pkill -f "$ROOT/tools/gate3-update-server.py" 2>/dev/null || true
rm -rf "$SERVE" "$SERVER_LOG"
mkdir -p "$SERVE/good" "$SERVE/badsig" "$SERVE/badsum" "$SERVE/lowspace" "$SERVE/badabi"
cp -f "$ROOT/out/gate2/manifest.json" "$SERVE/good/manifest.json"
cp -f "$ROOT/out/gate2/manifest.json.sig" "$SERVE/good/manifest.json.sig"
cp -f "$ROOT/out/gate2/gate2-rootfs.tar.gz" "$SERVE/good/rootfs.tar.gz"
python3 "$ROOT/tools/gate3-update-server.py" "$SERVE" "$PORT" "$SERVER_LOG" >/dev/null 2>&1 &
SERVER_PID=$!
cleanup() {
    kill "$SERVER_PID" 2>/dev/null || true
    adb reverse --remove tcp:"$PORT" >/dev/null 2>&1 || true
}
trap cleanup EXIT
adb reverse tcp:"$PORT" tcp:"$PORT" >/dev/null
sleep 0.5

start_app_intent --ez stop_session true
wait_session_stopped || true
adb shell am force-stop "$PKG"
sleep 1
adb shell "run-as $PKG sh -c 'mkdir -p files/home/gate3-demo; printf GATE3_UPDATE_PERSIST > files/home/gate3-demo/update-persist.txt'"
MARK="$(home_marker)"
echo "home_marker=$MARK initial_active=$(active) initial_previous=$(previous)" > "$EV/00-initial.txt"
say "initial active=$(active) previous=$(previous) marker=$MARK"

say "== rollback to previous Gate 2 image and back =="
for n in 1 2; do
    wait_result "rollback$n.txt"
    adb shell "am start -W -n $PKG/.MainActivity --ez rollback true --es result rollback$n.txt" >/dev/null 2>&1
    wait_file "$EXT/rollback$n.txt" 30 || true
    R="$(read_result "rollback$n.txt")"
    echo "$R" > "$EV/01-rollback-$n.txt"
    echo "active_after=$(active) previous_after=$(previous) marker_after=$(home_marker)" >> "$EV/01-rollback-$n.txt"
done
R1="$(cat "$EV/01-rollback-1.txt")"
R2="$(cat "$EV/01-rollback-2.txt")"
if echo "$R1" | grep -q 'ROLLBACK_OK image=gate2-20261217' && echo "$R1" | grep -q 'marker_after=GATE3_UPDATE_PERSIST' && \
   echo "$R2" | grep -q "ROLLBACK_OK image=$GATE3_ID" && echo "$R2" | grep -q 'marker_after=GATE3_UPDATE_PERSIST'; then
    pass "rollback Gate 3 -> Gate 2 -> Gate 3 with persistent home preserved"
else
    fail "rollback sequence"
fi
if [ "$(active)" = "$GATE3_ID" ] && [ "$(previous)" = "gate2-20261217" ]; then pass "rollback restores active/previous state"; else fail "rollback state ($(active)/$(previous))"; fi

say "== resumable URL download + import (Gate 2 archive via Range server) =="
# Preseed 1 MiB partial archive; the app must send Range: bytes=1048576- and resume.
head -c 1048576 "$ROOT/out/gate2/gate2-rootfs.tar.gz" > /tmp/opencode/gate2-partial.bin
adb shell "rm -f $EXT/brazo-manifest.json $EXT/brazo-manifest.json.sig $EXT/brazo-rootfs.tar.gz $EXT/brazo-rootfs.tar.gz.part" 2>/dev/null || true
adb push /tmp/opencode/gate2-partial.bin "$EXT/brazo-rootfs.tar.gz.part" >/dev/null
wait_result "download-resume.txt"
adb shell "am start -n $PKG/.MainActivity --es download_url $BASE/good --es result download-resume.txt" >/dev/null 2>&1
wait_file "$EXT/download-resume.txt" 240 || true
DR="$(read_result "download-resume.txt")"
{
    echo "$DR"
    echo "active_after=$(active) previous_after=$(previous) marker_after=$(home_marker)"
    echo "--- server log matching rootfs.tar.gz ---"
    grep -E 'rootfs\.tar\.gz' "$SERVER_LOG" | tail -5
} > "$EV/02-download-resume.txt"
if echo "$DR" | grep -q 'DOWNLOAD_OK image=gate2-20261217' && \
   grep -q 'range=bytes=1048576-' "$SERVER_LOG" && \
   [ "$(active)" = "gate2-20261217" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
    pass "resumable download (Range bytes=1048576-) + import + switch, home preserved"
else
    fail "resumable download/import"
fi
if [ "$(active)" = "gate2-20261217" ]; then
    wait_result "rollback-back.txt"
    adb shell "am start -W -n $PKG/.MainActivity --ez rollback true --es result rollback-back.txt" >/dev/null 2>&1
    wait_file "$EXT/rollback-back.txt" 30 || true
    RB="$(read_result "rollback-back.txt")"
    echo "$RB" > "$EV/02-rollback-back.txt"
    echo "active_after=$(active) previous_after=$(previous) marker_after=$(home_marker)" >> "$EV/02-rollback-back.txt"
    if echo "$RB" | grep -q "ROLLBACK_OK image=$GATE3_ID" && [ "$(active)" = "$GATE3_ID" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
        pass "rollback back to Gate 3 after URL update, home preserved"
    else
        fail "rollback back after URL update"
    fi
else
    echo "rollback back skipped; active is $(active)" > "$EV/02-rollback-back.txt"
    fail "rollback back after URL update (download did not switch to Gate 2)"
fi
adb shell "rm -f $EXT/brazo-manifest.json $EXT/brazo-manifest.json.sig $EXT/brazo-rootfs.tar.gz $EXT/brazo-rootfs.tar.gz.part" 2>/dev/null || true

say "== signed-manifest error paths =="
# 1. Wrong signature: alter the manifest without re-signing.
cp -f "$ROOT/out/gate2/manifest.json" "$SERVE/badsig/manifest.json"
cp -f "$ROOT/out/gate2/manifest.json.sig" "$SERVE/badsig/manifest.json.sig"
python3 - "$SERVE/badsig/manifest.json" <<'PY'
import json, sys
p = sys.argv[1]
d = json.load(open(p))
d["human_version"] = d.get("human_version", "") + " tampered"
json.dump(d, open(p, "w"), indent=2, sort_keys=True)
PY
wait_result "wrong-signature.txt"
adb shell "am start -n $PKG/.MainActivity --es download_url $BASE/badsig --es result wrong-signature.txt" >/dev/null 2>&1
wait_file "$EXT/wrong-signature.txt" 30 || true
WS="$(read_result "wrong-signature.txt")"
{ echo "$WS"; echo "active_after=$(active) marker_after=$(home_marker)"; } > "$EV/03-wrong-signature.txt"
if echo "$WS" | grep -q 'DOWNLOAD_FAILED' && echo "$WS" | grep -q 'signature verification failed' && [ "$(active)" = "$GATE3_ID" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
    pass "wrong manifest signature refused, active image/home intact"
else
    fail "wrong signature path ($WS)"
fi

# 2. Wrong archive checksum: validly signed manifest pointing at a 4-byte archive.
python3 - "$ROOT/out/gate2/manifest.json" "$SERVE/badsum/manifest.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["image_id"] = "gate3-badsum"
d["archive"]["size"] = 4
d["archive"]["sha256"] = "0" * 64
json.dump(d, open(sys.argv[2], "w"), indent=2, sort_keys=True)
open(sys.argv[2] + ".sig.tmp", "w").close()
PY
printf 'BAD\n' > "$SERVE/badsum/rootfs.tar.gz"
sign_manifest "$SERVE/badsum/manifest.json" "$SERVE/badsum/manifest.json.sig"
wait_result "bad-checksum.txt"
adb shell "am start -n $PKG/.MainActivity --es download_url $BASE/badsum --es result bad-checksum.txt" >/dev/null 2>&1
wait_file "$EXT/bad-checksum.txt" 45 || true
BC="$(read_result "bad-checksum.txt")"
{ echo "$BC"; echo "active_after=$(active) marker_after=$(home_marker)"; } > "$EV/04-bad-checksum.txt"
if echo "$BC" | grep -q 'DOWNLOAD_FAILED' && echo "$BC" | grep -q 'checksum/size mismatch' && [ "$(active)" = "$GATE3_ID" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
    pass "wrong archive checksum refused before extraction, active/home intact"
else
    fail "bad checksum path ($BC)"
fi

# 3. Low free space guard: signed manifest claims a 1e15-byte archive.
python3 - "$ROOT/out/gate2/manifest.json" "$SERVE/lowspace/manifest.json" <<'PY'
import json, sys
d = json.load(open(sys.argv[1]))
d["image_id"] = "gate3-lowspace"
d["archive"]["size"] = 10**15
d["archive"]["sha256"] = "0" * 64
json.dump(d, open(sys.argv[2], "w"), indent=2, sort_keys=True)
PY
sign_manifest "$SERVE/lowspace/manifest.json" "$SERVE/lowspace/manifest.json.sig"
wait_result "low-space.txt"
adb shell "am start -n $PKG/.MainActivity --es download_url $BASE/lowspace --es result low-space.txt" >/dev/null 2>&1
wait_file "$EXT/low-space.txt" 30 || true
LS="$(read_result "low-space.txt")"
{ echo "$LS"; echo "active_after=$(active) marker_after=$(home_marker)"; } > "$EV/05-low-space.txt"
if echo "$LS" | grep -q 'DOWNLOAD_FAILED' && echo "$LS" | grep -q 'insufficient free space' && [ "$(active)" = "$GATE3_ID" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
    pass "low-space guard refuses update, active/home intact"
else
    fail "low space path ($LS)"
fi

# 4. Runtime ABI mismatch: validly signed manifest + tiny valid archive; switch must roll back.
mkdir -p /tmp/opencode/empty-tar && tar -czf "$SERVE/badabi/rootfs.tar.gz" -C /tmp/opencode/empty-tar .
python3 - "$ROOT/out/gate2/manifest.json" "$SERVE/badabi/manifest.json" "$SERVE/badabi/rootfs.tar.gz" <<'PY'
import hashlib, json, os, sys
src, dst, arch = sys.argv[1:]
d = json.load(open(src))
data = open(arch, "rb").read()
d["image_id"] = "gate3-badabi"
d["runtime_abi"] = 99
d["archive"]["size"] = len(data)
d["archive"]["sha256"] = hashlib.sha256(data).hexdigest()
json.dump(d, open(dst, "w"), indent=2, sort_keys=True)
PY
sign_manifest "$SERVE/badabi/manifest.json" "$SERVE/badabi/manifest.json.sig"
wait_result "bad-abi.txt"
adb shell "am start -n $PKG/.MainActivity --es download_url $BASE/badabi --es result bad-abi.txt" >/dev/null 2>&1
wait_file "$EXT/bad-abi.txt" 45 || true
BA="$(read_result "bad-abi.txt")"
{ echo "$BA"; echo "active_after=$(active) marker_after=$(home_marker)"; } > "$EV/06-bad-abi.txt"
if echo "$BA" | grep -q 'DOWNLOAD_FAILED' && echo "$BA" | grep -q 'runtime ABI mismatch' && [ "$(active)" = "$GATE3_ID" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
    pass "runtime ABI mismatch refused and failed update rolled back atomically, active/home intact"
else
    fail "runtime ABI path ($BA)"
fi
if ! adb shell "run-as $PKG test -e files/images/gate3-badabi/rootfs" 2>/dev/null && \
   ! adb shell "run-as $PKG test -e files/images/gate3-badabi/manifest.json" 2>/dev/null; then
    pass "failed ABI update left no half-switched rootfs/manifest"
else
    fail "failed ABI update left a rootfs/manifest behind"
fi

say "== restart session on Gate 3 after update tests =="
adb shell "rm -f $EXT/session-start.txt" 2>/dev/null || true
adb shell "am start -n $PKG/.MainActivity --ez start_session true --es session_log session.log --es result session-start.txt" >/dev/null 2>&1 || true
READY=0
for _ in $(seq 1 200); do
    if adb shell "run-as $PKG test -s files/run/session-ready" 2>/dev/null; then READY=1; break; fi
    sleep 0.2
done
echo "ready=$READY active=$(active) previous=$(previous) marker=$(home_marker)" > "$EV/07-final-session.txt"
if [ "$READY" = 1 ] && [ "$(active)" = "$GATE3_ID" ] && [ "$(previous)" = "gate2-20261217" ] && [ "$(home_marker)" = "GATE3_UPDATE_PERSIST" ]; then
    pass "Gate 3 session starts cleanly after update/rollback tests"
else
    fail "final session after updates"
fi
adb shell "logcat -d -v time 2>/dev/null | grep -E 'FATAL EXCEPTION|Fatal signal|am_crash.*dev\.fervflow' | tail -5" > "$EV/07-crash-check.txt" 2>&1 || true

say "== summary =="
PASS_COUNT="$(grep -c '^PASS ' "$SUMMARY" || true)"
FAIL_COUNT="$(grep -c '^FAIL ' "$SUMMARY" || true)"
echo "PASS=$PASS_COUNT FAIL=$FAIL_COUNT" | tee -a "$SUMMARY" "$LOG"
[ "$FAIL_COUNT" = 0 ]
