#!/usr/bin/env bash
# Build the static C, Go and Rust test programs for the Gate 1 image.
# Runs inside the arm64 Ubuntu 26.04 builder container.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
OUT="${1:?usage: build-static.sh OUT_DIR}"
mkdir -p "$OUT"

gcc -O2 -static -Wall -Wextra -o "$OUT/static_c" "$HERE/static_c.c"

# Dynamic correctness-matrix helper (runs with the glibc hook loaded)
gcc -O2 -Wall -Wextra -o "$OUT/matrix_helpers" "$HERE/matrix_helpers.c"

(
    cd "$HERE/static_go"
    CGO_ENABLED=0 GOOS=linux GOARCH=arm64 \
        go build -trimpath -ldflags "-s -w" -o "$OUT/static_go" .
)

rustc -O -C target-feature=+crt-static -C relocation-model=static \
    -o "$OUT/static_rust" "$HERE/static_rust.rs"

for bin in static_c static_go static_rust; do
    if readelf -lW "$OUT/$bin" | grep -q ' INTERP '; then
        echo "error: $bin is not statically linked (has PT_INTERP)" >&2
        exit 1
    fi
    file "$OUT/$bin"
done
