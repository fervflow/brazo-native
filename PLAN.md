# Brazo Native — implementation plan

**Written:** 2026-12-17T15:48:04Z
**Status:** approved direction, implementation not started.
**Owner decisions:** see [`decisions/gate-0.md`](decisions/gate-0.md).
**Companion documents:** [`research/`](research/) for evidence,
[`spikes/gate-1-and-gate-2.md`](spikes/gate-1-and-gate-2.md) for the first two
spike protocols, [`SETUP.md`](SETUP.md) for host and tablet prerequisites.

This plan replaces the earlier "open questions" framing with a build sequence.
Gate numbers stay aligned with the parent brief, but one decision changed on
2026-12-17: the fixed editor is **Zed**. VS Code is optional, and Neovim/LazyVim
is deferred.

---

## 1. Outcome and v1 boundary

A contractor/developer can use the Redmi Pad 2 Pro as a daily coding station
with:

- a glibc Ubuntu 26.04 arm64 userland running native applications directly on
  Android's kernel, with no proot and no apt in v1;
- an integrated app-hosted Wayland display with a keyboard-first Hyprland
  desktop, XWayland for X11 programs, touch as a designed-in secondary input,
  and no Termux:X11 or separate display app;
- one fixed application per role: **Zed** editor, **Firefox** browser,
  **Luciole** file manager, **Kitty** terminal, **fuzzel** launcher;
- a usable fixed dev stack: zsh + dotfiles, git, mise, Node, Python, pnpm,
  compilers, Playwright Chromium and opencode;
- reliable first-run installation, image updates, rollback, persistent home and
  a way to capture logs when something fails.

Not in v1:

- gaming (Proton, Wine, FEX, Box64, Gamescope, Steam, frame generation);
- proot, apt/dpkg, Flatpak, systemd as init, real root;
- Neovim/LazyVim (deferred until after the MVP);
- multiple selectable editors, browsers or file managers, or an app catalogue;
- phone-first layouts, multi-user, system-wide services.

**VS Code is optional.** It is not in the base image and is not required for
Gate 3. After the MVP works, an optional, verified VS Code installer can fetch
the official arm64 build from Microsoft at the user's request, with the same
wrapper flags used today. If Zed fails Gate 3, VS Code becomes the fallback
candidate only after the owner agrees; it is not silently swapped in.

**Neovim is deferred.** The LazyVim/AstroNvim research remains in
[`research/2026-12-15T171246Z-neovim-distributions.md`](research/2026-12-15T171246Z-neovim-distributions.md)
for a later addition; no Neovim configuration or plugin cache is built into v1.

---

## 2. Target architecture

### 2.1 Process and display path

```
Android 16 / Redmi Pad 2 Pro (unrooted, arm64)
│
├── Brazo Native app (bionic, GPL-3.0, targetSdk 36)
│   ├── Activity + SurfaceView + touch extra-keys overlay
│   ├── Foreground session service (lifecycle, notification, logs)
│   ├── BrazoDisplay: minimal Wayland server + EGL/Vulkan presentation
│   │     • socket in app runtime dir
│   │     • keyboard / pointer / touch / clipboard bridge
│   │     • protocol-version checks matching Aquamarine
│   ├── JNI/native libs:
│   │     • libdexec.so in nativeLibraryDir (W^X-safe ELF launcher)
│   │     • libbrazo-hook.so (Cortex-derived LD_PRELOAD hook)
│   │     • display server + presentation code
│   └── Image manager (download, verify, extract, switch, rollback)
│
│   Wayland socket + frames ▲▼ hardware keys / touch / clipboard
│
└── Ubuntu 26.04 LTS arm64 guest (glibc, same Android UID, no proot, no apt)
    ├── Guest processes on Android's kernel with the hook applied in-process
    ├── Hyprland 0.57.2 + Android-patched Aquamarine 0.16.0
    │     └── XWayland
    ├── Session bus, portals, Secret Service, audio bridge
    ├── Zed (Wayland, Vulkan/Turnip, portals)
    ├── Firefox (Wayland)
    ├── Luciole (Wayland + OpenGL ES)
    ├── Kitty, fuzzel, wvkbd
    ├── PulseAudio → host AAudio sink
    └── Dev tools and user home (mise, Node, Python, git, opencode, …)
```

The app is a **display server and session supervisor**, not the tiling window
manager. Hyprland owns windows, workspaces, input focus and XWayland. The app
owns the Android surface, presentation, the Android-facing input bridge, image
lifecycle and the touch extra-keys overlay.

### 2.2 On-disk layout

```
<app filesDir>/
  images/
    <image-id>/rootfs/        immutable Ubuntu tree, validated glibc/loader
    <image-id>/manifest.json  version, hashes, ABI, build metadata
  home/                       persistent user home (projects, dotfiles, configs)
  staging/                    downloads and extraction, never executed from
  state/current.json          active image, previous image, first-good flag
  state/rollback.json         interrupted update intent
  logs/                       app, hook, session, downloader logs
```

No user data lives inside `images/<id>/rootfs`. Uninstalling the app deletes
everything in app-private storage; the UI must say so and offer a home export.

### 2.3 Image manifest (required fields)

- `format` version, `image_id`, human version, build date, architecture
  `arm64-v8a`;
- package source snapshot and pinned package list (with exact versions);
- SHA-256 and size of the rootfs archive and every manifest file list;
- **glibc/dynamic-loader build IDs and hashes** the hook is allowed to patch;
- **runtime ABI / hook ABI** and minimum app version;
- upstream source pins for patched components (Hyprland, Aquamarine, Mesa/Turnip
  if bundled, hook base);
- optional precomputed patched files or patch-policy version;
- signature over the manifest.

---

## 3. Fixed v1 stack

Every component is the single fixed choice for its role in Gate 3 unless a gate
forces a documented fallback.

| Role | v1 choice | Build / integration notes |
|---|---|---|
| OS base | Ubuntu 26.04 LTS arm64, pinned | Built in an arm64 container from pinned archive snapshot; no in-place upgrades |
| Native runtime | Cortex-derived `LD_PRELOAD` hook + `libdexec.so` | Apache-2.0 notices; loader/libc guard; static/Go patching as needed |
| Display host | App-owned minimal Wayland server | `wl_compositor` 6, `xdg_wm_base` 6, `wl_seat` 9, `wl_shm`, linux-dmabuf when used; SHM copy first |
| Compositor / WM | Hyprland 0.57.2 + Aquamarine 0.16.0, Android-patched | Pin source and patches; Lua config; effects/blur off for baseline; Sway fallback only if Gate 2 fails |
| X11 | XWayland started by Hyprland | Verify inside native runtime |
| Terminal | Kitty | Native Wayland, IME, touch; required by dotfiles contract |
| Editor | Zed, official arm64 tarball | Vulkan 1.3 via Turnip; portals FileChooser/OpenURI/Secret; bwrap AI sandbox unavailable without user namespaces |
| Optional editor | VS Code official arm64, fetched after MVP | Not in image; Microsoft licence; fetch and checksum at install; no-sandbox wrapper |
| Deferred editor | Neovim + LazyVim | Not in v1; research kept for later |
| Browser | Firefox (Mozilla arm64 `.deb`) | Ubuntu archive `firefox` is a snap transitional package; use Mozilla APT source at image build |
| Optional browsers | Chrome / Helium | After MVP; fetched at first run, not baked into the signed image |
| File manager | Luciole v1.2.0 | Pinned `.deb` from Noctalia/NickH Ubuntu 26.04 arm64 repo or verified source build; Nautilus 50.2.2 is the fallback |
| Launcher / bar | fuzzel; Hyprland or lightweight bar | rofi is X11-only; touch extra keys are app-side |
| On-screen keyboard | wvkbd | Guest layer-shell client using `zwp_virtual_keyboard_manager_v1`; manual Android UI toggle; Latin/international layouts, no prediction/CJK guarantee, no Android IME/text-input-v3 bridge |
| Shell / dotfiles | zsh, bash bridge, `fervflow/dotfiles` | Adapt platform-owned files for Hyprland/Wayland; dotfiles stays external |
| Session services | dbus-daemon, xdg-desktop-portal + GTK/hyprland backend, Secret Service, PulseAudio | No systemd; started by session script; portals tested with Zed |
| Dev tools | git, mise, Node LTS, Python, pnpm, Playwright Chromium, opencode, compilers | Baked into image or seeded into home; project deps live in home |
| Audio | Guest PulseAudio → Unix socket/pipe → host AAudio | No guest access to Android audio; latency adequate for media/notifications, not a DAW |

**Fallback rules**

- Hyprland fails Gate 2 → evaluate Sway with a dedicated wlroots/KGSL nested
  backend spike and record go/no-go; do not ship an untested fallback.
- Zed fails Gate 3 → pause and bring the failure to the owner; VS Code is the
  next candidate for primary editor, not an automatic substitution.
- Luciole fails Gate 3 → Nautilus 50.2.2 from the Ubuntu archive becomes the v1
  file manager; Luciole can return at Gate 4.

---

## 4. Repository layout to create

`brazo-native/` becomes its own GPL-3.0 git repository. The existing research,
decisions and spike documents stay at the top level.

```
brazo-native/
  PLAN.md  README.md  SETUP.md
  decisions/  research/  spikes/
  android/                 Gradle Android project (Kotlin/Java + JNI)
  native/
    exec/                  libdexec.so sources and tests
    hook/                  Cortex-derived hook, tests, seccomp simulator
    display/               app-side Wayland server, renderer, input bridge
  image/
    Dockerfile             arm64 Ubuntu image build
    packages/              pinned package lists and versions
    overlay/               session scripts, Hyprland Lua config, portal/audio setup
    build-image.sh         reproducible build producing manifest + archive
  patches/                 Hyprland, Aquamarine, Mesa/Turnip and other source patches
  tools/                   build, adb install, device smoke, benchmarks, image fetch
  tests/                   host unit tests, protocol tests, benchmarks
  third_party/             licences, notices, source pins (no binaries without notice)
```

Nothing under `brazo/` or the parent research guides is changed by app work.

---

## 5. Work packages

### WP0 — Scaffolding and build environment

- Create the GPL-3.0 repo layout, licence and notice files, `.gitignore`,
  Gradle wrapper and minimal Android project (application ID
  `dev.fervflow.brazonative` or the owner's preferred ID).
- Provision a project-local Android SDK/NDK/JDK toolchain or a Docker build
  image; record exact versions. Do not depend on system-wide Omarchy packages.
- Add scripts: build debug APK, install via `adb`, capture logcat, run host unit
  tests, build arm64 image container.
- Confirm the empty debug app installs and launches on the Redmi.

**Exit:** clean checkout builds an installable empty APK on the host; device
install path is known, including the HyperOS fallback if plain `adb install`
is refused.

### WP1 — Native runtime and pinned image (Gate 1)

- Build the Ubuntu 26.04 arm64 image in Docker from a pinned snapshot; create
  the manifest and test fixture image.
- Integrate the Cortex-derived hook and `libdexec.so`; implement the loader/libc
  identity guard and fail-closed behaviour.
- Implement minimal launcher service and test commands in the app.
- Add the Gate 1 correctness matrix and benchmark harness from
  [`spikes/gate-1-and-gate-2.md`](spikes/gate-1-and-gate-2.md).
- Run A/B path and launch benchmarks against current Brazo on the Redmi; record
  every build ID and failure mode.

**Exit:** Gate 1 pass (correctness matrix, clear latency gain, rollback
understood, no proot/tracer on hot path).

### WP2 — App-hosted Wayland display and input bridge (Gate 2)

- Implement `BrazoDisplay`: Wayland server event loop, required globals and
  version checking, socket lifecycle and protocol tests.
- Implement `SurfaceView` + JNI bridge; SHM frame upload and blit into the
  Android surface as the baseline; add the dmabuf/Vulkan experiment only after
  the baseline works.
- Input bridge: hardware key events, modifiers, pointer/touch forwarding,
  clipboard text both ways, touch extra-keys overlay (modifiers, Esc, Tab,
  arrows, window switch).
- Lifecycle: surface create/destroy, foreground service, screen off/on,
  rotation/resize plumbing, log capture; keep the session alive while the app is
  foregrounded/backgrounded as far as Android 16 permits.

**Exit (with WP3):** Gate 2 functional tests pass and measured input latency,
idle cost and stability are acceptable.

### WP3 — Hyprland nested session (Gate 2)

- Build Hyprland 0.57.2, Aquamarine 0.16.0 and matched Hypr libraries from pinned
  source for Ubuntu 26.04 arm64; start from the Omnihome Android patch set and
  keep only the patches we understand and test.
- Write the Lua config: Mod = Alt (consistent with Brazo), `Alt+r` launcher,
  workspaces, tiling bindings, no animations/blur/shadows baseline, one output,
  layer-shell rules for bar/OSK, XWayland enabled.
- Session script: environment, private runtime dir, socket, dbus-run-session,
  Hyprland launch, wvkbd, fuzzel, XWayland, watchdog and clean stop.
- Verify Kitty on Wayland, an X11 app through XWayland, touch tap/scroll/drag,
  hardware keys, Alt shortcuts, text-input/OSK, clipboard, resize/rotation and
  suspend/resume basics.
- Run `vulkaninfo` / a Wayland Vulkan client (`vkcube-wayland`) under Turnip to
  prove Vulkan 1.3 is usable before Zed work begins. This is a Gate 2 exit
  requirement because Zed depends on it.
- Keep Sway only as a time-boxed fallback experiment if Hyprland fails.

**Exit:** Gate 2 pass with a pinned, reproducible Hyprland/Aquamarine build and
measured baseline numbers. No Termux:X11 in the process tree.

### WP4 — Fixed dev stack and session services (Gate 3)

- Bake Kitty, fuzzel, wvkbd, fonts, zsh, git, compilers, Python, Node, mise,
  pnpm, Playwright Chromium and opencode into the image or a verified seed step.
- **Zed:** pinned official arm64 tarball; install into home/image overlay; verify
  Vulkan/Turnip startup, Wayland window, keyboard + OSK, file open/save, project
  search, integrated terminal, CLI (`zeditor`/`zed`), extensions and settings.
  Add and test the portal/keyring stack it needs (`xdg-desktop-portal`,
  `xdg-desktop-portal-gtk` and/or Hyprland backend, Secret Service such as
  gnome-keyring). Document that bwrap-based AI sandboxing is unavailable without
  user namespaces and disable unsupported paths cleanly.
- **Firefox:** install Mozilla arm64 `.deb`; Wayland launch, GPU/rendering,
  profile persistence, portal file dialogs, clipboard, Playwright side-by-side.
- **Luciole:** pinned package; keyboard/touch tests, GPU and software fallback,
  portal file-picker integration with Zed/Firefox; Nautilus fallback only if it
  fails.
- **Session services:** dbus session, portals, Secret Service, PulseAudio → host
  AAudio bridge, timezone/locale, XDG user dirs, clipboard bridge, persistent
  home and dotfiles adaptation.
- **Optional VS Code installer:** after MVP, a separate settings action that
  fetches the official build, verifies it and applies the wrapper. Not part of
  the base image.
- Device smoke script covering login/start, terminal prompt, edit/save in Zed,
  browse, file operations, clipboard and shutdown.

**Exit:** Gate 3 pass, including a real coding session on the tablet.

### WP5 — Packaging, updates, recovery and app UX (Gate 3 / Gate 5)

- Image manager: download resumable over HTTPS, verify signature/checksum, free
  space check, extract to staging, fsync, atomic switch, keep previous image.
- Local image import via file picker or `adb push` for development/offline.
- Runtime/app compatibility check against manifest ABI and loader hashes.
- Startup self-test (launch `/bin/true`, `git --version`, check Hyprland binary
  and loader hash) and automatic rollback or a one-tap rollback to the previous
  image. Never leave a half-switched state.
- Minimal, opinionated UI: first-run install/download screen, start/stop session,
  progress, error with log export, rollback/reset, storage use, home export.
- Foreground service notification, child-process-restriction diagnostic, storage
  and battery-optimisation guidance.
- Update tests: interrupted download, interrupted extraction, low space, wrong
  signature, runtime ABI mismatch, previous-image fallback, user home preserved.

**Exit:** install/update/rollback tests pass on device; user data survives image
switches.

### WP6 — Benchmarks, QA and device regression

- Own the R5 protocol and harness: cold/warm runs, interleaved baseline and
  candidate, median and spread, same power/thermal state; record raw CSV.
- Baselines: current Brazo (Termux/proot/X11), Gate 1 native, Gate 2 display
  paths, Gate 3 MVP.
- Workloads: process launch, stat/open loops, tar/find/git status/clone, npm/pnpm
  install, Node/Python build, Zed open/search, Firefox cold start, Playwright
  Chromium launch, GUI app launch, idle/active PSS/CPU/battery.
- Input latency (hardware camera or timestamped marker), touch scroll, OSK/IME
  latency, window switching and clipboard latency.
- Soak tests: repeated cold starts, 30+ minute active session, background/
  foreground, network loss, low storage, rotation.

### WP7 — Hardening and release (Gate 5)

- Path/symlink security review of the hook; confirm guest code cannot escape the
  Android app sandbox and document that it is not an intra-guest sandbox.
- Licence/notice inventory, GPL corresponding-source archive linked from every
  release, third-party notices for Apache/BSD/MIT components, Zed/VS Code/Firefox
  distribution decisions recorded.
- Reproducible image build; source pins and hashes checked into the repo.
- Crash/log collection and bug-report bundle; release signing key custody;
  versioning (`app version` + `runtime API` + `image id`).
- Documentation: user install/update guide, troubleshooting, known limitations
  (no apt, no systemd, no predictive IME, no bwrap features, touch as
  single-pointer, etc.), developer build guide, device matrix.

---

## 6. Gate sequence and exit criteria

| Gate | Main work | Exit criteria | If it fails |
|---|---|---|---|
| **0 — Research / decisions** | Done 2026-12-15/17; remaining provider checks happen inside WP1/2 | Decisions recorded; plan and spike specs written | Revise before building |
| **1 — Native userland spike** | WP1 | Bash/git/Python/Node/static binaries run with no tracer; correctness matrix passes; clear median gain on path-heavy/launch benchmarks; loader guard works | Fix hook or stop; do not proceed to desktop |
| **2 — Display/input + compositor spike** | WP2 + WP3 | App-hosted Wayland server + Hyprland 0.57.2/Aquamarine 0.16 show Kitty and an XWayland app; hardware keys, touch and wvkbd work; clipboard works; Vulkan 1.3 Wayland client works via Turnip; idle CPU/latency/stability acceptable; no Termux:X11 | Revisit Sway or presentation path; record negative result |
| **3 — Daily-driver MVP** | WP4 + WP5 | Fixed stack complete: Zed, Firefox, Luciole, Kitty, fuzzel, dev toolchain, audio, portals, persistence, first-run install/update/rollback. A real edit/build/run/browse day without proot or apt. Benchmarks beat Brazo baseline in core operations with acceptable memory/thermals | Fix the failing app/service or invoke its documented fallback; owner reviews |
| **4 — Optional expansion** | After MVP | VS Code optional installer validated (if wanted); Chrome/Helium optional path; Folio or other file-manager trial; any later Neovim addition; decide whether a chooser/catalogue is warranted | Keep single fixed choices |
| **5 — Hardening and release** | WP7 | Licences/notices, reproducible image, update/rollback tests, security notes, docs, crash/log bundle, signed release | Hold release |

The original Gate 4 editor comparison is superseded by the owner's choice: Zed
is the v1 editor. Gate 4 now covers optional expansions and fallback
qualification, unless Zed fails Gate 3.

---

## 7. Packaging and update model — confirmation and refinements

The confirmed model is retained: **small APK + first-run download of a signed
Ubuntu image, versioned directories, atomic switch, previous-image rollback,
separate home.** No fundamentally different model looks better for v1:

- Baking the 0.8–1.5 GB image into the APK makes every app update huge, slows
  install, complicates checksums and is worse for sideloading and Play-style
  delivery.
- Downloading every component at runtime would reintroduce package management
  and non-reproducibility; the image must stay fixed.
- Letting the user update individual packages with apt is explicitly out of v1.

Refinements worth adopting:

1. **Development images use local import, not repeated downloads.** The release
   path downloads the image; Gate 1/2 use `adb push` + local image import so
   builds are fast and testable offline.
2. **Manifest covers runtime compatibility, not just files.** The app checks
   `runtime ABI`, hook ABI and allowed loader hashes before switching. An app
   update that cannot run an existing image asks for a compatible image rather
   than trying to patch blindly.
3. **Two-phase commit.** Write `rollback.json` with current/next image IDs,
   extract and verify in `staging/`, verify manifest signature, rename to final
   directory, select next, run startup self-test; only then mark it good. On
   failure, restore `previous`.
4. **Seeded home is separate from the OS image.** Toolchains/plugins/extensions
   that are not system packages live in `home/` and are seeded once; image
   updates never overwrite user files. Home export is a documented backup path.
5. **Free-space rule.** Require compressed + extracted + safety margin before
   download/extract; fail early with a clear number, not midway through
   extraction.
6. **Keep one previous image.** Delete older images only after a good startup and
   with the user's storage action. A reset option separates "reset OS" from
   "erase home".

---

## 8. Security, licensing and known limitations

- **Not a sandbox:** native hook translation is compatibility, not isolation.
  Guest programs, including a browser without its sandbox, run with the Android
  app UID and can read other guest files. The Android app sandbox remains the
  outer boundary. Document this in the user guide.
- **Browser and editor sandboxing:** Chromium/Firefox/Electron/Zed sandboxes
  that need user namespaces or setuid helpers are unavailable or reduced; Zed's
  bwrap AI sandbox is not expected to work. Keep permissions minimal and avoid
  storing unrelated secrets in guest home.
- **Loader patching:** only known glibc/loader builds; hash guard fails closed;
  no in-place system upgrades that replace glibc.
- **GPL-3.0:** source and notices for the app and modified components; separate
  source archive per release; third-party notices for Apache-2.0 hook, BSD-3
  Hyprland/Aquamarine patches, MIT components, Mozilla/Firefox terms and fonts.
- **Zed:** GPL-3.0; official arm64 tarball pinned/checksummed; if distributed in
  an image, include notices/source offer as required. Prefer first-run fetch into
  home where practical.
- **VS Code (optional):** proprietary product licence; not redistributed in the
  base image; fetch from Microsoft, checksum and apply wrapper.
- **Touch/IME:** single-finger touch as pointer is the baseline; multi-touch
  gestures are host/app gestures or absent; wvkbd gives Latin/international
  text entry, not predictive/CJK Gboard parity.
- **Android environment:** on Android 14+ the user normally needs Developer
  options → Disable child process restrictions; HyperOS may block plain
  `adb install`, requiring the `/data/local/tmp` `pm install` path. These are
  setup requirements, not bugs to hide.

---

## 9. Risks and mitigations

| # | Risk | Impact | Mitigation / trigger |
|---|---|---|---|
| R1 | Nested Hyprland/Aquamarine fails on KGSL or is unstable/idle-heavy | Gate 2 blocked | Use pinned Omnihome Android patchset; lean config; measure idle/latency; time-boxed Sway fallback with new wlroots backend work |
| R2 | App-side Wayland host protocol or SHM presentation too slow/fragile | Display unusable | Version-checked minimal host; SHM baseline; dmabuf/Vulkan spike only after baseline; protocol tests |
| R3 | **Zed cannot start/usefully run:** Vulkan 1.3 via Turnip, portals, Secret Service, bwrap sandbox | Primary editor fails | Prove Vulkan 1.3 `vkcube-wayland` in Gate 2; include portal + keyring stack in session; disable bwrap-only features; test early in Gate 3; fallback discussion with owner (VS Code) |
| R4 | Android/HyperOS swallows Alt/Super shortcuts | Keyboard-first promise broken | Alt as Mod1, Alt+r launcher as today; test matrix; AccessibilityService key capture fallback |
| R5 | Phantom process killer kills session | Interrupted work | Foreground service; diagnostic and user guidance to disable child process restrictions; keep alive while foregrounded; count processes |
| R6 | glibc/loader update or image rebuild breaks hook | Desk boot failure | Immutable pinned image, loader hash guard, reproducible rebuild, rollback, mandatory glibc-change regression test |
| R7 | Firefox/VS Code/Chromium raw syscalls/seccomp issues | App-specific failures | Gate 1/3 app tests; wrappers; Firefox primary so no Chromium dependency in base; optional VS Code only after validation |
| R8 | 8 GB RAM pressure (Zed + Firefox + Playwright + agents) | Swapping/kills | Measure PSS; keep base lean; avoid indexers/heavy LSPs by default; document session limits; no Neovim currently |
| R9 | Image/build toolchain complexity (arm64 cross-build, Hyprland C++26) | Schedule slip | Docker + binfmt already available on host; pinned build container; build only required components; Omnihome build scripts as reference |
| R10 | Third-party packages (Luciole repo, Mozilla APT, pinned Zed tarball) | Supply/reproducibility | Verify keys/checksums, pin `.deb`/tarball, source-build fallback, no runtime apt |
| R11 | Touch/IME limitations | Daily usability | Single-touch + drag scroll + wvkbd + extra-keys overlay are explicit acceptance tests; don't promise Gboard/CJK parity |
| R12 | Scope creep (catalog, gaming, apt, multiple choices) | Never ships | Fixed v1 stack; optional items only in Gate 4; owner gate reviews |

---

## 10. Effort and critical path (estimates, not measured)

| Stage | Work | Estimate (engineer-weeks) |
|---|---|---:|
| WP0 | Scaffolding, toolchain, empty app on device | 1–2 |
| Gate 1 | WP1 native runtime + image + benchmarks | 4–6 |
| Gate 2 | WP2 host display + WP3 Hyprland session + Vulkan probe | 6–10 |
| Gate 3 | WP4 fixed stack/services (incl. Zed portals/keyring) + WP5 packaging | 10–14 |
| Gate 4–5 | WP6/WP7 optional expansion, hardening, release | 5–8 |
| **Total** | | **26–40 engineer-weeks** |

One experienced engineer: roughly **6–9 months**; two engineers: roughly **3–5
months**. Critical path: Gate 1 hook/image → Gate 2 Hyprland/Aquamarine nested
display + host presentation → Gate 2 Vulkan probe → Gate 3 Zed integration.

---

## 11. Immediate execution order

1. **WP0 (days 1–3):** create git repo layout, licence/notices, Gradle wrapper,
   local Android SDK/NDK provisioning, build and install an empty test APK on
   the Redmi.
2. **Gate 1 (weeks 1–3):** arm64 Ubuntu image build, hook + `libdexec` integration,
   correctness harness, first A/B benchmark against current Brazo.
3. **Gate 2a (weeks 3–6):** `BrazoDisplay` host server with SHM presentation and
   input bridge; get a test Wayland client on screen.
4. **Gate 2b (weeks 5–10):** build/package patched Hyprland/Aquamarine, nested
   session, XWayland, Kitty, wvkbd, keys/touch/clipboard, Vulkan 1.3 probe; run
   gate measurements.
5. **Gate 3 (weeks 10–20):** Zed + portals/keyring, Firefox, Luciole, audio,
   toolchains, packaging/update/rollback, real coding session and benchmark.
6. **Gate 4–5:** optional VS Code installer, optional browsers, fallback app
   decisions, hardening and release.

No work on VS Code, Chrome/Helium, Neovim or extra file managers starts before
Gate 3 passes, unless it is needed to de-risk Zed (for example a minimal VS Code
launch probe, which is still optional).

---

## 12. Setup required to start

Host tooling can be provisioned by the agent (project-local Android SDK/NDK or
a build container); only the tablet-side setup needs the owner. The exact
checklist and current host state are in [`SETUP.md`](SETUP.md). In short:

- connect the Redmi with USB debugging authorized so `adb devices` reports a
  device;
- enable **Install via USB** (HyperOS) and **Disable child process restrictions**
  (Android 14+);
- allow the Android SDK licence prompts if the project-local toolchain is used;
- no root, custom ROM, Termux change or host package uninstall is required.
