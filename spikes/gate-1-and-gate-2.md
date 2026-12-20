# Proposed Gate 1 and Gate 2 spike specifications

**Written:** 2026-12-15T17:13:30Z
**Status:** proposal for owner review; no spike has been built yet.
**Related:** [`../decisions/gate-0.md`](../decisions/gate-0.md) and the tests
required by [`../../brazo-native-plan.md`](../../brazo-native-plan.md).

These spikes deliberately keep the UI and stack small. Gate 1 proves that
ordinary Linux programs run natively without proot or apt. Gate 2 proves that
the app-hosted Wayland server can present a nested tiling compositor with usable
input, touch and GPU or software output. A daily-driver image is out of scope
until both pass.

## Gate 1 — "Hello, native userland"

### Deliverables

1. A minimal arm64 Android APK, `targetSdk 36`, separate application ID, with:
   - an exec launcher (`libdexec.so`) in `nativeLibraryDir`, mapped from the APK;
   - the Apache-2.0 Cortex-derived hook built for a pinned glibc, loaded with the
     guest loader;
   - a minimal foreground activity that can run a test command and show
     stdout/stderr/exit status.
2. A small test Ubuntu 26.04 arm64 image (not the final desktop image) containing
   bash, coreutils, git, Python, Node, a C compiler, a small static C program, a
   static Go program and a small static Rust program.
3. A harness that runs the correctness matrix below both in the new native
   launcher and in the current Brazo/proot baseline, records exact image and
   program versions, and stores raw results in the workspace.

### Correctness matrix

| Case | Checks |
|---|---|
| Path mapping | absolute and relative paths; `..`; symlinks pointing inside and outside the guest root; `openat2` fallback; `O_PATH`; `/proc/self/exe`; shebang scripts |
| Process model | fork/exec, `posix_spawn`, pipelines, shell scripts, `execveat`/`fexecve` where used, child exit status and signals |
| IPC and runtime | Unix sockets in the guest runtime dir, pipes, POSIX shm, SysV shm where a test program uses it, `/tmp`, `/dev/shm` |
| Environment and identity | clean env, `env -i`, PATH, HOME, locale, timezone, fake-root behaviour, no real Android root |
| Static/raw-syscall programs | small static C and Go binaries start and see guest paths; record which binary gets patched on disk and when |
| Blocked syscalls | loader/libc early calls (`rseq`, `clone3`, robust-list, termios), identity calls, `memfd` paths; run under a seccomp simulator on devices without an app filter |
| Glibc guard | a deliberately wrong loader/libc hash makes native launch fail closed with a clear message, not a crash loop |

No apt, dpkg, Flatpak or package-manager operation is part of Gate 1. If a test
needs a new binary, it is added to the test image on the build host and the
image is replaced.

### Performance protocol

- Baseline: current Brazo on the Redmi (stock Termux + proot, plus the same
  program versions where practical). Record the full Brazo configuration and
  proot version, because its tunables change results.
- Candidate: the Gate 1 native launcher on the same programs and files, on the
  same tablet, with the same power/thermal state. Interleave baseline and
  candidate runs rather than running all of one then all of the other.
- At least five runs per metric; report median, minimum, maximum and spread.
  Discard only runs with a recorded reason (thermal throttle, other foreground
  load, etc.).
- Metrics:
  - `stat` loop and `open/read/close` loop over a real project tree;
  - process launch (`fork+exec` of `/bin/true`, a shell, `git --version`);
  - `tar` of a real repository and a `node_modules` tree, recursive `find`, a
    Python import/stat walk, `git status`;
  - pure CPU hash as a control that should show no speedup.
- Use small independent harnesses written for this project. DroidDeck's or
  Cortex's benchmark code may be read under their licences, but its numbers are
  not Brazo Native measurements.

Proposed pass bar (to confirm with the owner before running):

- every correctness case passes, no unexplained crash on Android 16, and failure
  modes plus rollback are documented;
- path-heavy operations and process launch improve by at least 2x over the
  stock Brazo proot baseline in the median, with no regression on pure CPU work;
  if the measured gain is smaller, report it and let the owner decide whether
  the gate still passes rather than hiding it.

### Fail / stop conditions

- A required ordinary program cannot run correctly and the failure is in
  Android policy rather than a fixable shim.
- The loader/libc patch cannot be bounded to known build IDs and the maintainers
  cannot state how it will survive Ubuntu image rebuilds.
- The only way to start binaries is to weaken the app's target SDK/security
  model or depend on a tracer on the hot path.

## Gate 2 — app-hosted Wayland server + nested compositor

### Proposed architecture for the spike

```
Android SurfaceView
  └── BrazoDisplayService (app process, bionic)
        • minimal Wayland server (socket in app runtime dir)
        • advertises the protocol versions the nested compositor binds
        • presents compositor frames into an Android surface
        • forwards hardware keys, touch, pointer and clipboard
  └── Hyprland 0.57.2 + Aquamarine 0.16.0 (guest, pinned source + Android patchset)
        • nested Wayland client of BrazoDisplayService
        • tiling, workspaces, window rules and input focus
        • starts XWayland for X11 clients
        • runs Kitty, fuzzel, wvkbd and test apps
```

The app is not the tiling window manager. Hyprland is the WM and compositor; the
app owns the Android-facing display and input bridge. The Android UI is limited
to the surface, an extra-keys/modifier overlay for touch, connection/status and
recovery controls during the spike.

### Host/server protocol baseline

The host must advertise at least the interfaces and versions that Aquamarine's
Wayland backend binds:

- `wl_compositor` v6, `wl_shm` v1, `wl_seat` v9, `xdg_wm_base` v6;
- `wl_output` with mode/scale/geometry and refresh information;
- `zwp_linux_dmabuf_v1` v4 only if the dmabuf experiment is enabled, with
  formats/modifiers and feedback consistent with the chosen presentation path;
- server-side decorations as needed, viewporter, presentation feedback, data
  device manager / clipboard, and the seat input devices the spike uses.

The host code must version-check what it advertises and fail with a diagnostic
when a compositor requests a protocol it does not implement. A host protocol
smoke test should be part of every image rebuild.

### Presentation paths to evaluate, in order

1. **SHM copy baseline.** Hyprland's nested output uses Aquamarine's Android SHM
   allocator and our host copies/blits into the Android surface. This is the
   path already exercised in the Omnihome chain and is the Gate 2 baseline; it
   is not yet proved inside our app-hosted server.
2. **GPU presentation.** If the SHM path is stable but measured latency or
   bandwidth is inadequate, test a dmabuf path: Turnip/KGSL export from the guest
   into an Android-side importer, or the system Vulkan/EGL import path. This is
   an exploration of the confirmed architecture, not a requirement to keep the
   first spike small.
3. Software fallback for the host (CPU blit) is acceptable for the spike only to
   isolate a bug; it is not a daily-driver result.

### Functional tests

- Launch Kitty natively on Wayland, type commands, run a shell prompt, scroll
  with touch and with a wheel, and open a second window.
- Launch a simple X11 application through XWayland and verify focus, input,
  resizing and clipboard.
- Launch fuzzel, open a terminal and a test app.
- Show `wvkbd` through the input-method path; type into Kitty and a native
  text-input client; hide/show it; verify hardware-key passthrough still works.
- Hardware keyboard: Ctrl/Alt combinations used by the WM and apps, Alt+r
  launcher binding, modifiers across focus changes, key repeat, layouts via
  xkb; record any combination Android/HyperOS intercepts.
- Touch: tap, drag, scroll, long-press-equivalent, on-screen modifiers, window
  switching. Record what is emulated single-pointer behaviour and what is a
  compositor gesture.
- Clipboard: copy/paste guest-to-guest, guest-to-Android, Android-to-guest, for
  text; large/unsupported MIME types fail cleanly.
- Resize and rotation (or at least surface recreate), background/foreground,
  screen off/on, and one suspend/resume cycle. Document what state is preserved.
- Confirm there is no Termux:X11, no separate X server app, and no X11 WM process
  in the chain.

### Performance and soak measurements

Compare against the current Brazo session on the same tablet:

- idle CPU and PSS over a fixed window with one Kitty window and no typing;
- key press to visible character in Kitty (high-speed camera or a timestamped
  screen marker; not just an Android frame counter), median and tail;
- touch scroll responsiveness and dropped frames while scrolling a long file;
- cold start: app process start -> first full Hyprland frame -> shell prompt
  ready; and warm start with the image cached;
- memory PSS/RSS for host, compositor, XWayland and Kitty; battery/thermal notes
  over a 15-minute idle and a 15-minute active session.

The performance comparison is **not** a Hyprland-vs-Sway contest yet. If Hyprland
passes functional and usability checks, its numbers are compared with Brazo's
current X11/Termux:X11 session and with the owner's acceptance bar. A Sway
comparison (Sway 1.11 from the Ubuntu archive, with whatever renderer works under
the spike host) is a secondary experiment and should not block the Hyprland
integration.

### Proposed pass bar

- Functional tests pass; the terminal is usable with responsive hardware-key
  input and touch scrolling; XWayland app works; OSK input commits text.
- Hyprland/Aquamarine start reliably across repeated cold starts (at least ten),
  and the session survives a 30-minute active soak without a compositor crash,
  blank output or lost input.
- Idle overhead is measured and acceptable to the owner; a fixed-rate compositor
  loop that cannot be fixed in Aquamarine's nested idle handling is a failure
  for a fanless tablet unless the owner accepts it.
- No dependence on Termux:X11, proot, DRM device nodes, systemd, apt or Flatpak.

### Fail / stop conditions

- Only a software/unaccelerated presentation path is stable and its measured
  input latency or scroll smoothness is worse than the current Brazo session.
- Key combinations needed by the workflow are swallowed by Android/HyperOS and
  no acceptable capture mechanism (for example an AccessibilityService) can
  recover them.
- Nested Hyprland cannot be made stable with a small, pinned patch delta, or
  updates to the pinned pair break the host protocol on every bump.
- XWayland cannot run inside the native userland alongside the compositor, and
  the fixed stack cannot avoid X11 applications.

## Recording and rollback for both gates

- Each spike gets a dated report in `brazo-native/research/` listing source
  commits, versions, raw benchmark files and the exact device/build identifiers.
- A negative result is recorded with the failing command and logs; the next
  attempt must not silently switch programs or baselines.
- The spike APK uses a separate application ID. It is not installed over Brazo
  or Termux, and no parent guide or `brazo/` file is changed to test it.
- Until Gate 2 passes, the current Termux/proot Brazo session remains the
  working daily driver.
