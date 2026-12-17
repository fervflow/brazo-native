# Brazo Native

**Status:** WP0 complete (2026-12-17): GPL-3.0 repo scaffold, project-local
Android SDK/NDK/JDK toolchain, Gradle wrapper and an empty Kotlin debug APK
built, installed and launched on the reference tablet. Gate 1 has not started.
**Parent brief:** [`../brazo-native-plan.md`](../brazo-native-plan.md)
**Reference device:** Redmi Pad 2 Pro — Snapdragon 7s Gen 4, Adreno 810, 8 GB
RAM, Android 16, kernel 6.1.157, 4K pages, unrooted.

Brazo Native is a separate GPL-3.0 Android application: an app-hosted Wayland
display with a nested Hyprland desktop and a native Ubuntu 26.04 arm64 userland,
with no Termux, Termux:X11, proot or apt on the hot path. The existing MIT
`../brazo/` Termux installer and the parent guides are separate and are not
modified by this workspace.

## Start here

| Document | What it covers |
|---|---|
| [`AGENTS.md`](AGENTS.md) | Operating brief for the implementing agent: read order, confirmed decisions, gate order, constraints, toolchain conventions, environment handoff |
| [`PLAN.md`](PLAN.md) | Full implementation plan: architecture, stack, work packages, gates, packaging, risks, effort and execution order |
| [`SETUP.md`](SETUP.md) | Verified host/tablet state, approved provisioning, and setup still needing the owner |
| [`decisions/gate-0.md`](decisions/gate-0.md) | Confirmed decisions and deferred items |
| [`spikes/gate-1-and-gate-2.md`](spikes/gate-1-and-gate-2.md) | Acceptance tests and benchmark protocol for the first two spikes |

## Confirmed v1 stack

| Role | Choice |
|---|---|
| Licence | GPL-3.0 |
| OS base | Pinned Ubuntu 26.04 LTS arm64 image, no apt in v1 |
| Runtime | Cortex-derived native hook + `libdexec.so`, no proot |
| Display | App-hosted Wayland display server presenting into the Android surface |
| Compositor / WM | Hyprland 0.57.2 + Android-patched Aquamarine 0.16.0, with XWayland; Sway only as gate fallback |
| Terminal | Kitty |
| Editor | **Zed** (official arm64); VS Code optional after the MVP; Neovim/LazyVim deferred |
| Browser | Firefox from Mozilla's arm64 package; Chrome/Helium optional later |
| File manager | Luciole v1.2.0; Nautilus fallback if Gate 3 fails |
| Launcher | fuzzel |
| On-screen keyboard | wvkbd or equivalent |
| Shell / dotfiles | zsh + bash bridge + `fervflow/dotfiles` |
| Dev tools | git, mise, Node LTS, Python, pnpm, Playwright Chromium, opencode, compilers |
| Packaging | Small APK + first-run signed Ubuntu image; atomic switch, rollback, separate home |

## WP0 build and install

The Android app layer is **Kotlin** (AGP 9.5.3 built-in Kotlin, no
`org.jetbrains.kotlin.android` plugin); native components will be **C/C++** via
the NDK. All project tools live under `.toolchain/` (gitignored):
cmdline-tools 19.0, platform-tools 37.0.3, `platforms;android-36` rev 2,
build-tools 36.0.0, NDK 28.2.13676358, Gradle wrapper 9.9.4, and JDK
21.0.13.1+2.0.LTS pinned in `.mise.toml` (global Java remains 27).
Application ID `dev.fervflow.brazonative`, minSdk/targetSdk 36, arm64-v8a only.

```bash
mise install          # install the pinned project JDK once
tools/install-sdk.sh  # install pinned SDK packages (owner must accept licences first)
tools/test-host.sh    # verify toolchain pins
tools/build-debug.sh  # build android/app/build/outputs/apk/debug/app-debug.apk
tools/install-debug.sh
tools/launch-debug.sh
tools/capture-logcat.sh
tools/check-arm64-container.sh  # verify Docker linux/arm64 execution
```

`tools/toolchain.env.sh` exports `ANDROID_HOME`, `ANDROID_SDK_ROOT` and
`ANDROID_NDK_HOME` for project scripts only. On HyperOS, enable/confirm
**Install via USB** on the tablet if `adb install` returns
`INSTALL_FAILED_USER_RESTRICTED`. Exact commands, versions and evidence are in
[`research/2026-12-17-wp0-report.md`](research/2026-12-17-wp0-report.md).
`opencode.json` optionally configures the project-local Context7 MCP for
up-to-date library docs.

## Repository layout (WP0)

```
android/        Kotlin Android app (Gradle wrapper, app module)
native/         Placeholder dirs for exec/, hook/, display/ (Gate 1+)
image/          Placeholder for the Ubuntu 26.04 arm64 image build (Gate 1+)
patches/        Placeholder for pinned upstream patches (Gate 2+)
tools/          Toolchain env, SDK install, build/install/launch/logcat, host checks
tests/host/     Host verification tests
third_party/    Third-party notices and source-pin inventory
research/       Dated research notes and WP0 report
```

## Research documents

- [`research/2026-12-15-hyprland-vs-sway.md`](research/2026-12-15-hyprland-vs-sway.md)
  — Hyprland is independent of wlroots (Aquamarine); Sway is the lighter
  compositor, but Hyprland has the existing Android KGSL/SHM patchset. Primary:
  Hyprland, configured lean; fallback: Sway.
- [`research/2026-12-15-wayland-file-managers.md`](research/2026-12-15-wayland-file-managers.md)
  — Luciole, Folio, Flea and Nautilus; source-level touch findings; why Luciole
  is primary and Nautilus the fallback.
- [`research/2026-12-15-neovim-distributions.md`](research/2026-12-15-neovim-distributions.md)
  — LazyVim/AstroNvim comparison. **Deferred:** not part of v1 per the
  2026-12-17 decision; kept for a later addition.

## Ground rules for this workspace

1. Fast-moving facts record their source URL and the version, release or commit
   checked. Research snapshots are dated 2026-12-15; decisions were updated
   2026-12-17.
2. Vendor benchmarks are labelled as vendor results. Nothing here is a Redmi
   measurement unless explicitly stated.
3. GPL-3.0 adoption permits reuse, but copied code still needs copyright
   notices, build scripts and corresponding source. The MIT `brazo/` tree stays
   MIT.
4. No Flatpak, bwrap-dependent preview sandbox, systemd service, proot or apt on
   the v1 path. Where an app wants those (Zed's AI sandbox, optional additions),
   it is recorded as a limitation or risk.
