# Wayland file managers for Brazo Native

**Checked:** 2026-12-15T17:11:57Z
**Question:** which single file manager fits a Wayland-native, keyboard-first,
touch-second development desktop, without hidden dependencies on proot, systemd,
Flatpak or user namespaces?
**Verdict:** **Luciole v1.2.0** is the best Gate 3 candidate, with **Nautilus**
from the Ubuntu archive as the mature fallback. **Folio** is worth a Gate 4 trial
if its Ubuntu build and touch behaviour validate. **Flea** is fast and
keyboard-friendly, but its sandboxed previews and incomplete touch support make
it a poor v1 default.

## 1. Evaluation criteria

1. Native Wayland client (XWayland fallback is acceptable only if the app is
   clearly better; not needed here).
2. Keyboard-first operation with discoverable shortcuts, and touch usable as a
   secondary pointer for taps, double-taps and scrolling.
3. No required user namespaces, bubblewrap, systemd service, Flatpak runtime or
   GVfs daemon for basic local browsing.
4. Available for Ubuntu 26.04 arm64 as a pinned package, or realistically
   buildable from pinned source for the image.
5. Active maintenance and a clear licence (all candidates below are MIT).
6. No background home-directory crawler that competes with builds and agents.

## 2. What the source actually says about touch

Marketing pages rarely separate "keyboard-first" from "touch-friendly". The
following comes from reading the candidate source and issue trackers on
2026-12-15, not from touchscreen measurements on the Redmi.

### Luciole

- `lib/wayland/wayland_seat.*` binds `wl_touch` and translates a single active
  touch into pointer enter, left-button down, motion and button up. Additional
  simultaneous touches are ignored while one is active.
- `lib/render/scene/input_area.*` has an explicit touch-drag-to-scroll target
  (`TouchScrollAxis`), so a finger drag scrolls a marked viewport instead of
  only clicking.
- The result is solid **single-finger touch emulation**: tap/select, activate by
  tap, drag and scroll. No multi-touch pinch, two-finger gesture or long-press
  handler was found in the touch path. Zoom is keyboard-driven by default.
- Touchpad and wheel scrolling have their own code; the docs emphasise
  keyboard shortcuts (`Ctrl+L`, `Ctrl+F`, `F1` shortcut overlay, `F2`, `F3`
  split view, `Ctrl+1/2/3` views, `F8` preview, `Ctrl+Z` undo).

### Folio ("Files", `omacom/folio`)

- Folio is C++ and Qt Quick. Touch input is therefore Qt's, not a bespoke
  `wl_touch` binding. The QML uses `TapHandler` and `DragHandler` throughout the
  sidebar, rows, tiles and column views; `WheelHandler` and
  `kineticscroll.*` add wheel/touchpad scrolling, with recent fixes for
  high-resolution wheels and `ScrollEnd`.
- The issue tracker contains touchpad/scroll fixes, but no touchscreen-specific
  guide, test suite or release note was found. Touch is likely functional at
  the Qt Quick level (tap, press-drag, flick where the Flickables participate),
  but it is unverified and not designed or tested as a touchscreen feature.
- It is explicitly keyboard-first: single-key navigation, `Space` preview,
  type-to-filter, `/` search, `?` shortcut overlay, three views, split view.

### Flea

- Flea uses a Rust GPUI fork. In 0.4.3 it fixed
  [issue #479](https://github.com/thisisgm/flea/issues/479): its Wayland client
  never bound `wl_touch`, so a finger did nothing at all. The 0.4.3 release adds
  single-finger tap, double-tap and one-finger scrolling in List, Grid and
  preview. It explicitly leaves **finger drag, long-press and pinch** for later.
- Flea's Quick Look / image preview path uses a sandboxed worker (`--preview-worker`)
  built on bubblewrap and Landlock. In the source, if the sandbox cannot start,
  pictures are not decoded for the session. On a runtime with no user
  namespaces, that sandbox has to be disabled, replaced or accepted as broken.
  This is the same class of dependency as Flatpak/glycin that the v1 plan avoids.

## 3. Candidates compared

| | **Luciole** | **Folio** | **Flea** | **Nautilus** |
|---|---|---|---|---|
| Checked version | v1.2.0, 2026-12-14 | v0.8.7, 2026-12-09 | v0.4.3, 2026-11-14 | 50.2.2 in Ubuntu 26.04 archive |
| Licence | MIT | MIT | MIT | GPL-3.0-or-later |
| Toolkit / rendering | C++23, own Wayland client and UI, OpenGL ES, no GTK/Qt | C++ / Qt Quick (Qt 6) | Rust, GPUI fork, GPU-rendered | GTK 4 / libadwaita |
| Wayland | Native only | Wayland preferred; Qt handles X11 fallback | Wayland and X11 | Native Wayland |
| Views / windows | Grid, list, Miller columns; tabs, split view, new windows | Grid, tree-style list, columns; split view, new windows | List, columns, grid, dual pane; tabs | Grid and list; tabs |
| Preview | Images, video, PDF, text, metadata; built-in providers | `Space` full-size preview window: images, video, audio, PDF, text, Markdown, archives | `Space` Quick Look: images, PDFs, text, media, archives, 3D | `Space`/Sushi, image/media/PDF preview (preview can be slower) |
| Keyboard | Very complete default table, every command rebindable in TOML | Very complete, single-key navigation, `?` overlay | Very complete, Vim/Mac/Windows presets, `?` overlay | Good standard shortcuts, less keyboard-centric |
| Touch evidence | Single-touch `wl_touch` -> pointer; drag-to-scroll; no multi-touch gestures found | Qt `TapHandler`/`DragHandler`, touchpad/wheel fixes; no touchscreen-specific validation found | Single-finger tap, double-tap, scroll from 0.4.3; no finger drag, long-press or pinch | Mature GTK touch support; touch-friendly targets |
| Archive / packaging | Ubuntu 26.04 arm64 package from the Noctalia/NickH third-party APT repo; release assets are tarballs; build from source possible | No Ubuntu package found; built and packaged in Omarchy's Arch repo; needs Qt 6 + CMake + GIO/Fontconfig/Wayland deps | Official package hard-depends on Omarchy; aarch64 tarball exists for v0.4.3; source build needs Rust 1.99+ and many deps | Already in Ubuntu 26.04 archive, no extra work |
| Namespace / sandbox dependencies | Basic local browsing works; optional installed `.thumbnailer` helpers use `bwrap --unshare-all`, so they are out unless namespaces exist | None found in the local browsing/view path; plugin subprocesses are ordinary helpers | Quick Look picture decoding runs inside bwrap + Landlock; without user namespaces it fails unless replaced | No bubblewrap requirement for normal browsing |
| Maturity | 1.0 released 2026-12-03, created 2026-10-29, moving very fast | Created 2026-11-10; Omarchy 4.6's default; ~200 stars | Created 2026-09-02; 0.4.x, active; ~1.4k stars | Long-established GNOME file manager |
| Performance evidence | No independent benchmark yet; design emphasises async listing/thumbnails and one process for many windows | No independent benchmark yet; designed to avoid indexing | Vendor benchmark on 100k empty files (0.4.0 RC): 319 ms first window, 0.75 s settled, 63 MiB PSS, 0.53 s CPU. Faster than Nautilus/Dolphin/Thunar in that run | Vendor comparison puts it at 931 ms first window, 337 MiB PSS, 20.33 s settled for 100k files; heavy but predictable |

### What the extras are, briefly

- **Thunar, PCManFM, Nemo, Dolphin**: mature, but Thunar/PCManFM/Nemo are
  X11-oriented, and Dolphin pulls a large KDE/Qt stack. They are not attractive
  as the Wayland-first v1 default.
- **Yazi** and other terminal managers are excellent keyboard tools but not the
  GUI file-manager role; they remain usable in Kitty regardless.
- **Flea**'s benchmark is the strongest performance evidence in this group, but
  it is vendor-published on btrfs with empty files and a 0.4.0 release
  candidate, not our tablet. It does not outweigh the sandbox and touch gaps
  for v1.

## 4. How the candidates fit Brazo Native

### Packaging and reproducibility

- **Nautilus** is the zero-effort option: in the Ubuntu 26.04 archive for arm64.
  It is the safe fallback and useful as the reference against which the newer
  apps are tested.
- **Luciole** has an Ubuntu 26.04 arm64 package in the Noctalia project's
  third-party APT repository. For an immutable image we would download the
  specific `.deb` at image-build time, verify the repository key and checksum
  and pin the exact version — no runtime apt. The fallback is a pinned source
  build (Meson/C++23 and the dependencies in its `PACKAGING.md`).
- **Folio** is the least convenient: no Ubuntu package; build with CMake and Qt
  6 (`Core Gui Network Qml Quick QuickControls2 DBus Concurrent`, plus GIO,
  Fontconfig, Wayland client, zlib). The Ubuntu archive has the needed Qt 6
  generation, but this is still a new package we would own and rebuild.
- **Flea** has an aarch64 tarball, but its official package depends on Omarchy's
  package manager and desktop integration. A Ubuntu build from Rust source is
  possible but adds a fast-moving GPUI fork and large runtime dependency list to
  the image.

### GPU and software-rendering sensitivity

Luciole renders its own UI with OpenGL ES. Flea's GPUI is GPU-rendered too.
Folio and Nautilus render through Qt Quick / GTK, which can fall back to
software more gracefully. If Gate 2's GPU path works, this is not a blocker for
Luciole; if the only reliable display path is software, a GPU-only file manager
would be a poor daily-driver choice. Gate 3 should test the chosen file manager
under the same presentation path as the rest of the desktop, not only on a
host GPU.

### Touch is secondary, but it is not automatic

None of the three new candidates offers a touch-first experience comparable to
Nautilus. Luciole has the clearest code-level support for single-finger taps,
drag-scroll and keyboard zoom. Folio relies on default Qt Quick handlers and has
not documented touchscreen testing. Flea is the most honest: touch only arrived
in 0.4.3 and still lacks finger drag, long-press and pinch. For a
keyboard-first/touch-second tablet, single-finger tap + scroll + an on-screen
keyboard (wvkbd) covers most file-manager use; multi-touch gestures should not
be required.

### No indexer, no background crawl

Folio's design notes explicitly avoid Nautilus's background indexing, which is
valuable on a tablet running builds and agents. Luciole lists folders and makes
thumbnails asynchronously on demand and shares the freedesktop thumbnail cache.
Flea indexes for its search backend, with a reported 75.7 MiB PSS after indexing
in its own benchmark. That is a feature, but it is background memory the 8 GB
tablet has to budget for alongside VS Code and Firefox.

## 5. Recommendation

**Gate 3 primary candidate: Luciole v1.2.0**, pinned from its Ubuntu 26.04 arm64
package (or a verified source build if the package cannot be reproduced).

Why:

- It is genuinely Wayland-native and keyboard-first, with tabs, split view and
  Miller columns — closer to the keyboard-driven desktop than Nautilus.
- Its touch path is implemented in our own input model (single touch as pointer
  plus drag-to-scroll), so touch works without relying on a toolkit default.
- It needs no Qt/GTK layer, starts no indexer, and has a realistic arm64 Ubuntu
  package path.
- Its optional bubblewrap-dependent custom thumbnailers are not needed for the
  core browsing/preview features, so the no-namespaces rule is respected.

Risks to retire in Gate 3:

- It is only days past its 1.0 release, with a custom toolkit and rapid change.
  Pin the exact version and keep Nautilus as the fallback image path.
- No independent performance or stability benchmark exists yet. Measure cold
  start, a 10,000-file folder, image-heavy folder, preview, copy/rename/trash,
  idle CPU/PSS, touch tap/scroll/drag, on-screen-keyboard path entry, and its
  behaviour when the GPU path is software.
- The package comes from a third-party APT repository, not Ubuntu. Verify the
  signing key, checksum and build provenance before baking a `.deb`.

**Fallback if Luciole fails: Nautilus 50.2.2** from the Ubuntu archive. It is
heavier and slower on huge folders, but it is mature, native Wayland,
touch-friendly and package-reproducible.

**Gate 4 candidates:** Folio, once an Ubuntu arm64 build is produced and its
touch behaviour is tested on the tablet; Flea, if its preview sandbox can be
replaced without losing security and its touch gaps do not matter to the user.
Neither should displace Luciole before those tests.

## Sources checked (2026-12-15)

- Luciole repository, README, VERSION, release v1.2.0, keybind guide and install
  guide: <https://github.com/noctalia-dev/luciole> ,
  <https://github.com/noctalia-dev/luciole/releases/tag/v1.2.0> ,
  <https://docs.noctalia.dev/luciole/keybinds/> ,
  <https://docs.noctalia.dev/luciole/installation/>
- Luciole source inspected from main at commit `09113f8` (2026-12-15):
  `lib/wayland/wayland_seat.{h,cpp}`, `lib/wayland/wayland_connection.*`,
  `lib/render/scene/input_area.{h,cpp}`, `src/thumbnails/installed_thumbnailers.*`
- Folio repository, README, release v0.8.7, Omarchy replacement PR:
  <https://github.com/omacom/folio> ,
  <https://github.com/omacom/folio/releases/tag/v0.8.7> ,
  <https://github.com/omacom/omarchy/pull/18378>
- Folio source inspected from main at commit `241f149` (2026-12-10):
  `CMakeLists.txt`, `src/*.qml` touch/wheel handlers, `src/kineticscroll.*`,
  issue #9 (scroll with wheel/touchpad): <https://github.com/omacom/folio/issues/9>
- Flea repository, README, release v0.4.3, issue #479 and benchmark notes:
  <https://github.com/thisisgm/flea> ,
  <https://github.com/thisisgm/flea/releases/tag/v0.4.3> ,
  <https://github.com/thisisgm/flea/issues/479> ,
  `docs/install.md`, `docs/bench/0.4.0-20261102.md`
- Flea source inspected from main at commit `ccf7917` (2026-12-15):
  `crates/flea-gui/src/g2/quick_look_overlay/jail/*`,
  `crates/flea-gui/src/g2/media_preview/sandbox*`
- Ubuntu 26.04 archive package versions checked through Launchpad:
  Nautilus 1:50.2.2-0ubuntu0.2, Neovim 0.11.6-1, Sway 1.11-3,
  wlroots 0.19.2-1, Hyprland 0.53.3+ds-4; no Luciole or Folio source package.
- Existing Brazo file-manager notes and Flea benchmark summary:
  `../brazo/docs/apps.md`
