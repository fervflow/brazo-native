# Brazo Native — implementing-agent instructions

**Project root:** `/run/media/fer/Sources/linux_on_arm/brazo-native`
**Handoff written:** 2026-12-17T16:00:10Z
**State at handoff:** research, decisions and implementation plan exist; **no app
code, no `.toolchain/`, no git repository yet.**

This is the operating brief for the agent implementing Brazo Native. Read it
before touching anything, then read the documents below in order.

## 1. Read order

1. `AGENTS.md` — this file.
2. `decisions/gate-0.md` — what the owner has confirmed; it supersedes the
   parent brief and older research where they differ.
3. `PLAN.md` — architecture, fixed stack, work packages, gates, packaging,
   risks and execution order.
4. `SETUP.md` — verified host/tablet state and toolchain provisioning.
5. `spikes/gate-1-and-gate-2.md` — acceptance matrix and benchmark protocol for
   the first two gates.
6. `research/2026-12-15T*.md` — dated evidence for Hyprland/Sway, file managers
   and the deferred Neovim research.

`../brazo-native-plan.md` is the owner's original brief. Its "open decisions"
section is historical; the confirmed decisions live in `decisions/gate-0.md`.

## 2. Workspace boundaries

- Everything generated for Brazo Native goes under `brazo-native/`. Work with
  `brazo-native/` as the project root.
- **Do not modify** `../brazo/` (the existing MIT Termux installer), `../omnihome/`
  (reference implementation and patches), the parent research guides, or
  `../brazo-native-plan.md`. Read them freely.
- Do not change, uninstall or reconfigure the existing Termux/Brazo install or
  Termux:X11 on the tablet. Brazo Native uses its own application ID.
- Do not commit `.toolchain/`, downloaded images, signing keys, APKs, build
  directories or logs. A `.gitignore` is already at this root.
- Initialise `brazo-native/` as its own **GPL-3.0** git repository when starting
  WP0. Include the full licence text and source/notice obligations for reused
  components.

## 3. Confirmed decisions (do not reopen without the owner)

- **Licence:** GPL-3.0 for Brazo Native. The MIT `brazo/` tree stays MIT.
- **OS base:** pinned **Ubuntu 26.04 LTS arm64** image, versioned and immutable;
  no in-place upgrades of glibc/loader; no rolling distro.
- **Runtime:** Cortex-derived `LD_PRELOAD` hook plus `libdexec.so` in
  `nativeLibraryDir`. **No proot, no ptrace tracer, no apt/dpkg, no Flatpak**
  on the v1 path. Normal apps and system components run natively.
- **Display:** the Android app owns a minimal **Wayland display server** and
  presents into its surface. A nested compositor provides tiling/WM and
  XWayland. No Termux:X11, separate X server app, Gamescope or X11 WM.
- **Compositor/WM:** **Hyprland 0.57.2 + Android-patched Aquamarine 0.16.0**,
  built from pinned source, effects disabled for the baseline. Sway is **only**
  a Gate 2 fallback candidate requiring a dedicated wlroots/KGSL spike and owner
  review; do not switch silently or install both.
- **Editor:** **Zed** (official arm64 build) is the single v1 editor.
  - **VS Code** is optional: not in the base image or Gate 3; its verified
    installer is a post-MVP (Gate 4) item unless the owner brings it forward.
  - **Neovim/LazyVim** is deferred and not part of v1.
- **Browser:** **Firefox** from Mozilla's arm64 `.deb` (Ubuntu 26.04's archive
  `firefox` is a snap transitional package). Chrome/Helium are optional later
  additions, never baked into the redistributed image.
- **File manager:** **Luciole v1.2.0**, pinned package or verified source build.
  **Nautilus 50.2.2** from the Ubuntu archive is the fallback only if Gate 3
  fails; Folio/Flea are not v1 choices.
- **Other fixed choices:** Kitty terminal, fuzzel launcher, wvkbd (guest
  virtual-keyboard OSK), zsh + `fervflow/dotfiles`, git/mise/Node LTS/Python/pnpm/
  Playwright Chromium/opencode/compilers.
- **Packaging:** small APK + first-run download of a signed, checksum-pinned
  Ubuntu image; staging extraction, atomic switch, startup self-test,
  previous-image rollback, separate persistent home, local image import for
  development. No better model was found; see `PLAN.md` §7.

If a confirmed choice fails a gate, stop, record the failure with logs and a
dated note, and ask the owner before invoking a fallback.

## 4. Gate discipline and order

Start with **WP0**, then **Gate 1**, then **Gate 2**, then **Gate 3**. Do not jump
to a polished launcher, app catalogue, optional apps or the full desktop image.

- **WP0 — scaffolding:** repo, GPL licence/notices, Gradle wrapper, project-local
  Android SDK/NDK/JDK, empty debug APK built and installed on the tablet.
- **Gate 1 — native userland:** test Ubuntu image, hook + `libdexec.so`,
  correctness matrix (paths, exec, signals, sockets/shm, scripts, static Go/C/Rust,
  blocked syscalls, loader-hash fail-closed), and A/B benchmarks against current
  Brazo (proot) on the Redmi. No apt/package manager tests.
- **Gate 2 — display/input + compositor:** app-hosted Wayland server with the
  protocol versions Hyprland/Aquamarine binds (`wl_compositor` 6, `xdg_wm_base`
  6, `wl_seat` 9, `wl_shm`, linux-dmabuf where used), SHM presentation baseline
  (dmabuf/Vulkan only as a later experiment); nested Hyprland; XWayland; Kitty;
  fuzzel; wvkbd; hardware keys, touch, clipboard; resize/rotation and
  background/resume basics. **Exit requires a Vulkan 1.3 Wayland client working
  through Turnip/KGSL** (for example `vulkaninfo` and `vkcube-wayland`), because
  Zed depends on it. No Termux:X11 in the process tree.
- **Gate 3 — daily-driver MVP:** fixed stack complete, including **Zed**,
  Firefox, Luciole, Kitty, fuzzel, dev toolchain, audio (guest PulseAudio to
  host AAudio), D-Bus session, portals + Secret Service for Zed, persistent
  home, first-run image install/update/rollback. A real edit/build/run/browse
  day on the tablet without proot or apt, with measured memory/thermals/latency.
- **Gate 4+:** optional VS Code installer, Chrome/Helium, Folio, later Neovim,
  hardening, release. The original Gate 4 editor comparison is superseded by
  Zed as the v1 editor unless Zed fails Gate 3.

**Gate branches are not merged automatically.** Keep all gate work and
iteration fixes on the gate branch. **Do not squash-merge a gate into `main`
until the owner explicitly says the gate is considered done.** When you believe
a gate is ready, present the evidence and wait for the owner's approval; never
merge it on your own. Any owner-requested fixes after review stay on the same
gate branch and become part of that gate before the final squash merge.

## 5. Hard technical constraints and traps

1. **Target:** `targetSdk 36`, `minSdk` chosen deliberately (plan targets Android
   16 reference device; document minimum), arm64-v8a only. Build native code
   16 KB-page friendly where practical.
2. **Android W^X:** from targetSdk 29, files in app data cannot be `execve`d.
   The only host-side entry point is an executable in `nativeLibraryDir`
   (`libdexec.so`) that maps the guest ELF/interpreter; guest `execve` paths
   must go through the hook. Do not lower targetSdk to bypass this.
3. **glibc/loader guard:** patch only exact loader/libc build IDs recorded in the
   image manifest. Record IDs/hashes in manifest, refuse unknown builds with a
   clear diagnostic and rollback path. Do not blind-patch new glibc versions.
4. **No user namespaces:** Android's app seccomp blocks them. Do not introduce
   Flatpak, bubblewrap-dependent preview sandboxes, Landlock+bwrap helpers, or
   Chromium/Electron sandboxes on the required path. Zed's bwrap AI sandbox is
   unavailable; core editing must work without it. Firefox/VS Code wrappers keep
   `--no-sandbox` where needed and `--disable-dev-shm-usage` as appropriate.
5. **No systemd:** run a session D-Bus with `dbus-run-session` and start session
   services (portals, Secret Service, audio, compositor) explicitly. Portals need
   `FileChooser`, `OpenURI` and `Secret` (or Secret Service) for Zed.
6. **Zed is now a primary dependency.** It needs Vulkan 1.3 via Turnip/KGSL and
   those portals. If Vulkan 1.3 Wayland does not work, report it at Gate 2
   before spending time on Zed packaging. Do not assume it works because
   `vulkaninfo` lists a device.
7. **No apt/proot:** do not add a root helper, chroot package manager or proot
   "just for debugging" to the image. Project dependencies live in home
   (mise/npm/pnpm/pip/Playwright); system components are baked in the image.
8. **Touch is secondary, not absent:** single-finger tap/scroll/drag plus
   on-screen keyboard and extra-keys overlay are acceptance criteria. wvkbd is
   the guest layer-shell keyboard using `zwp_virtual_keyboard_manager_v1`;
   toggle it from the always-visible Android UI button. It is not an Android
   IME bridge and does not use `text-input-v3`/input-method; do not promise
   Gboard prediction or CJK parity.
9. **HyperOS/Android quirks:** keep hardware proot/Brazo untouched. Use
   `adb devices -l` (wireless serial can change). If `adb install` returns
   `INSTALL_FAILED_USER_RESTRICTED`, use `adb push` to `/data/local/tmp` and the
   on-device `pm install` path. Child-process restrictions are already disabled
   on the reference tablet (`settings_enable_monitor_phantom_procs=false`), but
   add a runtime diagnostic because system updates can reset it.
10. **Licences:** preserve Apache-2.0 notices for Cortex-derived hook, BSD-3
    notices for Hyprland/Aquamarine patches, GPL-3.0 notices for copied GPL code.
    Do not bake VS Code or Chrome into a distributed image. Pin and checksum Zed,
    Firefox, Luciole and all upstream source tarballs. Record source pins and
    patch provenance in the repo.
11. **Evidence protocol:** record UTC timestamp, source URL and version/commit
    for fast-moving claims; label measurements vs estimates and vendor vs local
    numbers. Keep failed experiments and negative results. Do not overwrite the
    dated research snapshots; add new dated notes under `research/` using
    `YYYY-MM-DDTHHMMSSZ-slug.md` (see `CONTRIBUTING.md`).

## 6. Verified environment at handoff

Full details in `SETUP.md`. Summary:

- Host: x86_64 Omarchy; 64 GB free on workspace; Docker 29.10.1 usable with
  `linux/arm64` binfmt+buildx; `gh` authenticated as `fervflow`.
- Available: adb (platform-tools 37.0.0p1), Java 27.0.1.1 via mise, Node/pnpm
  via mise, Python, CMake, Clang/GCC, zstd, qemu-aarch64-static, Podman.
- Missing: Android SDK/NDK, global Gradle, Meson/Ninja on host, Rust/Go on host.
- Tablet: **wirelessly connected and authorized** at handoff
  (`192.168.1.9:5555`, product `flute_global`, model `25099RP13G`, Android 16 /
  API 36, `arm64-v8a`, HyperOS `OS3.0.304.0.WPWMIXM`). Verify again with
  `adb devices -l`; the IP/serial may change. No USB cable is required.
- Owner approvals: project-local `.toolchain/` is allowed; use mise for a
  project-local/pinned JDK if needed. **Android SDK licence prompts still need
  owner acceptance** (or explicit authorization to accept them) before
  `sdkmanager` installs platform 36, build-tools and NDK.

### Tablet display rule (owner, 2026-12-25)

Before starting work on the tablet, keep the screen awake and dim it for the
session:

```bash
adb shell settings put system screen_off_timeout 2147483647   # never sleep
adb shell settings put system screen_brightness_mode 0
adb shell settings put system screen_brightness 51            # ~20%
```

When the work is finished or paused, restore the 2-minute screen timeout (and
the tablet's original brightness if it was changed):

```bash
adb shell settings put system screen_brightness_mode 1
adb shell settings put system screen_brightness 86
adb shell settings put system screen_off_timeout 120000
```

## 7. Toolchain conventions

- Put Android SDK/NDK and project tools under `brazo-native/.toolchain/`
  (gitignored), e.g. `.toolchain/android-sdk`. Export `ANDROID_HOME`,
  `ANDROID_SDK_ROOT`, `ANDROID_NDK_HOME` in project build scripts, not in the
  user's global shell config.
- A JDK 21 is available via mise (checked: 21.0.13.1+2.0.LTS) if the selected
  Android Gradle Plugin rejects the existing Java 27. Pin it in a project
  `.mise.toml`; do not change the user's global Java.
- Use the Gradle wrapper checked into the project; do not rely on a global
  Gradle.
- Build the Ubuntu 26.04 arm64 image in Docker with `--platform linux/arm64`.
  Install Meson/Ninja/Rust/Go/Python build dependencies inside that container or
  the build scripts, not on Omarchy.
- Do not run `apt`, `pacman`, `pip --user` etc. on the host system to satisfy
  project build needs; use `.toolchain/`, mise, or containers.
- Pin SDK/NDK/build-tools versions in the build scripts and record them in the
  project README or build manifest.

## 8. First work session — definition of done

1. Read the documents in §1 and confirm `adb devices -l` still shows the tablet.
2. Ask the owner to accept Android SDK licences (or confirm authorization), then
   create `.toolchain/android-sdk` with command-line tools, platform-tools,
   `platforms;android-36`, matching build-tools and a pinned NDK.
3. Initialise git and the GPL-3.0 project skeleton from `PLAN.md` §4; add licence,
   notices and `.gitignore` already present.
4. Create the minimal Android app with Gradle wrapper, build a debug APK, install
   it on the Redmi, and launch it. Record the exact build/install command and any
   HyperOS install workaround in a dated note.
5. Do **not** start Gate 1 hook/image work until the empty app builds and installs;
   do not start Gate 2/3 work before Gate 1 passes.

If anything in the environment differs from `SETUP.md` (device not connected,
SDK licence refused, Docker arm64 unavailable), stop and record it rather than
improvising around the owner's setup.
