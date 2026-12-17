#!/usr/bin/env bash
# Host sanity check: the built rootfs binaries (patched glibc/loader, static
# test programs, matrix helper) also run in a plain arm64 Linux container without
# Android's app seccomp filter. The reference device itself has the real app
# filter, so its matrix run is the primary blocked-syscall check.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

if ! docker image inspect brazo-native-gate1-rootfs >/dev/null 2>&1; then
    echo "skip: brazo-native-gate1-rootfs image not built"
    exit 0
fi

docker run --rm --platform linux/arm64 brazo-native-gate1-rootfs /bin/bash -c '
set -euo pipefail
export LD_LIBRARY_PATH=/usr/lib/aarch64-linux-gnu:/lib/aarch64-linux-gnu:/usr/lib:/lib
echo "== patched libc/loader + tools without Android app filter =="
/bin/bash --version | head -1
/usr/bin/python3 --version
/usr/bin/git --version
/usr/local/tests/matrix_helpers ids
/usr/local/tests/matrix_helpers termios
/usr/local/tests/matrix_helpers memfd
/usr/local/tests/matrix_helpers sysv_shm
/usr/local/tests/matrix_helpers posix_shm
/usr/local/tests/static_c | grep -q "static-c: done"
/usr/local/tests/static_go | grep -q "static-go: done"
/usr/local/tests/static_rust | grep -q "static-rust: done"
echo "PASS: no-filter container sanity checks"
' 2>&1 | tail -20
