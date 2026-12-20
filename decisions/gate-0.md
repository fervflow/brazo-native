# Gate 0 decisions

**Recorded:** 2026-12-15T17:09:47Z, updated 2026-12-17T15:48:27Z and 2026-12-20T17:45:00Z
**Owner decisions:** confirmed in conversation on 2026-12-15 and 2026-12-17.
**Status:** Gate 0 decisions are settled. Implementation plan:
[`../PLAN.md`](../PLAN.md). Nothing is implemented yet.

This file records decisions only. Evidence and sources live in the research
documents linked below.

## Confirmed by the owner

### D1 — Licence: GPL-3.0

Brazo Native is a new GPL-3.0 Android application. The existing MIT `brazo/`
Termux installer is a separate project and stays MIT.

Consequences:

- GPL-3.0 code from DroidDeck, WinNative, Piperella, Termux:Wayland and similar
  projects may be reused with copyright notices, licence text and corresponding
  source.
- Apache-2.0 (Cortex hook), MIT/BSD (Wayland, Aquamarine, Hyprland, wlroots,
  Mesa/Turnip) components remain compatible.
- Every distributed binary release needs a matching source tag/archive and a
  third-party notice inventory.

### D2 — Rootfs: pinned Ubuntu 26.04 LTS arm64

The Linux userland is a pinned Ubuntu 26.04 LTS arm64 image. Components are
built from checksum-pinned source when the archive version is unsuitable
(Hyprland, Aquamarine and matching Hypr libraries; possibly newer Sway/wlroots
if the fallback is used).

Consequences:

- The image manifest records exact package versions and the glibc/loader build
  IDs and hashes the hook may patch. Unknown builds fail closed.
- No in-place glibc or loader upgrades. Updates replace the whole image.
- Builds happen in a pinned arm64 container, not by mutating the live guest.

### D3 — Display architecture: app-hosted Wayland display server + nested WM + XWayland

The Android app owns the surface-facing Wayland server, input bridge, clipboard
and presentation. A nested Linux Wayland compositor inside the guest is the
window manager and launches XWayland for X11 applications.

Consequences:

- No Termux:X11, separate X server app, Gamescope or primary X11 window manager.
- The app advertises and checks the Wayland protocol versions the nested
  compositor binds (`wl_compositor` 6, `xdg_wm_base` 6, `wl_seat` 9, `wl_shm`,
  linux-dmabuf where used).
- The compositor runs without a DRM/KMS device; GPU access is through Android's
  KGSL/Turnip stack.
- The compositor choice is D7.

### D4 — No proot and no apt in v1

Normal applications and all system components run without proot. There is no
package manager inside the guest OS in v1.

Consequences:

- The fixed dev stack is baked into the signed image. Project dependencies are
  installed into the user's home with mise, npm/pnpm, pip and language tooling.
- Updates replace the versioned OS image; `home/` is kept separately.
- If package management is designed later, it must not reintroduce proot on the
  application hot path.

### D5 — Default browser: Firefox

Firefox is the fixed browser. Chrome and Helium are optional later additions.

Consequences:

- Ubuntu 26.04's `firefox` archive package is a snap transitional package, so
  the image installs Mozilla's arm64 `.deb` from Mozilla's APT repository (or an
  equivalent pinned official package).
- Playwright's Chromium is a development dependency, not the user browser.
- Chrome/Helium are fetched/installed only after the MVP, never baked into the
  redistributed image.

### D6 — Editors: Zed primary, VS Code optional, Neovim/LazyVim deferred

**Confirmed 2026-12-17.** This supersedes the earlier "VS Code primary + Neovim
in parallel" decision.

- **Zed** (official Linux arm64 build) is the single editor in the v1 fixed
  stack and the primary editor.
- **VS Code** is optional. It is not part of the base image or required for
  Gate 3. After the MVP, an optional verified installer can fetch the official
  arm64 build from Microsoft and apply the wrapper. If Zed fails Gate 3, VS Code
  is the fallback candidate only after owner review.
- **Neovim/LazyVim** is deferred and not included in v1. The research is kept
  for a later addition.

Zed-specific consequences recorded in the plan:

- Zed needs Vulkan 1.3 through Turnip/KGSL and the `org.freedesktop.portal.FileChooser`,
  `OpenURI` and `Secret` (or Secret Service) interfaces. The v1 image therefore
  includes a session D-Bus, a portal backend and a Secret Service provider, and
  Gate 2 must prove a Vulkan 1.3 Wayland client works before Zed integration.
- Zed's bwrap-based AI sandbox requires unprivileged user namespaces, which this
  runtime does not provide. Core editing must work without it; unsupported
  sandbox features are disabled/documented.
- Zed's official tarball is pinned and checksummed. It is installed into the
  image/home overlay or fetched through a verified step, with licence notices.

### D7 — Nested compositor: Hyprland, with Sway as gate fallback

**Confirmed 2026-12-17.** Hyprland 0.57.2 with Aquamarine 0.16.0 is the primary
nested compositor, built from pinned source with Android KGSL/SHM/touch
adaptations. Baseline config disables animations, blur and shadows.

- Sway is not installed in v1. It is the fallback candidate only if Hyprland
  fails the Gate 2 stability, idle-cost or latency criteria; using it requires a
  dedicated wlroots/KGSL nested-backend spike.
- Ubuntu 26.04's Hyprland 0.53.3 is too old and is not used. A pinned source
  build is part of the image pipeline.

Evidence and performance caveats:
[`../research/2026-12-15T171101Z-hyprland-vs-sway.md`](../research/2026-12-15T171101Z-hyprland-vs-sway.md).

### D8 — File manager: Luciole, with Nautilus as gate fallback

**Confirmed 2026-12-17.** Luciole v1.2.0 is the v1 file manager, pinned from the
Noctalia/NickH Ubuntu 26.04 arm64 package or a verified source build.

- If Luciole fails the Gate 3 stability, GPU or touch tests, Nautilus 50.2.2
  from the Ubuntu archive is the fallback.
- Folio is not in v1; it may be trialled after the MVP once an Ubuntu arm64 build
  and touch validation exist. Flea is not a v1 candidate.

Evidence, source-level touch findings and sandbox notes:
[`../research/2026-12-15T171157Z-wayland-file-managers.md`](../research/2026-12-15T171157Z-wayland-file-managers.md).

### D9 — Packaging and update model

**Confirmed 2026-12-17.** Small APK plus first-run download of a signed,
checksum-pinned Ubuntu image; versioned image directories; extraction into
staging; atomic switch after verification and startup self-test; previous-image
rollback; separate persistent home; free-space checks.

Refinements in the plan (not a change of model):

- local image import (`adb push` + file picker) for Gate 1/2 development and
  offline installs;
- manifest includes runtime ABI, hook ABI and allowed loader hashes, checked
  before switching;
- two-phase commit marker for interrupted updates;
- one previous image kept until a good start; reset-OS and erase-home are
  separate actions.

No better alternative was identified: baking the image into the APK makes every
app update huge, and runtime package installation contradicts D4.

Details: [`../PLAN.md`](../PLAN.md) §7.

### D10 — Adjacent fixed-stack choices

**Confirmed 2026-12-17 as part of the approved defaults.**

- Terminal: **Kitty** (native Wayland, IME, touch; required by the existing
  dotfiles contract).
- Launcher: **fuzzel** (Wayland-native; rofi is X11-only).
- Shell/dotfiles: zsh + bash bridge + `fervflow/dotfiles`, adapted where
  Brazo-owned files assume X11.
- XWayland enabled inside Hyprland for X11 applications.
- On-screen keyboard: **wvkbd** as the guest layer-shell keyboard using
  `zwp_virtual_keyboard_manager_v1` (with full/left/right/split and
  compact/normal/large layouts), toggled from the Android UI. It is not an
  Android/Gboard IME bridge and does not use text-input-v3/input-method; it
  provides Latin/international text entry, not predictive or CJK parity.
  **Updated 2026-12-20** after Gate 3 implementation.
- Dev toolchain: git, mise, Node LTS, Python, pnpm, Playwright Chromium,
  opencode, compilers.
- Session services without systemd: D-Bus session, portals, Secret Service,
  PulseAudio to host AAudio.

## Still open or deferred (not blocking WP0)

- **Gate 2 choices:** SHM copy vs dmabuf/Vulkan presentation path for the host;
  Hyprland patch delta we carry; exact Sway fallback plan if Gate 2 fails.
- **Gate 3 fallbacks:** Nautilus if Luciole fails; VS Code promotion if Zed
  fails; both require owner review.
- **Gate 4 optional additions:** VS Code installer, Chrome/Helium, Folio,
  Neovim/LazyVim, and whether any chooser or catalogue UI is ever justified.
- **Later features:** package management/overlay system, Android shared-storage
  access model, backup/export UX, release signing and distribution channel.
- **Distribution details:** whether Zed and other permissively licensed
  third-party binaries are baked or fetched on first run; resolve with licence
  review before release. VS Code is definitely not baked into the base image.
