# Gate 4.1 — Live display resolution and scale

**Written:** 2026-12-24T02:06:42Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, build `BP2A.250605.031.A3`, Adreno 810, wireless adb
`192.168.1.9:5555`.
**Branch:** `gate/4.1-display-mode` (squash-merged into `main`).
**APK:** `0.6.0-gate4.1`, versionCode 7.
**Image:** `gate4.1-20261224b` (`previous` on device after verification:
`gate4.1-20261224a`).

## 1. What changed

### 1.1 Floating menu DISPLAY section

- Added a **DISPLAY** section to the floating menu with:
  - **Resolution** (16:10 presets): `2560×1600`, `2240×1400`, `1920×1200`,
    `1600×1000`, `1280×800`, `960×600`.
  - **Scale** presets: `100%`, `125%`, `133%`, `160%`, `200%`.
- New `ic_display` and `ic_scale` vector icons, active-chip highlighting, and
  the selected values persisted in app preferences (`display_res_w`,
  `display_res_h`, `display_scale_pct`). Defaults remain native `2560×1600`
  at `100%`.
- The menu still fits directly on the 2560×1600 reference layout; resolution
  and scale changes keep the menu open so several presets can be tried in a
  row.

### 1.2 Live output resolution

- `MainActivity` tracks canonical landscape display resolution and scale,
  swaps output width/height for portrait orientation, and passes the effective
  size to `DisplayServer.nativeStart` / `nativeAttachSurface`.
- `DisplayServer.setOutputSize(w, h)` reuses the existing host Wayland
  `nativeResize` path so resolution changes propagate live to Hyprland without
  adding native C changes. `surfaceChanged` no longer changes the guest output
  on every Android surface callback; orientation changes are handled through
  `onConfigurationChanged` / `syncOutputSizeForOrientation`.
- `$BRAZO_HOST_RUN/display.conf` records `WIDTH`, `HEIGHT` and `SCALE` at
  session start and on every change.

### 1.3 Live scale and logical geometry

- `image/gate4/overlay/etc/brazo/hypr/hyprland.lua` reads `SCALE` from
  `$BRAZO_HOST_RUN/display.conf` and passes it to `hl.monitor`.
- New `/usr/local/bin/brazo-display-apply` runs `hyprctl reload` for the active
  session; changing scale invokes it and waits for wvkbd geometry to reflow.
- Guest logical output size is `output / scale`. Scale presets are chosen as
  clean divisors for Hyprland 0.57's integer-logical-size check
  (`133%` is `4/3`); all six resolution presets work with all five scales.
- Touch coordinates are scaled from Android SurfaceView pixels to guest output
  pixels; overlay keyboard-handle mapping converts guest logical geometry to
  Android pixels; floating keyboard drag and persistence operate in logical
  output coordinates.
- `wvkbd` Gate 4 patch updated to revision 4
  (`db9b1daa6e93914432861b48e665d23019e36bff2030f0ab6673ebd2fe04b023`):
  - derives logical output width/height from the output's effective
    fractional/integer scale;
  - re-applies layer geometry when the preferred fractional scale changes;
  - clamps floating keyboard coordinates against the current logical output
    size in both layout and configure paths.
- Fixed a related control bug found during Gate 4.1 validation: enabling or
  reconfiguring the keyboard while docked now also loads reported `osk.geom`
  into the overlay (previously only floating mode waited for geometry), so
  the docked close pill appears immediately at every resolution/scale.
- Guest `keyboard-shortcuts.md` documents the DISPLAY controls and presets.

## 2. Build outputs and pins

| Item | Value |
|---|---|
| Image ID | `gate4.1-20261224b` |
| Manifest build date | `2026-12-24T01:49:45Z` |
| Archive | `out/gate4/gate4-rootfs.tar.gz`, 1,506,219,126 bytes, SHA-256 `37770975a3dd187922b04e24cec291a45107dc3cc0ae9b4b6b5d0bbcdffa1089` |
| Manifest SHA-256 | `cdb7ba5c02aeb8c8154a8b40fa47cd001b6982922790492d8fa5310e36bfd655` (Ed25519 signed; sig starts `258b2529…`) |
| Rootfs files | 32,505 entries, list SHA-256 `b4330f2c967227195c323faf7022fbb65342ddc989212984e17834a84cacab97` |
| Min app version | `0.6.0-gate4.1` |
| wvkbd binary | SHA-256 `a5b5f53b70a4182968765a6389543258152acafa7cdc8e626eeb032b7ffd33cd` |
| wvkbd Gate 4 patch | SHA-256 `db9b1daa6e93914432861b48e665d23019e36bff2030f0ab6673ebd2fe04b023` |
| APK | `0.6.0-gate4.1`, versionCode 7, SHA-256 `4768fc9cd778a78b369812f686dba1916f17c0f5b99cabe2140b569a38c8b531` |

Manifest `gate41.display_mode` records the resolution and scale preset lists;
source pins/notices are in `image/gate4/sources.json` and `out/gate4/manifest.json`.

## 3. Verification

- **Gate 4.1 display functional:** **22/22 PASS**
  (`research/2026-12-24-gate41-evidence/functional/`), covering:
  default native 2560×1600 @ 100%; DISPLAY menu labels and 6× 16:10 ratio
  validation; live resolution change to 1920×1200; menu staying open across
  change; docked keyboard geometry at 1920×1200; docked close pill mapping;
  scaled touch typing; live 125% scale at 1920×1200 (logical 1536×960);
  scale ladder 125/133/160/200/100% on native resolution; all six resolution
  presets at 125%; combined 1920×1200 @ 133% (logical 1440×900); floating
  keyboard logical geometry; floating handle mapping and drag persistence;
  scaled floating-key touch typing into Kitty; persistence across clean stop
  and force-stop relaunch at 1600×1000 @ 125%; restored wvkbd geometry; clean
  reset to 2560×1600 @ 100%.
- **Gate 4 regression:** **31/31 PASS**
  (`research/2026-12-24-gate41-evidence/gate4-regression/`, run with
  `EXPECT_APK_VERSION=0.6.0-gate4.1`):
  floating shell, extra-keys, docked/floating/split keyboard, sticky Super +
  fuzzel, disabled-config hint, output card, dock snap, Stop/Start and
  rollback with persistent home preserved.
- **Gate 3 regression:** **30/30 PASS**
  (`research/2026-12-24-gate41-evidence/gate3-regression/`):
  native userland/toolchain, dotfiles/Starship, audio, Zed, Firefox, Luciole,
  portals/Screenshot/ScreenCast interface, Playwright, clipboard, persistent
  home and no-proot check.
- **ScreenCast probe:** **1/1 PASS**
  (`research/2026-12-24-gate41-evidence/screencast/`), 2560×1600 PipeWire
  stream handshake.
- **Manual orientation-swap check**
  (`research/2026-12-24-gate41-evidence/rotation/`): at 1600×1000 @ 125%,
  rotating to portrait produced a 1000×1600 output at scale 1.25 with logical
  800×1280 and wvkbd 800×250 at y=1030; rotating back and resetting via the
  menu restored 2560×1600 @ 100% with wvkbd 2560×250 at y=1350.
- Test harness: added `tools/device-gate41-display.sh`; parameterized
  `tools/device-gate4-functional.sh` with `EXPECT_APK_VERSION` (default kept
  at `0.5.1-gate4`).

## 4. Notes / limitations

- Resolution presets are the fixed 16:10 family chosen for the tablet panel;
  scale presets are limited to values that give Hyprland 0.57 clean integer
  logical sizes for all presets (`150%` and `175%` would produce fractional
  logical dimensions on 2560×1600, so `133%` (4/3) and `160%` are used).
- Scale changes require a running guest session and reload Hyprland via
  `brazo-display-apply`; resolution changes reuse the host output-resize path
  live. Display settings persist in app preferences and are restored on the
  next session start.
- Rotation swaps the effective output width/height while display preferences
  remain canonical landscape; Android touch/overlay mapping is recomputed on
  configuration changes.
- Optional apps (VS Code, Chrome/Helium, Folio, Neovim) remain deferred; Gate
  4.1 did not change the Gate 3/Gate 4 fixed app stack.
