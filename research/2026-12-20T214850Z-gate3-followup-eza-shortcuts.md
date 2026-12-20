# Gate 3 follow-up — eza/zoxide and keyboard shortcut help

**Written:** 2026-12-20T21:48:50Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, build `BP2A.250605.031.A3`, Adreno 810, wireless adb
`192.168.1.9:5555`.
**Branch:** `fix/gate3-eza-shortcuts` (squash-merged into `main`).
**Scope:** fix the shell aliases and document guest keyboard shortcuts after
image `gate3-20261220b`. No Gate 4 work.

## 1. Aliases were disabled because `eza` was not installed

Antidote itself was working. With image `gate3-20261220b`, an interactive zsh
reported:

- `fzf-tab-complete: function`, `_zsh_autosuggest_start: function`
- `gst: alias` (ohmyzsh git plugin), `extract: function`
- `~/.cache/antidote` populated with the pinned plugins

The root cause was a missing command, not the plugin manager.
`payload/zsh/home/.config/zsh/conf.d/50-aliases.zsh` only defines
`l`, `ls`, `ll`, `lt` and `l.` when `command -v eza` succeeds, so with no
`eza` binary none of those aliases existed (and the eza fzf-tab preview fell
back to `ls`). `zoxide` was also absent, so the `z`/`zd`/`cd` helper in
`50-aliases.zsh` and `zoxide init zsh` in `70-tools.zsh` were inactive.

**Fix:** image `gate3-20261220c` installs from the pinned Ubuntu 26.04
snapshot:

- `rust-eza` 0.23.4-1ubuntu1 → `/usr/bin/eza`
- `rust-zoxide` 0.9.8-1 → `/usr/bin/zoxide`

No dotfiles alias changes were needed; the personal aliases become active as
soon as the commands exist on `PATH`.

Functional checks now assert `alias ll` expands to `eza -alh …`,
`command -v eza` = `/usr/bin/eza`, `command -v zoxide` = `/usr/bin/zoxide`,
and that the Antidote plugin symbols (`gst`, `extract`, `fzf-tab-complete`,
`_zsh_autosuggest_start`) are loaded in an interactive `zsh -ic`.

## 2. Keyboard and touch shortcuts documented

The Hyprland bindings live in `/etc/brazo/hypr/hyprland.lua`. They were not
summarised in the repo before; the new sources are:

- `image/gate3/overlay/usr/share/doc/brazo-native/keyboard-shortcuts.md`
  (copied into the image at `/usr/share/doc/brazo-native/keyboard-shortcuts.md`)
- `image/gate3/overlay/usr/local/bin/brazo-help`: prints that sheet inside the
  guest terminal
- a "Guest keyboard shortcuts" section in the root `README.md`

Opening an app without a hardware keyboard:

1. Tap **Keys** in the Android top bar to show the extra-keys bar (sticky
   **Ctrl**, **Alt**, **Shift**, **Super** and Esc/Tab/arrows/etc.).
2. Tap sticky **Super**, then tap **R**: fuzzel (the app launcher) opens. Type
   the app name (`kitty`, `firefox`, `luciole`, `zed`, …) and press Enter.
3. Tap **Keyboard** in the top bar (or **OSK** in the extra-keys bar) for the
   guest wvkbd keyboard; long-press **Keyboard** for layout/height options.

Hardware shortcuts (Super = Windows/Command/Meta):

| Shortcut | Action |
|---|---|
| `Super + R` | fuzzel app launcher |
| `Super + Return` | Kitty terminal |
| `Super + B` | Firefox |
| `Super + E` | Luciole file manager |
| `Super + Z` | Zed editor |
| `Super + Q` | close focused window |
| `Super + V` | toggle floating |
| `Super + arrows` | focus window in a direction |
| `Super + 1…0` | switch workspace |
| `Super + Shift + 1…0` | move window to workspace |
| `Super + mouse wheel` | previous/next workspace |
| `Super + left/right-drag` | move / resize window |
| `Super + Shift + M` | exit the guest Hyprland session |

Inside the guest terminal, `brazo-help` prints the sheet and `hyprctl binds`
shows the live binding list. No Android app code changed; the top-bar **Keys**
and **Keyboard** buttons already existed and are now documented in the same
place.

## 3. Build outputs and pins

| Item | Value |
|---|---|
| Image ID | `gate3-20261220c` |
| Manifest build date | `2026-12-20T21:42:09Z` |
| Archive | `out/gate3/gate3-rootfs.tar.gz`, 1,499,938,433 bytes, SHA-256 `57f9f880d1b8b057db805b0376aa289945d86190cbc3c431e61a3e57a85d834d` |
| Manifest SHA-256 | `2b73507ecd079b1f2118fea5847d724ec1612753f63ca851ddf9b6c6a6b0b0af` (Ed25519 signed) |
| Rootfs files | 32,142 entries, list SHA-256 `73c38b14d91051d3fae9689554dbca18dd2fbc273dd65d17d39f9e46bd1333f8` |
| Hook | SHA-256 `af831db06ec6d666405cf3f83f719b1b5ac6a99ffc431f421192dd5d0473acc2`, size 369,760 (unchanged) |
| Starship | 1.28.1 (unchanged) |
| eza / zoxide | 0.23.4-1ubuntu1 / 0.9.8-1 |
| Dotfiles pin | `aae7af2c1d3d0efb9e8b0f4b7e8b9c4ce762f9ae` (unchanged) |
| APK | unchanged `0.4.0-gate3` |

## 4. Verification

- **Functional suite:** **30/30 PASS**
  (`research/2026-12-20-gate3-followup-eza-evidence/functional/functional-summary.txt`).
  New/changed checks include the eza/zoxide paths, `alias ll`, Antidote plugin
  symbols, `brazo-help`, and the existing Starship/dotfiles/direct-exec checks.
- **Update/rollback suite:** **10/10 PASS**
  (`research/2026-12-20-gate3-followup-eza-evidence/update/update-summary.txt`),
  run with active `gate3-20261220c` / previous `gate2-20261217`.
- **Device after tests:** active image `gate3-20261220c`, previous
  `gate2-20261217`, session restarted cleanly on the new image.
- Remaining limits from the Gate 3 report and the
  [previous follow-up](2026-12-20T211353Z-gate3-followup-starship-direct-exec.md)
  are unchanged (no user namespaces/sandboxes, Document portal FUSE, etc.).
