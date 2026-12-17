# Cortex (hook and exec launcher)

Brazo Native's `libbrazo-hook.so` and `libdexec.so` are derived from Cortex, an
Apache-2.0 Android terminal project that runs Ubuntu 26.04 arm64 programs with
an `LD_PRELOAD` library and a freestanding exec runner.

- **Upstream:** <https://github.com/ssfuisu/cortex>
- **Commit pinned:** `47190a58589dd6b774296a819ad738d71b2add84`
  (`Release 1.30.7: static and raw-syscall programs, Go after updates, NDK r31`,
  2026-12-17)
- **Licence:** Apache License 2.0 — full text in [`LICENSE`](LICENSE)
- **Source files copied:**
  - `app/src/main/cpp/cortex-hook.c` → `native/hook/brazo-hook.c`
  - `app/src/main/cpp/hook/*.c` → `native/hook/hook/*.c`
  - `app/src/main/cpp/exec_sites.h` → `native/hook/exec_sites.h`
  - `app/src/main/cpp/gosys/{gosys.c,gosys_abi.h,gosys.ld}` →
    `native/hook/gosys/`
  - `app/src/main/cpp/cortex-exec.c` → `native/exec/brazo-exec.c`
  - `scripts/build-gosys.sh` → `native/hook/build-gosys.sh` (adapted tool
    detection for an arm64 build container)

## Modifications for Brazo Native

- Renamed the Cortex namespace to Brazo Native (`CORTEX_*` → `BRAZO_*`,
  `cortex_*` → `brazo_*`, `libcortex-hook.so` → `libbrazo-hook.so`,
  `libcortex-exec.so` → `libdexec.so`, `/var/lib/cortex` → `/var/lib/brazo`,
  `user.cortex.*` xattrs → `user.brazo.*`).
- Added a "Derived from Cortex" header notice to each copied source file.
- The glibc loader/libc byte patching in `/scripts/patch-bootstrap-ld.py` was
  re-implemented in `image/patch_loader_guard.py` with a strict build-ID/SHA-256
  allowlist (see `image/allowed-loaders.json`) for the pinned Ubuntu 26.04
  snapshot (`2.43-2ubuntu2.8`).
- `native/hook/build-gosys.sh` uses the native `gcc`/`ld` toolchain when run on
  an aarch64 host (the pinned arm64 build container) as well as the cross
  toolchain fallback.

The full Apache-2.0 notice and licence are preserved in this directory; the
Brazo Native project as a whole is distributed under GPL-3.0.
