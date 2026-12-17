# Native components

Not started in WP0. Planned per `PLAN.md`:

- `exec/` — `libdexec.so` sources and tests (Gate 1)
- `hook/` — Cortex-derived `LD_PRELOAD` hook, tests, seccomp simulator (Gate 1)
- `display/` — app-side Wayland server, renderer, input bridge (Gate 2)

Gate 1 must not start until the WP0 empty debug APK builds, installs and launches
on the reference tablet.
