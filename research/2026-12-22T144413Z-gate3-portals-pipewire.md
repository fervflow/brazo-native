# Gate 3 follow-up — PipeWire and xdg-desktop-portal-hyprland (Screenshot/ScreenCast)

**Written:** 2026-12-22T14:44:13Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, build `BP2A.250605.031.A3`, Adreno 810, wireless adb
`192.168.1.9:5555`.
**Branch:** `feat/gate3-portals-pipewire` (squash-merged into `main`).
**Scope:** intermediate work between Gate 3 and Gate 4: portal stack for
Screenshot/ScreenCast and dotfiles dependency declarations. RealtimeKit is
intentionally left out for now.

## 1. What changed

### 1.1 Dotfiles dependency declaration

- `fervflow/dotfiles` commit `92741106d7143878fe17fbacbedef736fd6c1bd0`
  (pushed to `master`): the `zsh` module now declares `eza` and `zoxide` in
  `MODULE_REQUIRES` and in the Arch/Debian/Fedora package lists. A normal
  `./dotfiles apply` now offers to install missing `eza`/`zoxide` through the
  distro package manager; with `DOTFILES_SKIP_DEPS=1` a missing command fails
  loudly instead of silently omitting the personal aliases. README updated;
  tests **93 passed, 0 failed**.
- `brazo-dotfiles` and `image/gate3/sources.json` pin updated to
  `9274110…`. Image `gate3-20261222a` already carries `rust-eza` 0.23.4 and
  `rust-zoxide` 0.9.8 from `gate3-20261220c`, so the new requirements are met.

### 1.2 PipeWire + xdg-desktop-portal-hyprland for the Hyprland portal

- Added from the pinned Ubuntu 26.04 snapshot: `pipewire`
  1.6.2-1ubuntu1.3, `wireplumber` 0.5.13-1ubuntu1.1, `grim`
  1.4.0+ds-2build3, `slurp` 1.6.0-1 and runtime libraries (`libpipewire`,
  `libsdbus-c++2`, `libiniparser4`, …). `grim`/`slurp` back the Screenshot
  implementation in xdg-desktop-portal-hyprland.
- `brazo-session` starts `pipewire` and `wireplumber` inside the session D-Bus
  before Hyprland (no systemd), waits for the PipeWire socket and logs the
  pids. PulseAudio remains the audio path to the Android AAudio bridge
  (`pipewire-pulse` is not installed). `brazo-session-stop` cleans up
  `pipewire`, `wireplumber`, `xdg-desktop-portal-hyprland` and
  `hyprland-share-picker`.
- Built **xdg-desktop-portal-hyprland 1.5.0** (commit
  `d1467fea8d1895cb7835829c2fbb271a0d37760a`) with **hyprtoolkit 0.7.0**
  (tag `v0.7.0`) in a dedicated arm64 `xdph-builder` Docker stage, matching the
  image's Hyprland 0.57.2 / hyprutils 0.14.4 / hyprgraphics 0.7.0 /
  hyprland-protocols 0.8.0 stack. Gate 2 development files are staged from the
  existing sysroot/stage. Installed: `/usr/libexec/xdg-desktop-portal-hyprland`,
  `/usr/bin/hyprland-share-picker`, the D-Bus activation service
  `org.freedesktop.impl.portal.desktop.hyprland.service`,
  `/usr/share/xdg-desktop-portal/portals/hyprland.portal` and
  `libhyprtoolkit.so.7`.
- `etc/xdg/xdg-desktop-portal/hyprland-portals.conf` now selects the hyprland
  backend for `ScreenCast` and `Screenshot`; GTK remains the backend for
  `FileChooser` and `OpenURI`.
- Pins, SHA-256 checksums, BSD-3-Clause licences
  (`hyprtoolkit-LICENSE`, `xdg-desktop-portal-hyprland-LICENSE`), notices and
  manifest fields (`gate3.xdg_desktop_portal_hyprland`, `gate3.hyprtoolkit`)
  added. The sandbox options research note is
  [`2026-12-22T133409Z-sandbox-options-shizuku-avf.md`](2026-12-22T133409Z-sandbox-options-shizuku-avf.md).

**Not included:** RealtimeKit (optional realtime scheduling), Document portal
FUSE (still blocked by Android app `/dev/fuse`/mount restrictions), and the
sandbox work accepted as disabled for now.

## 2. Build outputs and pins

| Item | Value |
|---|---|
| Image ID | `gate3-20261222a` |
| Manifest build date | `2026-12-22T14:34:10Z` |
| Archive | `out/gate3/gate3-rootfs.tar.gz`, 1,506,242,203 bytes, SHA-256 `90b0af8ac224d9b0dbd539646e8961ad34e5f8af610a4f2f41e30f0a682b2957` |
| Manifest SHA-256 | `ed1a543fe048ca09619c4879ab1a130aebb989b0b8623de93153f5984613dce4` (Ed25519 signed) |
| Rootfs files | 32,502 entries, list SHA-256 `31c35e9be792f384e52c849579f8b54aca6137a1d88f418cbb5f761dbc972494` |
| Hook | unchanged SHA-256 `af831db06ec6d666405cf3f83f719b1b5ac6a99ffc431f421192dd5d0473acc2`, size 369,760 |
| xdg-desktop-portal-hyprland | 1.5.0, tarball SHA-256 `7ef6fc31785a6794954051e30fe11c0867cb9b216c15a1beac9d0a33bccb87f1` |
| hyprtoolkit | 0.7.0, tarball SHA-256 `7dc82a531537fd068f51110fa49c4cab01f3419d9e2cb8c2c2f2e8c49e26bcde` |
| PipeWire stack | pipewire 1.6.2-1ubuntu1.3, wireplumber 0.5.13-1ubuntu1.1, grim 1.4.0+ds-2build3, slurp 1.6.0-1 |
| Dotfiles pin | `92741106d7143878fe17fbacbedef736fd6c1bd0` |
| APK | unchanged `0.4.0-gate3` |

## 3. Verification

- **Functional suite:** **31/31 PASS** on the tablet
  (`research/2026-12-22-gate3-portals-evidence/functional/functional-summary.txt`).
  The new check verifies:
  - PipeWire socket `/tmp/brazo-run/pipewire-0` exists;
  - `org.freedesktop.impl.portal.desktop.hyprland` exposes
    `org.freedesktop.impl.portal.Screenshot` and
    `org.freedesktop.impl.portal.ScreenCast`;
  - a Screenshot call through `org.freedesktop.portal.Desktop` succeeds and
    produces `/tmp/brazo-run/hypr/xdph_screenshot_*.png` (captured via
    `grim` inside the nested Hyprland session). The first interactive request
    by a new user/home shows xdg-desktop-portal's "Allow Apps to Take
    Screenshots?" permission dialog (GTK Access backend); after Allow the
    decision is stored in `~/.local/share/flatpak/db/screenshot`. The
    automated check pre-grants the `screenshot` permission via
    `org.freedesktop.impl.portal.PermissionStore` so it is deterministic;
    clicking Allow in the dialog was verified on the tablet.
  The existing dotfiles check now applies the new pinned commit and passes with
  the required `eza`/`zoxide` present. ScreenCast interface and PipeWire are
  verified present; a full interactive ScreenCast stream handshake is not
  automated in the suite (a Gate 4 follow-up if required).
- **Update/rollback suite:** **10/10 PASS**
  (`update/update-summary.txt`), active `gate3-20261222a`, previous
  `gate2-20261217`.
- **Host:** `fervflow/dotfiles` tests **93 passed, 0 failed**; image build
  completed with the pinned arm64 builder stage.
- Device after tests: active `gate3-20261222a`, previous `gate2-20261217`.

## 4. Remaining limitations

- **RealtimeKit:** still absent (intentionally; PipeWire/WirePlumber run
  without RT scheduling; optional for later).
- **Document portal FUSE:** still unavailable in the unrooted Android app
  sandbox (`/dev/fuse`, mounts, namespaces); FileChooser/OpenURI and the new
  Screenshot/ScreenCast backends work without it.
- **Sandboxes:** Zed bwrap and Firefox namespace sandbox remain disabled;
  `shizuku`/fake-root/AVF options are analysed in the dated research note
  above. Firefox's seccomp-only reduced sandbox remains a separate experiment.
- Other Gate 3 limits unchanged.
