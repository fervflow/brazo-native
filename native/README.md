# Native components

Gate 1 implemented (2026-12-17):

- `exec/brazo-exec.c` — `libdexec.so` freestanding exec launcher (from Cortex,
  renamed; resets inherited Android signal mask/dispositions at launch).
- `hook/` — Cortex-derived `LD_PRELOAD` hook (`brazo-hook.c` + `hook/*.c` +
  `gosys/` + `build-gosys.sh`) built as `libbrazo-hook.so`; Apache-2.0 notices
  and modification list in `third_party/cortex/`.
- `display/` — not started (Gate 2).

Build with `tools/build-native.sh` (Docker linux/arm64 Ubuntu 26.04 container,
16 KB-page aligned, glibc <= 2.43 verified).
