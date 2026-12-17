#!/usr/bin/env bash
# WP0 host environment check: confirm Docker can run a linux/arm64 container.
# The real Ubuntu 26.04 image build belongs to WP1 (image/build-image.sh).
set -euo pipefail

IMAGE="${BRAZO_ARM64_CHECK_IMAGE:-ubuntu:26.04}"
echo "Checking Docker linux/arm64 execution with $IMAGE ..."
ARCH="$(docker run --rm --platform linux/arm64 "$IMAGE" uname -m)"
echo "Container architecture: $ARCH"
if [[ "$ARCH" != "aarch64" ]]; then
    echo "error: expected aarch64 from linux/arm64 container, got: $ARCH" >&2
    exit 1
fi
echo "OK: linux/arm64 containers run on this host."
