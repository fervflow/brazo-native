# Gate 2 report — app-hosted Wayland display, nested Hyprland, input and Vulkan

**Date:** 2026-12-17
**Status:** Gate 2 implementation and on-device verification complete on the
Redmi Pad 2 Pro; functional checks pass, 10/10 cold starts and 10/10 warm
restarts succeeded, and the 30-minute active soak and 15-minute idle
measurements are recorded below. **Pending owner review before Gate 3.**
**Scope:** Gate 2 only (app-hosted Wayland server, Hyprland/Aquamarine, input,
clipboard, wvkbd, XWayland, Vulkan 1.3 via Turnip/KGSL, rotation and
background/resume, packaging and measurements). No Gate 3 daily-driver stack
(Zed, Firefox, Luciole, audio, portals) was added.

**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, HyperOS `OS3.0.304.0.WPWMIXM`, build
`BP2A.250605.031.A3`, Adreno 810, wirelessly connected over adb.

**Branch:** `gate/2-wayland-compositor` (squash-merged into `main` at gate
completion).

## 1. What was built

### 1.1 App-hosted Wayland server (`native/display/brazo_display.c`)

- Minimal Wayland server in the app process, built by `tools/build-display.sh`
  with the project-local NDK (r28c / 28.2.13676358, arm64-v8a, 16 KB-aligned)
  against pinned static `libwayland-server` 1.24.0 and `libffi` 3.4.8.
- Globals advertised (verified by `tools/device-gate2-guest.sh` +
  `brazo-wayland-smoke 5`, raw output in
  [`2026-12-17-gate2-evidence/functional/protocol-smoke.txt`](2026-12-17-gate2-evidence/functional/protocol-smoke.txt)):
  - `wl_compositor` v6, `wl_shm` v1, `wl_seat` v9, `xdg_wm_base` v6,
    `wl_output` v4 (mode/scale/geometry, 2560x1408 nested output, 60 Hz
    compositor refresh; host server pacing up to panel refresh).
  - `wl_seat` advertises pointer + keyboard; touch is emulated through a single
    pointer (documented limitation, no raw `wl_touch` advertised).
  - No `linux-dmabuf` global on the host server; Aquamarine presents to the app
    over SHM. Guest clients that require dmabuf (Vulkan WSI) use the patched
    Hyprland inner linux-dmabuf v3 path with KGSL linear buffers
    (`HYPRLAND_ANDROID_DMABUF=1`).
  - No `xdg-decoration`, `wp_viewporter` or host `wl_data_device_manager`
    globals were required for Aquamarine 0.16/Kitty/XWayland in this baseline;
    clipboard is intentionally app-side (files + guest `wl-copy`/`wl-paste`)
    because Android clipboard access must stay in the app process.
- SHM -> `ANativeWindow` CPU copy baseline into the Android `SurfaceView`,
  paced at the output timer, with a last-frame cache that repaints the current
  desktop on SurfaceView reattach / foreground resume.
- Injected input events are stamped with the display server's
  `CLOCK_MONOTONIC` time at dispatch (not Android `KeyEvent`/`MotionEvent`
  `eventTime`) so Wayland keyboard/pointer timestamps are on the compositor
  clock; this fixed a ~500 ms keyboard-to-Kitty redraw delay.
- Keyboard injection (evdev key codes from the Android input path and the
  extra-keys bar), modifier chords, touch gesture translation (tap = left
  click, single-finger drag = scroll, long-press+drag = left-button selection
  drag, long-press release = right click) and a 1 MB text clipboard bridge over
  app-private files (`$XDG_RUNTIME_DIR/clipboard/from-guest.txt`,
  `to-guest.txt`) are implemented in the server/app.
- Destroy-path safety: client disconnect (Aquamarine/Hyprland exit or warm
  session stop) no longer posts keyboard/pointer/buffer events from
  `surface_resource_destroy`; pointer resources now carry their own
  `brazo_pointer` user data (`state` back-pointer). This fixed a reproducible
  `SIGSEGV` in `wl_client_destroy` during warm session stop (see §5).

### 1.2 Android layer (`android/app`, `dev.fervflow.brazonative` 0.3.0-gate2)

- Kotlin app + JNI display bridge, `SessionService` foreground service, image
  manager (Ed25519 manifest verification, loader/libc hash guard, permission
  normalisation after toybox tar extraction), Android `SurfaceView` + extra-keys
  bar (Ctrl/Alt/Shift/Super sticky modifiers, Esc/Tab/arrows/Home/End/PgUp/PgDn/
  Del/Bksp/Enter/OSK/F11), clipboard listener/watcher (1 MB text cap, text MIME
  only, suppress-export echo guard), touch listener, rotation/background
  lifecycle handling, and debug intent harness for automated tests.
- App starts the guest session (`/usr/local/bin/brazo-session`) in the pinned
  image through `libdexec.so` + hook; no Termux:X11, no separate X server app,
  no proot, no apt/dpkg/flatpak on the required path.
- Clean start hides the Gate 1 debug panel so the SurfaceView always gets the
  full 2560x1408 nested output area; session start removes stale readiness
  markers (`session-ready`, `session-launched`).

### 1.3 Guest image `gate2-20261217` and graphics stack

- Ubuntu 26.04 LTS arm64 snapshot `20261217T000000Z` (base
  `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`),
  glibc `2.43-2ubuntu2.8`, Gate 1 hook unchanged (SHA-256
  `e4b9412a1078b024bb7eafb956344ca18b0aed5a40cc546b244206ed03884995`), loader/libc
  fail-closed guard unchanged, 306 runtime packages.
- Archive: `out/gate2/gate2-rootfs.tar.gz`, 238,960,776 bytes, SHA-256
  `564062e36fe8717e98230b4385b5d9e37adb29255d7ee8f3a3958c4cec1b42f6`,
  10,495 rootfs entries; manifest `out/gate2/manifest.json` + Ed25519 dev
  signature; imported and verified on device as `IMPORT_OK image=gate2-20261217`.
- Pinned graphics sources (full pins/hashes in `image/gate2/sources.json`,
  `out/gate2/manifest.json`, `out/gate2/graphics-sha256.json`):
  - Hyprland 0.57.2 upstream `11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947` +
    Omnihome Android patchset (`4371cde0a4f186649c1f20d696ff24eeffcf41ae`,
    MIT) + local libstdc++ 15 compatibility patch
    (`image/gate2/patches/hyprland-ubuntu-compat.patch`); patched tree commit
    `7cbca81a6eb5f81c0867d29ed59886b50e82b584`.
  - Aquamarine 0.16.0 + Omnihome patchset (`image/gate2/patches/aquamarine.patch`).
  - hyprutils 0.14.4, hyprgraphics 0.7.0, hyprcursor 0.1.14,
    hyprwayland-scanner 0.4.6, hyprwire 0.3.1, hyprland-protocols 0.8.0,
    glaze 9.1.0, wayland-protocols 1.50, udis86 `5336633`, tracy `05cceee`.
  - Mesa `lfdevs/mesa-for-android-container@02f1b6a4` (Mesa 27.0.0-devel,
    Turnip/Adreno 810 + kgsl_dri.so) staged under `/opt/brazo/mesa`, with
    `/etc/brazo/vulkan/freedreno_icd.json` and `/etc/brazo/brazo-env.sh`.
- Runtime components: Hyprland 0.57.2 (Lua config, dwindle, animations/blur/
  shadows off, software cursor `no_hardware_cursors=1`), Kitty 0.45.0,
  fuzzel 1.12.0, Xwayland 24.1.10, wvkbd 0.15-1build1, xterm, wl-clipboard,
  xclip, Vulkan tools (`vulkaninfo`, `vkcube`).
- Session scripts: `brazo-session` (clean XWayland/Wayland locks, start
  `dbus-run-session -- start-hyprland --path /usr/bin/Hyprland`, readiness
  marker), `brazo-session-stop` (TERM/KILL all session processes + runtime
  cleanup), `brazo-clipboard-bridge` (`wl-paste --watch`/`wl-copy` file bridge),
  `brazo-osk-toggle` (launch wvkbd through Hyprland, deterministic
  SIGUSR1/SIGUSR2 hide/show with a state marker; matches the real executable
  path token so the transient `sh -c wvkbd-mobintl` wrapper is ignored).
- Image import permission normalisation in `ImageManager` fixes toybox tar
  under the app's umask (dirs/executables 755, files 644), required for
  Hyprland's Xwayland others-exec check and general runtime correctness.

## 2. Functional verification

Driver: `tools/device-gate2-functional.sh`; raw outputs and screenshots under
[`2026-12-17-gate2-evidence/functional/`](2026-12-17-gate2-evidence/functional/).
Final run on the final APK/image (all checks PASS):

| Area | Check | Evidence |
|---|---|---|
| Host protocol smoke | globals `wl_compositor` 6, `wl_shm` 1, `wl_seat` 9, `xdg_wm_base` 6, `wl_output` 4; `FRAMES done=5 released=5`, `SMOKE_OK` | `functional/protocol-smoke.txt`, `functional/screenshots/00-protocol-smoke.png` |
| Session boot | session-ready marker, Hyprland output 2560x1408@60, Kitty mapped | `functional/01-monitors-clients.txt`, `screenshots/01-desktop-boot.png` |
| Kitty keyboard | hardware key commands create `/tmp/g2-kitty-key`; typed command visible | `functional/02-keyboard.txt`, `screenshots/02-kitty-typing.png` |
| Fuzzel / Super+R | sticky Super extra-key + R opens launcher layer; typing `xterm` + Enter launches XTerm | `functional/03-fuzzel-layers.txt`, `functional/03-xterm-client.txt`, `screenshots/03-fuzzel.png`, `screenshots/04-xterm.png` |
| XWayland focus/input | tap focuses XTerm (`class: XTerm`); keyboard command creates `/tmp/g2-x11-key`; `xwayland: 1` | `functional/04-xterm-focus.txt`, `functional/04-x11-input.txt`, `screenshots/04-xterm-typed.png` |
| Extra-key modifier chord | Ctrl+C via Android extra-keys bar interrupts `sleep 30`; next command creates `/tmp/g2-ctrl-c` | `functional/04b-ctrl-c.txt`, `screenshots/04b-ctrl-c.png` |
| wvkbd OSK | Android OSK button shows wvkbd layer (top level, 0 1158 2560 250); tapping `a` reaches focused Kitty; button hides layer; hardware keys still work after hide | `functional/05-wvkbd.txt`, `05-wvkbd-{shown,hidden}.txt`, `screenshots/05-wvkbd-{shown,key,hidden}.png` |
| Touch tap/focus | tap focuses Kitty (`activewindow class: kitty`) | `functional/06-tap-focus.txt` |
| Touch single-finger scroll | swipe changes Kitty scrollback from lines 125–200 to lines 5–81; screenshot diff 6623.94 px | `functional/06-scroll.txt`, `screenshots/06-scroll-{before,after}.png` |
| Touch long-press drag | selection highlight appears in Kitty prompt line; diff 19659 px | `functional/06-scroll.txt`, `screenshots/06-drag-{before,after}.png` |
| Clipboard text | guest→Android, Android set, Android→guest, stable no echo loop, Wayland→X11, X11→Wayland and X11→Android (XTerm focused), >1 MB and binary MIME ignored cleanly | `functional/07-clip-*.txt` |
| Vulkan 1.3 Wayland | `vulkaninfo --summary`: instance 1.4.341, device apiVersion 1.4.368, Adreno 810, `DRIVER_ID_MESA_TURNIP`, Mesa 27.0.0-devel; `vkcube` maps and renders visibly through Hyprland; killed cleanly | `functional/08-vulkan-summary.txt`, `functional/08-vkcube-client.txt`, `screenshots/08-vkcube.png` |
| Rotation / resize | portrait 1600x2368@60 → landscape 2560x1408@60; XTerm/XWayland geometry resizes and restores; survives rotation | `functional/09-*.txt`, `screenshots/09-{portrait,landscape-restored}.png` |
| Background / foreground | Home keeps app pid + foreground service `isForeground=true`; resume repaints identical desktop (diff 0 px) and keyboard input still works | `functional/10-lifecycle.txt`, `functional/10-after-resume-input.txt`, `screenshots/10-{before-home,after-resume}.png` |
| Clean stop | stop script removes guest processes/runtime state; app process stays alive with no native crash | `functional/11-*.txt` |
| No Termux:X11/proot | host/guest process tree contains only Brazo Native host + Ubuntu guest processes; no Termux/X11/proot | `functional/no-termux-x11.txt` |

**wvkbd/input-method note:** Ubuntu 26.04's `wvkbd` 0.15-1build1 is the
wlroots on-screen keyboard (layer-shell top surface + virtual-keyboard
protocol). It types into Kitty (Wayland) and XTerm (XWayland) and hides/shows
deterministically from the Android OSK button. It does **not** use a
`text-input-v3`/IME engine path and no separate native `text-input-v3` client is
in the fixed stack; Hyprland's wlroots input-method path was not required for
the verified typing. No Gboard prediction/CJK parity is claimed.

**Touch model:** touch is a documented host-side single-pointer emulation
(tap=click, drag=scroll, long-press release=right click, long-press+drag=
left-button drag/selection); raw `wl_touch` is not advertised. Scrolling and
selection were verified through the real compositor/Kitty event path.

## 3. Performance and soak measurements

Methodology and scripts: `tools/device-gate2-measure.py` (cold/warm starts,
idle, latency, scroll, soak), device clock from `adb shell date +%s%3N`/logcat
`-v epoch`, visual timing from `screenrecord --bugreport` timestamp overlays
anchored by OCR to video PTS (`residual spread` recorded per run). Raw data in
[`2026-12-17-gate2-evidence/perf/`](2026-12-17-gate2-evidence/perf/).

### 3.1 Cold and warm start (10 runs each)

- Cold = force-stop app, issue `start_session` intent, measure `am_proc_start`
  → first Hyprland frame in host log (`presented frame 1`) → guest
  `session-ready` marker (Kitty mapped and bash prompt title set).
- Warm = app process + host display server alive, start a new guest session
  after a clean stop (image already imported/cached), measure intent →
  `main surface mapped` → guest `session-ready`.

| Metric | Median | Min–max (spread) |
|---|---:|---:|
| **Cold (10/10 ok)** `am_proc_start` -> first Hyprland frame | 1032 ms | 917–1153 ms (22.9%) |
| Cold `am_proc_start` -> shell prompt ready (`session-ready`) | 1509 ms | 1337–1754 ms (27.6%) |
| Cold `cmd` (adb issue) -> process start | 195 ms | 113–208 ms (48.7%) |
| Cold `cmd` -> prompt ready | 1695 ms | 1536–1882 ms (20.4%) |
| Cold first frame -> prompt ready | 471.5 ms | 401–601 ms (42.4%) |
| **Warm (10/10 ok)** intent -> new Aquamarine surface mapped | 475.5 ms | 423–522 ms (20.8%) |
| Warm intent -> prompt ready | 865.5 ms | 819–936 ms (13.5%) |
| Warm guest session started -> prompt ready | 748 ms | 700–795 ms (12.7%) |
| Warm mapped -> prompt ready | 397 ms | 377–414 ms (9.3%) |

Cold starts all reached the shell prompt reliably after app force-stop (no
failed runs); warm restarts all succeeded after a clean session stop while the
app process and host display server stayed alive. Raw per-run TSV and raw
logcat files: [`perf/coldstart-runs.tsv`](2026-12-17-gate2-evidence/perf/coldstart-runs.tsv),
`perf/coldstart-raw/`, [`perf/warmstart-runs.tsv`](2026-12-17-gate2-evidence/perf/warmstart-runs.tsv),
`perf/warmstart-raw/`, summaries `perf/{coldstart,warmstart}-summary.{json,md}`.
The first run after each launch includes image verification (Ed25519 manifest +
loader/libc hashes) inside the app; the image itself is already imported and
extracted (no image download/extract is performed at session start).

### 3.2 Idle CPU and memory (15-minute idle, one Kitty window, no typing)

Measured on a clean fresh session with one Kitty window and no typing
(screen kept awake; 2560x1600, host output 2560x1408, 60 Hz compositor output).
The 60 s CPU window was captured at the start before any other probes; per-class
CPU is % of one core, system busy is averaged over all 8 cores from `/proc/stat`.

- **Idle CPU (60 s window):** system busy **6.52%** of all
  8 cores; host app **0.76%** of one core;
  full guest session total **1.81%** of one
  core (Hyprland 0.97%,
  clipboard bridge 0.81%,
  Kitty 0.03%,
  Xwayland 0.0%).
- **Memory:** total measured PSS at 60 s **252.4 MiB (258499 kB)** (host
  70.9 MiB (72557 kB) + guest session 181.6 MiB (185942 kB)); at
  15 min **250.0 MiB (255969 kB)** (host 69.9 MiB (71574 kB)
  + guest session 180.1 MiB (184395 kB)). Guest session RSS at 15 min
  254.1 MiB (260156 kB).
  Guest apps share the same Android UID, so per-process PSS is additive and
  already accounts for shared library pages.

| Component | procs | CPU (% 1 core) | PSS at 60 s | RSS at 60 s | PSS at 15 min |
|---|---:|---:|---:|---:|---:|
| Host app (display server + Kotlin/UI JNI) | 1 | 0.76% | 70.9 MiB (72557 kB) | 210.9 MiB (216000 kB) | 69.9 MiB (71574 kB) |
| Hyprland 0.57.2 (Aquamarine in-process) | 2 | 0.97% | 94.7 MiB (96927 kB) | 133.0 MiB (136240 kB) | 94.3 MiB (96534 kB) |
| Kitty 0.45.0 (+ kitten helper) | 2 | 0.03% | 68.3 MiB (69937 kB) | 80.1 MiB (81996 kB) | 67.4 MiB (69067 kB) |
| Xwayland 24.1.10 | 1 | 0.0% | 10.3 MiB (10520 kB) | 16.4 MiB (16832 kB) | 10.0 MiB (10283 kB) |
| Clipboard bridge (bash + wl-paste) | 3 | 0.81% | 2.6 MiB (2698 kB) | 8.7 MiB (8876 kB) | 2.6 MiB (2682 kB) |
| Session wrappers / helpers | 2 | 0.0% | 1.8 MiB (1870 kB) | 6.9 MiB (7028 kB) | 1.8 MiB (1855 kB) |
| Session helpers (dbus-daemon, shell launchers) | 3 | 0.0% | 3.9 MiB (3990 kB) | 10.8 MiB (11060 kB) | 3.9 MiB (3974 kB) |

- **15-minute idle battery/thermal:** battery
  70% → 69%; battery temperature
  30.0 °C → 28.0 °C (max
  30.0 °C); skin temperature
  32.401 °C → 30.578 °C (max
  32.401 °C); CPU max 41.6 °C; Android thermal
  status max 0 (0 = none); final charge counter
  8222040 µAh. App process + session-ready marker were
  present at every logged sample and at the final sample.
- **Measurement note:** the first telemetry sampler timed out in its old
  `/proc` scanner after 391 s; the clean 60 s CPU/PSS window had already been
  saved, the session stayed in the exact idle desktop state, and the final
  sample was taken at ~15 min with the fixed collector. Brief read-only adb
  diagnostics ran around minutes 8–11. Raw samples:
  `perf/idle-samples.tsv`, `perf/idle-cpu-window.json`,
  `perf/idle-raw/processes-idle-*.txt`, `perf/idle-raw/idle-end.png`.

### 3.3 Key press → visible character in Kitty

47 detected samples (2 runs × 24 typed keys;
1 key frame missed detection; device key injection over
`adb shell input keyevent` into fullscreen Kitty with cursor blinking disabled
only for the measurement window). Input timestamp T1 is
device `date +%s%3N` immediately after `input keyevent` returns (after Android
input dispatch); T0 is before launching the `input` helper (the ~80–100 ms
difference is mainly adb `input` helper startup, not guest latency). Visible
time is the first recorded 1280x800 `screenrecord --bugreport` frame whose Kitty
prompt band differs from the pre-key frame (overlay timestamp OCR anchored to
video PTS; per-run OCR residual in `latency-raw/latency-*-analysis.json`).

| Metric | Median | Min | Max | p90 | p95 | n |
|---|---:|---:|---:|---:|---:|---:|
| T1 (input dispatched) → visible character | 34.6 ms | 9.6 ms | 83.8 ms | 56.3 ms | 73.1 ms | 47 |
| T0 (input command launch) → visible character | 128.2 ms | 90.2 ms | 179.8 ms | 147.3 ms | 161.8 ms | 47 |

Keys recorded: 48 total, 47 detected,
1 missed. Raw per-key timings: `perf/latency-keys.tsv`;
per-run analysis and before/after prompt crops: `perf/latency-raw/`.

### 3.4 Touch scroll responsiveness / dropped frames

Driver: fresh session, Kitty scrollback filled with `seq 1 800` and allowed
to settle to a static screen, 6 swipes per run (500 ms alternating vertical
swipes at screen x=1280, y=450↔1350), screen recorded with `--bugreport`
1280x800. A frame counts as a content update when the left numbered-text
column of Kitty changes above static-video noise. Response is gesture-start
estimate (input swipe completion time minus 500 ms duration) to first visible
content-change frame; frame pacing is measured from the change-frame timestamps
inside each gesture (the 200 ms rests between alternating swipes are excluded).

- Visible content-update rate during scroll: median **22.32 fps**
  (range 21.94–22.7 fps).
- Swipe response (gesture start → first visible change): median
  **69.15 ms**, min 45.6 ms, max 183.6 ms
  (n=12 swipes).
- Within-gesture update gaps: worst-run p95 **84.9 ms**,
  max **102.8 ms**; total gaps >16.7 ms **124**, >33.3 ms **113**
  across 2 runs (median gap ~41 ms; updates during a swipe are bursty rather
  than a steady 60 fps).

| Run | update fps | gap p95 (ms) | max gap (ms) | gaps >16.7 ms | gaps >33.3 ms |
|---|---:|---:|---:|---:|---:|
| 1 | 21.94 | 84.9 | 101.5 | 61 | 56 |
| 2 | 22.7 | 60.3 | 102.8 | 63 | 57 |

Raw frame-time lists and per-swipe TSVs: `perf/scroll-raw/`.

### 3.5 30-minute active soak

- Duration: **1812.6 s** (31 samples);
  result: **PASS**.
- Activity during soak: 31/31 marker
  commands typed through Android hardware-key path into Kitty and verified as
  files in guest `/tmp`; 15 touch scroll actions;
  6 Ctrl+L modifier chords through the Android
  extra-keys bar. App process + `session-ready` marker present at every sample:
  True.
- Failures: none.
- Battery 67% → 65%
  (charge counter 7983720 → 7745400 µAh);
  battery temp 29.0 °C → 27.0 °C
  (max 29.0 °C); skin 32.94 °C →
  29.837 °C (max 32.94 °C); CPU max
  40.4 °C; GPU max 37.1 °C; thermal status
  max 0.
- Guest session PSS 193344 kB → 190400 kB (max
  194031 kB).
- Native crash / `am_crash` lines in logcat during soak:
  0; app pid after soak 10817, after clean
  stop 10817 (must match for clean-stop lifecycle).

Raw samples and screenshots: `perf/soak-samples.tsv`, `perf/soak-raw/`.

### 3.6 Comparison with the current Brazo/Termux:X11 session

The existing Termux/Brazo/Termux:X11 installation was deliberately **not
started or modified** during Gate 2, per the workspace boundary ("keep hardware
proot/Brazo untouched; do not change, uninstall or reconfigure the existing
Termux/Brazo install or Termux:X11"). Gate 1 measured the same untouched
`brazo-debian-testing` proot container read-only for CPU/path/launch work
(2.3–121× faster native; see [`2026-12-17-gate1-report.md`](2026-12-17-gate1-report.md)).
A fresh GUI-session A/B against Brazo (cold start, key latency, scroll
smoothness, idle PSS/CPU and battery) was **not** run in Gate 2; it needs either
the owner's explicit go-ahead to launch the existing Brazo session read-only
and stop it afterwards, or the owner's acceptance of the native-only numbers
above for this gate. No claim is made here that Gate 2 is faster than Brazo;
the measured native numbers stand on their own and the comparison is left for
owner review before Gate 3.

## 4. Known limitations / notes for owner review

- **wvkbd path** (above): verified OSK input via wlroots virtual keyboard; no
  text-input-v3/IME client test.
- **Touch** is single-pointer emulation; no raw touch protocol multi-touch.
- **Host presentation** is SHM→SurfaceView CPU copy at the SHM presentation
  baseline; no dmabuf/Vulkan host presentation was attempted in Gate 2 (guest
  Vulkan works through Turnip/KGSL and the inner linux-dmabuf patch).
- **Clipboard X11 sync** in Hyprland/Xwayland was observed to follow the
  focused X11 client; X11 clipboard tests focus XTerm first. Text/plain only,
  1 MB cap; large payloads and binary MIME are ignored cleanly.
- **Cursor** is software-rendered in Hyprland (`no_hardware_cursors=1`).
- **Image/build** is still a debug-signed spike APK with the dev Ed25519 image
  key; release signing and Gate 3 stack components remain out of scope.
- **Brazo baseline** untouched by policy (see §3.6).

## 5. Issues found and fixed during Gate 2

1. **`SIGSEGV` on client disconnect / warm stop**: `wl_client_destroy` invoked
   `surface_resource_destroy`, which posted `wl_keyboard.leave`/
   `wl_pointer.leave`/`wl_buffer.release` events to sibling resources being
   destroyed; additionally `wl_pointer` resources stored `brazo_display` as user
   data while `pointer_resource_destroy` treated it as `brazo_pointer`. Warm
   stop crashed the app process intermittently. Fixed in
   `native/display/brazo_display.c` (destroy-path state clearing only, pointer
   user data `brazo_pointer.state` back-pointer); verified with 10/10 warm
   restarts and clean-stop app-alive check in functional tests.
2. **Gate 1 panel shrinking the display**: running a debug command while no
   session was running made the Gate 1 output panel visible; the next session
   kept the panel and shrank the SurfaceView/output from 2560x1408 to
   2560x1128 (monitor 1128 height, wrong layer-shell coordinates). StartSession
   now hides the panel and resets the output size at session start.
3. **`sh -c wvkbd-mobintl` wrapper selected by OSK scan**: the PID scan matched
   the transient shell wrapper before the real wvkbd process when launching
   from `hyprctl dispatch`; signals hit the shell instead of wvkbd. Fixed to
   match the full rootfs executable path token and to use explicit
   SIGUSR1/SIGUSR2 with a hidden-state marker. Verified OSK button show/type/
   hide repeatedly.
4. **Session lifecycle cleanup**: stale Hyprland/Xwayland runtime dirs/locks
   and `session-ready`/`session-launched` markers are removed on start/stop;
   sessions always get `wayland-1`/`:0` and app stops leave no guest processes.
5. **Permissions after image import**: toybox tar under app umask 077 produced
   0700/0600 files, breaking Hyprland's Xwayland others-exec check; import now
   normalises dir/executable/file modes.
6. **SurfaceView black after resume**: cached last frame is repainted into the
   SurfaceView on reattach via `INJ_REPAINT`; resume screenshot diff 0 px.
7. **~500 ms keyboard-to-Kitty latency**: host `wl_keyboard.key` initially
   forwarded Android's `KeyEvent.eventTime` (uptimeMillis, a few ms off the
   guest/monotonic clock) as the Wayland timestamp; Kitty/Hyprland deferred
   redraw until the next cursor-blink cycle (~500 ms). Normalizing all injected
   event timestamps to the display server's `CLOCK_MONOTONIC` at dispatch cut
   key-to-visible latency to median 34.6 ms after input dispatch / 128 ms from
   the `input` helper launch (measured below).

## 6. Reproduction command index

```bash
source tools/toolchain.env.sh
./tools/build-display.sh                 # libbrazo-display.so (16 KB aligned)
./tools/build-debug.sh                   # debug APK
./image/gate2/build-image.sh             # gate2-rootfs.tar.gz + signed manifest
./tools/device-import-gate2-image.sh     # push/import/verify on tablet
./tools/device-gate2-functional.sh       # full functional matrix
python3 tools/device-gate2-measure.py coldstart --runs 10
python3 tools/device-gate2-measure.py warmstart --runs 10
python3 tools/device-gate2-measure.py idle --minutes 15 --cpu-window 60
python3 tools/device-gate2-measure.py latency --runs 2 --keys 24
python3 tools/device-gate2-measure.py scroll --runs 2 --swipes 6
python3 tools/device-gate2-measure.py soak --minutes 30
```
