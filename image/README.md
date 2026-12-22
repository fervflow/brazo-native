# Ubuntu image build

Gate 1 image implemented (2026-12-17):

- `Dockerfile` — pinned `ubuntu:26.04@sha256:a8417def…` arm64 builder +
  rootfs stages.
- `build-image.sh` — builds the snapshot-pinned (20261217T000000Z) Gate 1 rootfs,
  rewrites absolute symlinks, dereferences hard links, writes `files.sha256`,
  packs `out/gate1/rootfs-gate1.tar.gz`, generates and Ed25519-signs
  `out/gate1/manifest.json` with a gitignored dev key.
- `patch_loader_guard.py` + `allowed-loaders.json` — strict build-ID/SHA-256
  allowlist for glibc 2.43-2ubuntu2.8 loader/libc, fail-closed.
- `make-metadata.py`, `setup-rootfs.sh` — package/loader/hook metadata and
  minimal guest users/files.

See `research/2026-12-17T172936Z-gate1-report.md`. The Windows/NTFS workspace staging
happens under `/tmp/opencode` because dpkg filenames contain `:`.

Gate 2 lives in `image/gate2/` (Hyprland/Aquamarine/Mesa Android graphics stack,
Vulkan Turnip/KGSL, Wayland/XWayland runtime). Gate 3 lives in `image/gate3/`:

- `Dockerfile` + `build-image.sh` — pinned Ubuntu 26.04 snapshot plus the Gate 2
  graphics runtime, Zed 1.33.0, Firefox 162.0.1 (Mozilla arm64 `.deb`), Luciole
  1.2.0, fonts (Noctalia Tabler + JetBrainsMono Nerd Font 3.5.1), Node 26.15.1,
  mise 2026.12.14, pnpm, opencode, Playwright 1.66.1 + Chromium, PulseAudio,
  D-Bus/portals/keyring, Starship 1.28.1, eza, zoxide, PipeWire 1.6.2 +
  WirePlumber 0.5.13, grim/slurp, xdg-desktop-portal-hyprland 1.5.0 + hyprtoolkit
  0.7.0 (built in an arm64 builder stage from pinned sources for Hyprland
  0.57.2) and the patched wvkbd 0.15 build.
- `overlay/` — session bootstrap (`brazo-session`, `brazo-session-stop`,
  `brazo-session-sync-env`), clipboard bridge, `brazo-osk-toggle` /
  `brazo-osk-config`, `brazo-dotfiles` (external `fervflow/dotfiles` pinned
  clone; runs `./dotfiles` directly in the persistent home), `brazo-help`
  (prints the keyboard/touch shortcuts), platform Kitty palette, Firefox/Zed
  wrappers, Hyprland config, and
  `usr/share/doc/brazo-native/keyboard-shortcuts.md`.
- `sources.json` / `patches/wvkbd-tablet-layouts.patch` — pinned URLs, SHA-256
  checksums and patch provenance. Gate 3 produces `out/gate3/gate3-rootfs.tar.gz`
  and signed `manifest.json`; verification evidence is in
  `research/2026-12-20T174500Z-gate3-report.md` and
  `research/2026-12-20-gate3-evidence/` (follow-ups: image `gate3-20261220b`
  Starship prompt, direct home exec and hook ENOEXEC fallback; image
  `gate3-20261220c` adds eza/zoxide and the keyboard shortcut help; image
  `gate3-20261222a` adds PipeWire/WirePlumber and xdg-desktop-portal-hyprland
  with the hyprland portal config for Screenshot/ScreenCast; see the dated
  follow-up notes under `research/`, in particular
  [`2026-12-22T144413Z-gate3-portals-pipewire.md`](../research/2026-12-22T144413Z-gate3-portals-pipewire.md)).
