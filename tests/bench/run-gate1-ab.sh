#!/usr/bin/env bash
# Gate 1 A/B benchmark: existing Brazo (Termux proot container
# brazo-debian-testing) vs Brazo Native guest, interleaved across runs.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
SCRIPT="$ROOT/tests/bench/bench-guest.sh"
OUT="$ROOT/out/gate1/bench"
RAW="$OUT/raw"
RUNS="${RUNS:-5}"
EXT=/sdcard/Android/data/dev.fervflow.brazonative/files
BASELINE_CONTAINER="brazo-debian-testing"

mkdir -p "$RAW"
rm -f "$RAW"/*.txt
adb push "$SCRIPT" "$EXT/bench-guest.sh" >/dev/null

{
    date -u '+%Y-%m-%dT%H:%M:%SZ'
    adb devices -l
    adb shell getprop ro.product.model
    adb shell getprop ro.build.version.release
    adb shell dumpsys battery | grep -E 'level|temperature|status' || true
} > "$OUT/device-state-start.txt"

run_baseline() {
    local label="$1"
    adb shell "run-as com.termux sh -c 'P=/data/data/com.termux/files/usr; export PREFIX=\$P HOME=/data/data/com.termux/files/home PATH=\$P/bin:\$PATH LD_LIBRARY_PATH=\$P/lib; exec proot-distro login $BASELINE_CONTAINER --user fer -- /bin/sh -s'" \
        < "$SCRIPT" > "$RAW/baseline-$label.txt" 2>&1
}

run_native() {
    local label="$1"
    local remote="$EXT/bench-$label.txt"
    adb shell rm -f "$remote"
    adb shell "am force-stop dev.fervflow.brazonative; am start -W -n dev.fervflow.brazonative/.MainActivity --es script_file bench-guest.sh --es result bench-$label.txt --el timeout_ms 900000" >/dev/null
    for _ in $(seq 1 600); do
        if adb shell test -f "$remote"; then
            adb shell cat "$remote" > "$RAW/native-$label.txt"
            adb shell rm -f "$remote"
            return 0
        fi
        sleep 1
    done
    echo "error: native benchmark $label timed out" >&2
    return 1
}

echo "==> warmup (baseline then native)"
run_baseline warmup
run_native warmup

for i in $(seq 1 "$RUNS"); do
    if (( i % 2 == 1 )); then
        echo "==> run $i: baseline"
        run_baseline "run$i"
        echo "==> run $i: native"
        run_native "run$i"
    else
        echo "==> run $i: native"
        run_native "run$i"
        echo "==> run $i: baseline"
        run_baseline "run$i"
    fi
done

{
    date -u '+%Y-%m-%dT%H:%M:%SZ'
    adb shell dumpsys battery | grep -E 'level|temperature|status' || true
} > "$OUT/device-state-end.txt"

python3 "$ROOT/tests/bench/analyze.py" "$OUT" "$RUNS" | tee "$OUT/summary.md"
