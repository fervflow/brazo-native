# Hyprland vs Sway for the nested Brazo Native desktop

**Checked:** 2026-12-15T17:11:01Z
**Scope:** choose the nested Wayland compositor/window manager for the
app-hosted display architecture confirmed on 2026-12-15.
**Verdict:** take **Hyprland 0.57.2 / Aquamarine 0.16.0** into Gate 2 as the
primary candidate, configured lean, with **Sway** as the performance-first
fallback. This is a fit-and-effort decision, not a performance claim: the
available measurements favour Sway, and only the Redmi can settle the result.

## 1. Correction: Hyprland is not a wlroots fork any more

Hyprland's README now calls it "100% independent, no wlroots, no libweston, no
kwin, no mutter". It moved off wlroots to its own backend library
[Aquamarine](https://github.com/hyprwm/aquamarine) in
[PR #6608](https://github.com/hyprwm/Hyprland/pull/6608), merged in July 2024.
Aquamarine is a small C++ rendering-backend library with DRM, Wayland (nested),
headless and null backends; Hyprland still has its own renderer, protocols and
window management on top of it. The README lists wlroots only under "special
thanks ... for powering Hyprland in the past".

Versions checked on 2026-12-15:

- Hyprland latest tagged release **v0.57.2**, published 2026-11-09; main branch
  active the same day.
- Aquamarine latest release **v0.16.0**, published 2026-11-01.
- Both are BSD-3-Clause.
- Sway latest release **1.12**, published 2026-05-25, on **wlroots 0.20.0**;
  both are MIT.

## 2. Fit with the app-hosted Wayland display server

The confirmed architecture makes the Android app a small Wayland display server.
A nested compositor inside the guest is a Wayland client of that server; it owns
tiling, workspaces and XWayland. The relevant questions are therefore:

1. What does the nested compositor expect from its parent Wayland server?
2. Can it render with the guest's Turnip/KGSL GPU stack when no `/dev/dri` node
   exists?
3. How stable is nested mode?
4. How much work is it to package the pinned version in Ubuntu 26.04?

### 2.1 Parent-server expectations

Aquamarine's Wayland backend (`src/backend/Wayland.cpp`, main as checked) binds
fixed protocol versions: `wl_seat` 9, `xdg_wm_base` 6, `wl_compositor` 6,
`wl_shm` 1 and `zwp_linux_dmabuf_v1` 4. This is unusually strict. In
[Aquamarine issue #398](https://github.com/hyprwm/aquamarine/issues/398), a
nested Hyprland aborted under a parent advertising only `xdg_wm_base` v5; a
four-line clamp patch was suggested in the thread but a related pull request was
auto-closed rather than merged upstream. A host that advertises lower versions
is not enough.

Our app-hosted server is under our control and can advertise those versions, so
the strictness is manageable. It does mean the host implementation must be
tested against every Hyprland/Aquamarine update; protocol versions are a real
coupling point, not a one-time constant.

Sway/wlroots' Wayland backend is more tolerant about parent versions, but that
is a smaller advantage than the GPU question below.

### 2.2 The Android GPU/allocator problem, for both compositors

Android app processes have no DRM/KMS device and, on this device, no
`/dev/dri/renderD128`; the GPU is exposed through `/dev/kgsl-3d0`. A standard
nested Wayland compositor does not expect that:

- **Stock Aquamarine** takes its output allocator and buffer path from DRM/GBM
  or from the parent's dmabuf feedback, which names a DRM device. In an Android
  guest that node cannot be opened. Attempts to nest stock Hyprland under a
  shared-memory-only parent or inside a proot container fail with
  `no allocator available` / `CBackend::create() failed!` (see the
  [omarchy-real-nested notes](https://github.com/zshadow168-hub/omarchy-real-nested)
  and the local Omnihome `docs/omarchy/ARCHITECTURE.md`).
- **Stock wlroots/Sway** similarly expects a DRM render node when it creates a
  GPU renderer for its nested backend (`backend/wayland/backend.c` in wlroots
  resolves the host's dmabuf device to a DRM node and opens it). Without a DRM
  node it has no Turnip/KGSL path either; the fallback is a software/pixman
  renderer, which is not acceptable for the daily-driver target.

So the question is not "which compositor works unpatched on Android"—neither
does. It is "for which compositor do we already have a credible, pinned Android
KGSL/SHM implementation?"

### 2.3 What exists for Hyprland

The local `omnihome` tree contains a pinned, source-reproducible graphics cohort
for **Hyprland 0.57.2 + Aquamarine 0.16.0** (see
`omnihome/rootfs/graphics-runtime/`). Its README and `sources.json` record:

- Android adaptations for Aquamarine: an SHM allocator for the nested Wayland
  backend, optional DMA-heap/Vulkan allocators, surfaceless EGL for Hyprland,
  Wayland touch events, and KGSL-specific dmabuf handling without a DRM node.
- Hyprland patches for Android KGSL/dmabuf detection, surfaceless EGL and
  SHM presentation/damage handling. The patch set adds roughly 2,172 lines to
  Aquamarine across 27 files and 512 lines to Hyprland across 19 files; those
  totals also include Omarchy packaging changes, so not every line is Android
  work.
- Device validation in the Omdroid/Omnihome chain (Android surface -> X server
  -> cage -> Hyprland). That is a different display chain from our app-hosted
  Wayland server, and it was validated on the Omdroid test tablet, not the
  Redmi.

This is the strongest practical asset either candidate has. It is BSD-3-Clause
and patch-based, so GPL-3.0 Brazo Native can reuse it with notices and a rebuild
pipeline.

### 2.4 What exists for Sway

No equivalent, current Android KGSL nested-backend patchset for Sway 1.12 was
found in this pass. The neighbouring projects are different designs:

- WLDroid (MIT) embeds a wlroots compositor with a custom Android backend and
  AHardwareBuffer allocator inside the Android app, and drives it with proot and
  VirGL. It is a useful reference but is a small, early project (last pushed
  2026-05-26) and does not give us a nested Sway inside the native guest.
- Patched wlroots projects (for example phosh/Phoc over Termux:X11, and
  cage/Hyprland setups) solve X11/SHM presentation or a pixman nested parent,
  not a GPU-rendered, app-hosted Wayland-parent Sway.

Sway could be made to work, but on current evidence it is a new backend/allocator
project, not an integration of existing work.

### 2.5 Stability of nested mode

Hyprland's nested backend is primarily a development and debugging path. Several
issues in the checked period show what can go wrong:

- Aquamarine [#348](https://github.com/hyprwm/aquamarine/issues/348): a nested
  output could present one frame and then stop repainting, with frame callbacks
  stalling.
- Hyprland [#7057](https://github.com/hyprwm/Hyprland/issues/7057): a nested
  Wayland window disappearing while the compositor remained unaware.
- Hyprland [discussion #12498](https://github.com/hyprwm/Hyprland/discussions/12498):
  nested sessions unresponsive, no repainting or doubled input for months; the
  re-painting part was resolved with an Aquamarine update.
- `omarchy-real-nested` and `hypr-realm` both record nested-specific patches or
  workarounds (shared-memory presentation, XWayland teardown corruption in one
  fork combination, systemd environment clobbering, hidden synthetic outputs).

These are reason to pin an exact Hyprland/Aquamarine pair and run a smoke test
before any image release, not reason to reject it outright: the patched
Omnihome cohort already demonstrates a working nested session on Android.

### 2.6 Packaging and configuration cost

**Ubuntu 26.04 archive versions** (checked via Launchpad on 2026-12-15):

| Component | Ubuntu 26.04 archive | Upstream checked | Note |
|---|---:|---:|---|
| Sway | 1.11-3 | 1.12 | Archive wlroots is 0.19.2; 1.12 uses wlroots 0.20 |
| wlroots | 0.19.2-1 | 0.20.0 | Older but a coherent package set |
| Hyprland | 0.53.3+ds-4 | 0.57.2 | Hyprland's own install wiki calls the 26.04 package extremely outdated and recommends not using it or building the stack manually |

Hyprland 0.53.3 predates two important changes: Lua configuration became
available in 0.55 ([announcement](https://hypr.land/news/26_lua)) and became the
only supported format in 0.57 (the `.conf` format was removed;
[0.57 release post](https://hypr.land/news/update57)). A fixed image built on
0.53.3 would therefore start on an old configuration model and split from
current documentation. If we choose Hyprland, we build 0.57.2 and its matched
`hypr*` libraries ourselves or use a pinned third-party package source; the
Omnihome `graphics-runtime/build.py` is a reference for the build, though it
targets an Arch sysroot, not Ubuntu 26.04.

Hyprland also requires a matched set of Hypr libraries and plugins. Its wiki
warns that distro packages must match exactly and that manually mixing `.so`
versions causes memory bugs. Plugins (including the titlebar plugin in Omnihome's
cohort) have an ABI tied to the Hyprland version. This raises update and rebuild
cost compared with Sway, whose config and IPC have been stable for much longer.

## 3. Comparison in this setup

| Dimension | Hyprland 0.57.2 + Aquamarine 0.16 | Sway 1.12 + wlroots 0.20 |
|---|---|---|
| Licence | BSD-3-Clause | MIT |
| Backend | Own renderer + Aquamarine | wlroots |
| App-hosted parent requirements | Strict: `wl_compositor` 6, `xdg_wm_base` 6, `wl_seat` 9, linux-dmabuf 4 where advertised | Lower/flexible versions in wlroots wayland backend |
| No-DRM Android GPU path | Existing pinned Android KGSL/SHM/touch patch cohort in `omnihome`, device-validated in a different chain | Must be built: stock wlroots expects a DRM render node; no equivalent current patchset found here |
| Nested stability | Debug-oriented; history of repaint/resize/input regressions; pin and smoke-test | Nested mode also secondary; wlroots path older and simpler, fewer features to go wrong |
| Config | Lua-only since 0.57; breaking migration from `.conf`; very expressive | Plain config with `swaymsg`/IPC; stable, familiar to i3 users |
| Keyboard-first workflow | Dynamic layouts, special workspaces, groups, binds with submap support; Lua can script behavior | Excellent i3-style tiling and workspaces; simple deterministic binds |
| IME / on-screen keyboard | README advertises native IME and input-panel support; text-input/input-method ecosystem | `text-input-v3`/`input-method-v2` supported since Sway 1.10; wvkbd auto-show path |
| Touch | `wl_touch` in Android-patched Aquamarine; strong touchpad/gesture ecosystem | `wl_touch` supported upstream in wlroots' Wayland backend |
| XWayland | Integrated | Integrated |
| Ubuntu 26.04 archive | 0.53.3, explicitly discouraged by upstream | 1.11-3 with wlroots 0.19.2, coherent older set |
| Build cost | Hyprland + matched hypr libraries + Aquamarine + patches (C++26 toolchain requirement for current source) | Sway/wlroots build simpler; Android KGSL backend work is the missing piece |
| Config churn / update risk | Higher; recent config-language change and plugin ABI coupling | Lower |
| Ecosystem fit here | Matches Omarchy/Quickshell work in local projects; titlebars, hyprlock, etc. | Independent of Omarchy; less shell integration out of the box |

## 4. Performance evidence

No public benchmark measures these two compositors nested under our app-hosted
Wayland server on an Adreno 810 with Turnip/KGSL. Everything below is context or
a hypothesis for Gate 2.

### 4.1 Measurements that favour Sway

- **Lamco RDP benchmark, 2026-12-10**
  ([benchmark page](https://lamco.ai/blog/linux-rdp-server-benchmark-lamco-rdp-server-1-4-6/)):
  in its second test host, Sway 1.12's compositor used **0.075 cores** versus
  **1.28 cores** for Hyprland 0.56.2, with input-to-pixel **27.0 ms vs 41.1 ms**
  (server total 0.511 vs 0.568 cores). The table explicitly notes that Hyprland
  rendered in software on that host, so the compositor-core comparison is not a
  fair GPU-to-GPU benchmark. It does show Sway's lower baseline cost.
- General architecture: Sway/wlroots has no animation/blur/shadow pipeline by
  default, while Hyprland ships a heavy effects renderer. With animations,
  blur, shadows, rounded corners and gradients disabled, Hyprland's gap should
  shrink, but the scene/render path is still heavier.
- **Local Omnihome audit** (repo at commit 4371cde, checked 2026-12-15;
  `omnihome/docs/omarchy/r18-performance-audit.md`): in their nested
  Hyprland 0.57.2 session, Hyprland consumed **3.98% of one core at idle** at
  3200x2136@120Hz with `vfr=false`. The audit attributes the fixed-rate wakeups
  to the nested backend having lost idle-frame wakeups; the workaround is
  pacing frames continuously. Their chain also includes cage and Xlorie, so this
  is the cost of a patched nested Hyprland on Android, not proof about our
  host. It is exactly the kind of number Gate 2 must measure again.

### 4.2 Measurements that look better for Hyprland

- Lamco's March 2026 capture-timing report
  ([PDF](https://lamco.ai/static/pdfs/capture-timing-report.pdf)) found
  Hyprland 0.54.2 delivered 6.2x more frames and 3.7x lower median
  request-to-ready time than Sway 1.11 on its `ext-image-copy-capture` probe.
  That is a capture-scheduling and damage-tracking observation, not proof of
  lower display input latency or higher local frame rate.
- Hyprland's dynamic scheduler and damage handling are actively developed and
  may help on high-refresh tablets; this needs measurement, not assumption.

### 4.3 Working expectation for Gate 2

1. **Before tuning:** Sway should be lighter on CPU/GPU and likely lower latency
   at idle; Hyprland's effects and renderer cost are a liability on a fanless
   tablet.
2. **After disabling effects and fixing the nested idle wakeup:** the difference
   may be small compared with the tablet's browser and Electron workloads. The
   key thresholds are idle CPU/battery and key-to-visible-echo, not synthetic
   frame rate.
3. **Regardless of compositor:** a fixed software copy path (`wl_shm` between
   nested compositor and app host) adds a full-frame copy per frame; GPU/dmabuf
   presentation is the real display-performance lever and must be tested in Gate
   2.

## 5. Recommendation

**Take Hyprland into Gate 2 as the primary nested compositor**, pinned to
0.57.2 with Aquamarine 0.16.0 and the Omnihome Android patch set as the starting
point, configured with effects/animations disabled for the baseline.

Why not Sway first despite its performance advantage: on this architecture the
hard problem is making a nested compositor render through KGSL with no DRM node
and present into our host. Hyprland already has that work; Sway does not. A
faster compositor that cannot display applications is not an option.

The recommendation is conditional:

- If Hyprland fails the Gate 2 stability soak, idle-CPU/battery budget or
  key-to-echo latency after lean configuration, stop and evaluate Sway with a
  dedicated wlroots Android nested-backend spike.
- Do not ship both. Run the comparison as a spike, pick one source-pinned
  compositor, and then configure/package only that one.
- Keep the app host's protocol surface minimal but version-aware: it must
  advertise `wl_compositor` 6, `xdg_wm_base` 6, `wl_seat` 9 and the dmabuf
  version Hyprland binds, and a host-side protocol smoke test must run on every
  Hyprland update.
- Budget for rebuilding Hyprland, Aquamarine and matched Hypr libraries from
  pinned source inside the image pipeline. The Ubuntu 26.04 archive package is
  not a shortcut.

If the owner's priority shifts to minimum idle overhead and the team is willing
to fund a wlroots/KGSL backend effort, Sway is the better long-term performance
choice. On today's evidence and schedule, Hyprland is the better first bet.

## Sources checked (2026-12-15)

- Hyprland repository, README, VERSION and release v0.57.2:
  <https://github.com/hyprwm/Hyprland> ,
  <https://github.com/hyprwm/Hyprland/releases/tag/v0.57.2>
- Aquamarine repository, README, release v0.16.0 and `src/backend/Wayland.cpp`:
  <https://github.com/hyprwm/aquamarine> ,
  <https://github.com/hyprwm/aquamarine/releases/tag/v0.16.0>
- Hyprland move off wlroots, PR #6608 (merged 2024-07-24):
  <https://github.com/hyprwm/Hyprland/pull/6608>
- Hyprland Lua configuration change:
  <https://hypr.land/news/26_lua> and <https://hypr.land/news/update57>
- Hyprland installation wiki (Ubuntu package warning, dependency matching):
  <https://wiki.hypr.land/getting-started/installation/>
- Aquamarine nested issues #398 and #348:
  <https://github.com/hyprwm/aquamarine/issues/398> ,
  <https://github.com/hyprwm/aquamarine/issues/348>
- Hyprland nested history: issues #7057 and #12498:
  <https://github.com/hyprwm/Hyprland/issues/7057> ,
  <https://github.com/hyprwm/Hyprland/discussions/12498>
- Sway v1.12 and wlroots 0.20.0:
  <https://github.com/swaywm/sway/releases/tag/1.12> ,
  <https://gitlab.freedesktop.org/wlroots/wlroots/-/releases/0.20.0>
- Ubuntu package versions (Launchpad, checked 2026-12-15):
  <https://launchpad.net/ubuntu/+source/sway> ,
  <https://launchpad.net/ubuntu/+source/wlroots> ,
  <https://launchpad.net/ubuntu/+source/hyprland>
- Local Omnihome evidence (workspace, commit 4371cde, 2026-12-12):
  `omnihome/rootfs/graphics-runtime/README.md`, `sources.json`,
  `patches/aquamarine.patch`, `patches/hyprland.patch`;
  `omnihome/docs/omarchy/ARCHITECTURE.md`,
  `omnihome/docs/omarchy/r18-performance-audit.md`
- Lamco RDP benchmark (published 2026-12-10):
  <https://lamco.ai/blog/linux-rdp-server-benchmark-lamco-rdp-server-1-4-6/>
- Lamco capture-timing report (2026-03-29):
  <https://lamco.ai/static/pdfs/capture-timing-report.pdf>
- WLDroid (reference only): <https://github.com/Shelnutt2/wldroid>
