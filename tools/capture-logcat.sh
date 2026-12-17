#!/usr/bin/env bash
# Capture device logcat into logs/ (gitignored). Ctrl-C stops the capture.
# Usage: tools/capture-logcat.sh [output-file]
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

OUT="${1:-$ROOT/logs/logcat-$(date -u +%Y%m%dT%H%M%SZ).log}"
mkdir -p "$(dirname "$OUT")"
echo "Capturing logcat to $OUT (Ctrl-C to stop)..."
adb logcat -v threadtime | tee "$OUT"
