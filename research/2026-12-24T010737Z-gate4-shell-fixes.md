# Gate 4 shell fixes — sticky modifiers, controls and keyboard polish

**Written:** 2026-12-24T01:07:37Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, build `BP2A.250605.031.A3`, Adreno 810, wireless adb
`192.168.1.9:5555`.
**Branch:** `fix/gate4-shell-controls` (squash-merged into `main`).
**APK:** `0.5.1-gate4`, versionCode 6.
**Image:** `gate4-20261223c` (`previous` on device after verification:
`gate4-20261223b`).

## 1. What changed

### 1.1 Sticky modifiers with the on-screen keyboard

- Root cause of the reported “sticky Super + floating keyboard letter does
  nothing”: Hyprland’s `SUPER + mouse:272` / `SUPER + mouse:273` window
  move/resize mouse binds consumed pointer taps while Super was held (sticky
  Super sent as a held host-keyboard key), and wvkbd is a separate virtual
  keyboard whose modifier state was not carrying the Android sticky keys.
- Fixes:
  - **wvkbd** now accepts `mods <mask>` on its control FIFO and merges the
    external sticky modifier mask with its own modifier state for virtual
    keyboard key/modifier events (`keyboard.h` `external_mods`,
    `kbd_set_external_mods`). The app sends the current sticky mask on every
    sticky toggle and after keyboard show/config restart.
  - **Hyprland config:** window drag/resize bindings moved from
    `SUPER + mouse:272/273` to `SUPER + SHIFT + mouse:272/273` so a sticky
    Super alone no longer swallows taps on floating keyboard keys or app
    surfaces. Window move/resize still work with Super+Shift+left/right drag.
  - Verified: sticky **Super** (keys panel) + **R** on the floating wvkbd
    opens **fuzzel** (`hyprctl layers` `namespace: launcher`); hardware keys
    still work; no stuck pointer/drag state.

### 1.2 Close buttons, handle placement and keyboard geometry

- **Extra-keys panel:** new close (X) button beside the move handle; header
  row with handle, X and `EXTRA KEYS` label; close calls `setKeysVisible(false)`.
- **On-screen keyboard:** the overlay handle bar now has the move (cross)
  button and a close (X) button side by side. The bar is positioned **fully
  above the keyboard top edge** (previously its lower half overlapped keys).
  Docked keyboards show the X-only close pill at their top-right; floating
  keyboards show move + close centred above the top edge.
- wvkbd now reports accurate `x/y` geometry for docked layouts too (including
  one-hand left/right and floating), so the docked close pill and hit areas
  track the real surface position.
- New close buttons and existing controls are excluded from Android system
  gesture areas.

### 1.3 Split gap slider and larger default gap

- Default split gap doubled from **16 % to 32 %**; one-hand widths remain
  32 %. The split gap is persisted in `osk.conf` (`SPLIT_GAP`) and prefs.
- wvkbd accepts a live `gap <percent>` control FIFO command; it reflows the
  split layout without restarting the process (`kbd_relayout`).
- The floating menu shows a **Split gap** slider (8–48 %, current value) when
  **Split** is selected. Dragging updates the gap live through the FIFO and
  writes `SPLIT_GAP` on release. Verified: dragging 32 % → 20 % kept the same
  wvkbd PID and updated `osk.conf` (`SPLIT_GAP=20`).

### 1.4 Floating extra-keys panel redesign

- Replaced the single horizontal strip with a compact translucent floating
  grid:
  - row 1: sticky Ctrl / Alt / Shift / Super;
  - row 2: Esc / Tab / Bksp / Enter;
  - row 3: ← / ↑ / ↓ / →;
  - row 4: Home / End / PgUp / PgDn;
  - row 5: wide Del + F11 + OSK.
- Panel and keys are more transparent (panel 60 %, keys ~62 %, active sticky
  accent), with handle + close header; drag position persists.

### 1.5 Floating menu icons, disabled keyboard controls and hint toast

- Added vector icons for all quick actions, keyboard layout/height/placement
  chips and image/session action rows (play/stop, keyboard, keys, layout
  icons, height bars, docked/floating, import, download, rollback, storage,
  logs, erase, split-gap icon, close icon).
- While the keyboard is disabled (hidden or no running session), the
  keyboard layout/height/placement chips and split slider are dimmed and do
  not change settings. Tapping them (or the disabled slider row) shows a
  transient animated hint toast in the app overlay and logs
  `hint: Enable the keyboard to change these settings.` (or the
  start-session variant). Keyboard/Start/Keys and image actions stay enabled.
- Output card close button uses an icon with `content-desc="Close output"`;
  menu close uses `Close menu`; keyboard closes use `Close keyboard`; extra
  keys close uses `Close extra keys`; keyboard move uses
  `Move floating keyboard`.

### 1.6 Documentation and tests

- `image/gate4/overlay/etc/brazo/hypr/hyprland.lua` override (Super+Shift
  window drag/resize), updated guest `keyboard-shortcuts.md` in the image.
- Updated `tools/device-gate4-functional.sh` to verify the new features
  (31/31 PASS) and kept the Gate 3 regression harness green (30/30 PASS).

## 2. Build outputs and pins

| Item | Value |
|---|---|
| Image ID | `gate4-20261223c` |
| Manifest build date | `2026-12-24T00:56:41Z` |
| Archive | `out/gate4/gate4-rootfs.tar.gz`, 1,506,246,567 bytes, SHA-256 `c1251c513e9827cbfbd32a73d9fde3b16952dd38851f6eaa6aee2b31e3b04d46` |
| Manifest SHA-256 | `07798dcf0c73310a62fefccf4aa559d043e72c5d49f8e20f58c10e83b1e7946c` (Ed25519 signed; sig `e729d8c5…`) |
| Rootfs files | 32,504 entries, list SHA-256 `a91848570ac4b93ea8266d37475304b8e37a4e54e33a47a1c514a4b34790c36e` |
| wvkbd binary | SHA-256 `4a8571955406a065a29360bfa3cdfc98e4b394e9b1adad75bff5e4963e7bbb5c` |
| wvkbd Gate 4 patch | SHA-256 `cf58ddaa31f1f5436ab8e59ab5b0c9db9a4de3754a0a56a7de48f653f0505499` |
| APK | `0.5.1-gate4`, versionCode 6, SHA-256 `087b905ad28fc5a8981f4a8cd6530d3431cb6e1505b4a49ac4346dd01ff00a39` |

Source pins/notices: `image/gate4/sources.json`, `out/gate4/manifest.json`.

## 3. Verification

- **Gate 4 fixes functional:** **31/31 PASS**
  (`research/2026-12-23-gate4-evidence/functional-fixes/`):
  full-screen surface; floating menu with status/actions; extra-keys grid,
  handle drag, close button; docked full/left/right/split geometry; 32 %
  default split gap; live split-gap slider (same PID, gap 32→20); compact
  height; floating keyboard geometry/flags (`--alpha 180`), no reserved
  desktop space, move+close handle above top edge, handle drag, key typing;
  sticky Super + floating wvkbd R launches fuzzel; Docked switch, keyboard
  close button, disabled keyboard config hint toast; output card close; dock
  drag/snap; menu Stop/Start; rollback to previous image and back with home
  marker preserved.
- **Gate 3 regression:** **30/30 PASS**
  (`research/2026-12-23-gate4-evidence/gate3-regression-fixes/`).
- ScreenCast probe unchanged from Gate 4 (`1/1 PASS` in the prior evidence on
  the same portal stack).

## 4. Notes / limitations

- Sticky modifier keys are still held on the host keyboard while active;
  because mouse window bindings now require Super+Shift, sticky Super no
  longer blocks on-screen keyboard taps. Touch window drag/resize now needs
  sticky Super+Shift (plus left/right long press) instead of Super alone.
- The split gap slider is live only while the keyboard is enabled and Split
  is selected; changes persist for later sessions.
- Optional apps (VS Code, Chrome/Helium, Folio, Neovim) remain deferred.
