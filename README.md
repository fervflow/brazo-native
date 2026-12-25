# Brazo Native

**Status:** WP0, **Gate 1 (native userland)**, **Gate 2 (app-hosted Wayland
display + nested Hyprland)**, **Gate 3 (daily-driver MVP)**, **Gate 4
(floating shell UX + keyboard controls)**, **Gate 4.1 (live display
resolution & scale)**, **Gate 4.2 (nested Wayland/SHM presentation sync
fix)** and **Gate 4.3 (physical keyboard capture + shortcuts sheet)** are
implemented and verified on the Redmi. Gate 3
completes the fixed stack:
Zed 1.33.0 (Vulkan/Turnip Wayland + portals/Secret Service), Firefox 162.0.1,
Luciole 1.2.0, Kitty, fuzzel, wvkbd tablet layouts, zsh + external
`fervflow/dotfiles` (pinned), git/mise/Node 26/Python/pnpm/Playwright Chromium/
opencode/compilers, PulseAudio→host AAudio, D-Bus session/portals/keyring,
persistent home, and signed image import/update/rollback. Functional checks
pass 28/28 and update/rollback/error-path checks pass 10/10.

Gate 4 (APK `0.5.1-gate4`, image `gate4-20261223c`) moves the launcher
controls into an edge-docked translucent button with a floating menu (status,
Start/Stop, Keyboard, Keys, icon-labelled keyboard layout/size/Docked/Floating
controls, split-gap slider, image actions), replaces the top/bottom bars with
a full-screen Wayland surface, adds a draggable translucent extra-keys grid
panel with close/move buttons, a dismissible output card, and floating/docked
translucent `wvkbd` with narrower one-hand keys, a 32% default split gap,
move+close handle above the keyboard, live position/gap control and live
geometry. Sticky modifiers such as Super now combine correctly with on-screen
keyboard keys. Optional apps remain deferred.

Gate 4.1 (APK `0.6.0-gate4.1`, image `gate4.1-20261224b`) adds a **DISPLAY**
section to the floating menu with six 16:10 resolution presets (`2560×1600`,
`2240×1400`, `1920×1200`, `1600×1000`, `1280×800`, `960×600`) and five scale
presets (`100%`, `125%`, `133%`, `160%`, `200%`). Changes apply live to the
host Wayland output and Hyprland monitor (via `brazo-display-apply` and
`display.conf`), resize/reflow wvkbd in logical coordinates, scale touch input
and keyboard-handle mapping, and persist across session restarts. Functional
checks: **22/22 PASS** (Gate 4.1), **31/31 PASS** (Gate 4 regression) and
**30/30 PASS** (Gate 3 regression); see the
[`Gate 4.1 report`](research/2026-12-24T020642Z-gate41-display-mode.md).

Gate 4.2 (image `gate4.2-20261225a`, APK unchanged `0.6.0-gate4.1`) fixes the
nested Wayland/SHM presentation path with a local Hyprland patch layer
(`image/gate2/patches/hyprland-shm-buffer-fix.patch`) applied after the
verbatim Omnihome patch. It keeps rendered non-DMABUF buffers in
`CMonitorState::ensureBufferPresent()` instead of presenting the other swapchain
buffer, so fuzzel input/display, Kitty typing echo and the first floating wvkbd
frame stay in sync. Presentation-sync checks: **4/4 PASS** on the fixed image
(and **3/4 FAIL** as expected before the fix); Gate 4 regression **31/31**,
Gate 4.1 display **22/22**, Gate 3 regression **30/30**, ScreenCast **1/1**;
see the
[`Gate 4.2 report`](research/2026-12-25T055553Z-gate4-presentation-sync.md).

Gate 4.3 (APK `0.7.0-gate4.3`, image unchanged `gate4.2-20261225a`) fixes
physical-keyboard shortcuts: while **Lock keys** is on (the default), all
physical keyboard keys are captured for the Linux session before Android/HyperOS
system shortcuts (Meta/Super, Alt+Tab, Meta+R and the rest), using native
window keyboard capture on Android 16 QPR2+ (API 36.1) and an
AccessibilityService key filter on this tablet's Android 16.0 build. Physical
**left Alt** is translated to Super/Meta (right Alt remains AltGr); power,
volume, brightness, Home and Overview stay with Android. The floating menu now
has a **Lock keys** toggle with live capture status and a **Shortcuts** button
that opens a centered translucent sheet listing all 15 Brazo key bindings
(background alpha 35 %, versus 60 % for the keys panel and 71 % for wvkbd).
Checks: Gate 4.3 **21/21**, Gate 4 regression **31/31**, Gate 4.1 display
**22/22**, Gate 4.2 presentation **4/4**, Gate 3 regression **30/30**; see the
[`Gate 4.3 report`](research/2026-12-25T173742Z-gate43-keyboard-capture.md).

A follow-up on the same day switched the prompt from Oh My Posh to Starship
1.28.1, runs the cloned `~/dotfiles` directly from the guest (the hook, not
the Android kernel, starts scripts and binaries in `$HOME`), returns `ENOEXEC`
for shebang-less guest scripts so shells fall back to `/bin/sh`, and pins
`fervflow/dotfiles` `aae7af2…` with Brazo Native defaults. Image
`gate3-20261220b`: functional checks **29/29 PASS**, update/rollback checks
**10/10 PASS**; evidence and corrections are in the
[`Gate 3 follow-up note`](research/2026-12-20T211353Z-gate3-followup-starship-direct-exec.md).

A second fix, image `gate3-20261220c`, installs **eza** and **zoxide** so the
personal zsh aliases (including `ll`) and zoxide integration work, and ships
the keyboard/touch shortcut sheet plus `brazo-help`: functional checks
**30/30 PASS**, update/rollback checks **10/10 PASS**; see the
[`eza/shortcuts follow-up note`](research/2026-12-20T214850Z-gate3-followup-eza-shortcuts.md).

An intermediate post-Gate-3 update, image `gate3-20261222a`, adds PipeWire +
WirePlumber and **xdg-desktop-portal-hyprland 1.5.0** (+ hyprtoolkit 0.7.0)
with `ScreenCast`/`Screenshot` portal backends and the dotfiles `eza`/`zoxide`
requirement fix: functional checks **31/31 PASS**, update/rollback **10/10
PASS**; see the
[`PipeWire/portal follow-up note`](research/2026-12-22T144413Z-gate3-portals-pipewire.md).
See the dated
[`Gate 1 report`](research/2026-12-17T172936Z-gate1-report.md),
[`Gate 2 report`](research/2026-12-17T222734Z-gate2-report.md) and
[`Gate 3 report`](research/2026-12-20T174500Z-gate3-report.md).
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
| [`CONTRIBUTING.md`](CONTRIBUTING.md) | Conventional Commits (mandatory), gate/feature branches and squash-merge workflow |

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
| On-screen keyboard | wvkbd (guest layer-shell virtual-keyboard OSK; not an Android IME bridge) |
| Shell / dotfiles | zsh + bash bridge + `fervflow/dotfiles` |
| Dev tools | git, mise, Node LTS, Python, pnpm, Playwright Chromium, opencode, compilers, eza, zoxide |
| Packaging | Small APK + first-run signed Ubuntu image; atomic switch, rollback, separate home |

## Guest keyboard shortcuts

Inside the nested Hyprland session, **Super** is the Windows/Meta key:
`Super+R` opens the **fuzzel** app launcher, `Super+Return` Kitty,
`Super+B` Firefox, `Super+E` Luciole, `Super+Z` Zed; `Super+Q` closes a
window, `Super+V` toggles floating, `Super+1…0` switches workspaces,
`Super+Shift+1…0` moves a window, arrow keys with Super focus a direction,
and `Super+Shift+M` exits the guest session.

With a hardware keyboard, **left Alt** also acts as Super/Meta in the guest
(right Alt stays AltGr). The app grabs physical keys before Android/HyperOS
shortcuts while **Lock keys** is on (default): `Super+R` / `Left Alt+R`,
`Super+2`, `Meta+Tab` and other combinations reach Hyprland instead of
opening Android apps or system panels. Tap **Lock keys** in the floating menu
to turn capture off and return Android's system shortcuts; tap **Shortcuts**
to open the centered translucent sheet with all Brazo bindings. On Android
16 QPR2+ the app uses native window keyboard capture; on this Android 16.0
build it uses the **Brazo key capture** accessibility service, which is
auto-added when `WRITE_SECURE_SETTINGS` is available (development
`tools/install-debug.sh` grants it) and otherwise can be enabled from the
warning row in the menu or Android Accessibility settings.

On the tablet without a hardware keyboard: tap the small translucent **edge
dock button** on the right or left screen edge to open the floating menu, then
tap **Keys** to show the draggable extra-keys panel and tap sticky **Super**,
then **R** to open fuzzel. Tap **Keyboard** in the same menu to show or hide
the guest wvkbd keyboard; choose **Full / Left / Right / Split**,
**Compact / Normal / Large** and **Docked / Floating** directly in the menu.
The **DISPLAY** section changes the guest resolution (six 16:10 presets from
`2560×1600` down to `960×600`) and scale (`100%`, `125%`, `133%`, `160%`,
`200%`) live; touch input and wvkbd follow the logical output size, and the
choice persists across sessions.
A floating keyboard overlays the desktop and is moved by dragging its top
cross handle; the X beside it closes the keyboard, as does the X on the
extra-keys panel. Drag the extra-keys panel by its own handle. The dock button
and both panels can be dragged anywhere and remember their positions. When
Split is selected, the Split gap slider adjusts the centre gap live; keyboard
configuration controls are dimmed and explain that the keyboard must be
enabled while the keyboard is hidden. Window drag/resize use Super+Shift with
left/right drag. Inside a guest terminal, `brazo-help` prints the full
list and `hyprctl binds` shows the active Hyprland bindings; the configuration
is `/etc/brazo/hypr/hyprland.lua` and the source copy of the shortcut sheet is
[`image/gate4/overlay/usr/share/doc/brazo-native/keyboard-shortcuts.md`](image/gate4/overlay/usr/share/doc/brazo-native/keyboard-shortcuts.md).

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

# Gate 1 native userland
image/build-image.sh            # build pinned Ubuntu image + signed manifest
tools/build-native.sh           # build hook/libdexec in the pinned container
tools/build-debug.sh            # build APK
tools/device-import-gate1-image.sh
tools/device-gate1-matrix.sh    # run 57-check matrix on the tablet
tests/bench/run-gate1-ab.sh     # interleaved A/B benchmark vs Brazo proot
tests/host/test_loader_guard.sh # build-time guard refusal/reproducibility test

# Gate 2 app-hosted Wayland + Hyprland/Aquamarine/Mesa
tools/build-display.sh          # libbrazo-display.so (16 KB-aligned, NDK)
image/gate2/build-image.sh      # gate2-rootfs.tar.gz + signed manifest
tools/device-import-gate2-image.sh
tools/device-gate2-functional.sh
python3 tools/device-gate2-measure.py coldstart --runs 10
python3 tools/device-gate2-measure.py warmstart --runs 10
python3 tools/device-gate2-measure.py idle --minutes 15 --cpu-window 60
python3 tools/device-gate2-measure.py latency --runs 2 --keys 24
python3 tools/device-gate2-measure.py scroll --runs 2 --swipes 6
python3 tools/device-gate2-measure.py soak --minutes 30

# Gate 3 daily-driver MVP
tools/build-audio.sh                 # libbrazo-audio.so (host AAudio sink)
image/gate3/build-image.sh           # gate3-rootfs.tar.gz + signed manifest
tools/device-import-gate3-image.sh   # push + in-app verify/import/self-test
tools/device-gate3-functional.sh     # 28-check functional suite + screenshots
tools/device-gate3-update.sh         # rollback/download/error-path suite (10 checks)

# Gate 4 floating shell UX + keyboard controls
image/gate4/build-image.sh           # gate4-rootfs.tar.gz + signed manifest
tools/device-import-gate4-image.sh   # push + in-app verify/import/self-test
tools/device-gate4-functional.sh     # floating UI/keyboard functional suite + screenshots
tools/device-gate4-screencast.sh     # full ScreenCast portal handshake probe

# Gate 4.1 live display resolution & scale
tools/device-gate41-display.sh       # resolution/scale presets, touch/wvkbd mapping, persistence

# Gate 4.2 nested Wayland/SHM presentation sync fix
tools/device-gate4-presentation-sync.sh  # fuzzel sync, Kitty immediate echo, floating OSK first frame

# Gate 4.3 physical keyboard capture + shortcuts sheet
tools/device-gate43-keyboard.sh          # input-filter Super/Alt/workspace capture, lock toggle, shortcuts sheet
tools/device-key-inject-filter.sh "META_LEFT:125:DOWN,R:19:DOWN,R:19:UP,META_LEFT:125:UP"  # dev injection helper
```

`tools/toolchain.env.sh` exports `ANDROID_HOME`, `ANDROID_SDK_ROOT` and
`ANDROID_NDK_HOME` for project scripts only. On HyperOS, enable/confirm
**Install via USB** on the tablet if `adb install` returns
`INSTALL_FAILED_USER_RESTRICTED`. Exact commands, versions and evidence are in
[`research/2026-12-17T162847Z-wp0-report.md`](research/2026-12-17T162847Z-wp0-report.md).
`opencode.json` optionally configures the project-local Context7 MCP for
up-to-date library docs.

## Repository layout (WP0–WP5)

```
android/        Kotlin Android app (image manager/update/rollback, display and
                audio JNI bridges, session service, UI, clipboard/OSK/touch)
native/hook/    Cortex-derived hook (libbrazo-hook.so), gosys blob builder
native/exec/    libdexec.so freestanding launcher (feeds nativeLibraryDir)
native/display/ App-hosted Wayland server (brazo_display.c) + smoke client
native/audio/   App-hosted AAudio sink for guest PulseAudio (libbrazo-audio.so)
image/          Gate 1 rootfs build/loader guard; image/gate2/ graphics pins and
                patches; image/gate3/ daily-driver Dockerfile, overlay, sources;
                image/gate4/ floating wvkbd controls, display mode, overlay scripts and pins
tools/          Toolchain env, build/install/device helpers, Gate 1/2/3/4/4.3 harnesses
tests/guest/    Matrix script, static C/Go/Rust + helper programs
tests/bench/    Interleaved A/B benchmark harness + analysis
tests/host/     Host tests (toolchain, loader guard, no-filter container)
third_party/    Cortex Apache-2.0 and Omnihome-graphics notices/pins
research/       Dated reports and Gate 1–4.3 evidence
```

## Research documents

- [`research/2026-12-15T171101Z-hyprland-vs-sway.md`](research/2026-12-15T171101Z-hyprland-vs-sway.md)
  — Hyprland is independent of wlroots (Aquamarine); Sway is the lighter
  compositor, but Hyprland has the existing Android KGSL/SHM patchset. Primary:
  Hyprland, configured lean; fallback: Sway.
- [`research/2026-12-15T171157Z-wayland-file-managers.md`](research/2026-12-15T171157Z-wayland-file-managers.md)
  — Luciole, Folio, Flea and Nautilus; source-level touch findings; why Luciole
  is primary and Nautilus the fallback.
- [`research/2026-12-15T171246Z-neovim-distributions.md`](research/2026-12-15T171246Z-neovim-distributions.md)
  — LazyVim/AstroNvim comparison. **Deferred:** not part of v1 per the
  2026-12-17 decision; kept for a later addition.
- [`research/2026-12-17T172936Z-gate1-report.md`](research/2026-12-17T172936Z-gate1-report.md)
  — Gate 1 report: native runtime, image/manifest, 57/57 correctness matrix,
  loader guard fail-closed, A/B benchmark results and evidence.
- [`research/2026-12-17T222734Z-gate2-report.md`](research/2026-12-17T222734Z-gate2-report.md)
  — Gate 2 report: app-hosted Wayland server, Hyprland 0.57.2 + Aquamarine
  0.16.0, XWayland/Kitty/fuzzel/wvkbd/Vulkan, functional evidence, startup,
  idle, key-latency, scroll and 30-minute soak measurements.
- [`research/2026-12-20T174500Z-gate3-report.md`](research/2026-12-20T174500Z-gate3-report.md)
  — Gate 3 report: daily-driver image, Zed/Firefox/Luciole/toolchain/dotfiles,
  audio, portals/Secret Service, persistent home, update/rollback and known
  limitations, with 28/28 functional and 10/10 update checks.
- [`research/2026-12-22T144413Z-gate3-portals-pipewire.md`](research/2026-12-22T144413Z-gate3-portals-pipewire.md)
  — intermediate Gate 3/Gate 4 follow-up: image `gate3-20261222a` adds
  PipeWire/WirePlumber and xdg-desktop-portal-hyprland 1.5.0 for
  Screenshot/ScreenCast, and pins the dotfiles eza/zoxide requirement fix.
- [`research/2026-12-22T133409Z-sandbox-options-shizuku-avf.md`](research/2026-12-22T133409Z-sandbox-options-shizuku-avf.md)
  — why Shizuku, Brazo fake root and similar helpers cannot enable Zed bwrap
  or Firefox's namespace sandbox on the reference device (kernel has
  `CONFIG_USER_NS`/`CONFIG_PID_NS` off), and what AVF/root/custom-kernel
  options would require.
- [`research/2026-12-24T010737Z-gate4-shell-fixes.md`](research/2026-12-24T010737Z-gate4-shell-fixes.md)
  — Gate 4 shell fixes: sticky modifier + wvkbd key bridge, keyboard/keys
  close buttons, handle placement, 32 % split gap with live slider, grid
  extra-keys layout, menu icons and disabled-keyboard hint toast; 31/31 Gate 4
  and 30/30 Gate 3 checks on image `gate4-20261223c`.
- [`research/2026-12-23T233946Z-gate4-report.md`](research/2026-12-23T233946Z-gate4-report.md)
  — Gate 4 report: floating shell UX (edge dock, floating menu, extra-keys
  panel, output card), floating/docked translucent wvkbd with narrow one-hand
  keys and 16 % split gap, live move handle, ScreenCast portal handshake
  probe, 28/28 Gate 4 and 30/30 Gate 3 regression checks.
- [`research/2026-12-23T233946Z-firefox-seccomp-experiment.md`](research/2026-12-23T233946Z-firefox-seccomp-experiment.md)
  — negative result: unsetting `MOZ_DISABLE_CONTENT_SANDBOX` loads pages but
  installs no seccomp filter because the hook returns `ENOSYS` for `seccomp()`.
- [`research/2026-12-25T055553Z-gate4-presentation-sync.md`](research/2026-12-25T055553Z-gate4-presentation-sync.md)
  — Gate 4.2: root cause and fix for the nested Wayland/SHM one-frame-late
  presentation (fuzzel sync, Kitty typing echo, floating wvkbd first frame),
  local Hyprland patch-layer provenance, upstream/version research and
  unsubmitted upstream PR candidate; evidence for `gate4.2-20261225a`.
- [`research/2026-12-25T173742Z-gate43-keyboard-capture.md`](research/2026-12-25T173742Z-gate43-keyboard-capture.md)
  — Gate 4.3: physical keyboard capture via native window API (API 36.1+) or
  AccessibilityService filter (Android 16.0/HyperOS), left Alt as Super/Meta,
  Lock keys toggle, centered translucent Shortcuts sheet; 21/21 new checks and
  all Gate 3/4 regressions green with APK `0.7.0-gate4.3`.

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
