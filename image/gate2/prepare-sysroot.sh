#!/usr/bin/env bash
# Export the arm64 Ubuntu 26.04 sysroot image built by image/gate2/Dockerfile
# into a host directory for cross-compilation.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$WORK/sysroot"
mkdir -p "$WORK"

echo "==> Building sysroot image (linux/arm64)"
docker build --platform linux/arm64 \
    -f "$ROOT/image/gate2/Dockerfile" \
    --target sysroot \
    -t brazo-gate2-sysroot \
    "$ROOT"

echo "==> Exporting sysroot to $SYSROOT"
CID="$(docker create --platform linux/arm64 brazo-gate2-sysroot)"
docker export "$CID" > "$WORK/sysroot.tar"
docker rm "$CID" >/dev/null
rm -rf "$SYSROOT"
mkdir -p "$SYSROOT"
tar -xf "$WORK/sysroot.tar" -C "$SYSROOT"
rm -f "$WORK/sysroot.tar"
echo "sysroot ready: $SYSROOT ($(du -sh "$SYSROOT" | cut -f1))"
