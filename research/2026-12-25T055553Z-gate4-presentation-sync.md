# Gate 4.2 — nested Wayland/SHM presentation sync fix

**Written:** 2026-12-25T05:55:53Z
**Updated:** 2026-12-25T06:35:01Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, build `BP2A.250605.031.A3`, Adreno 810, wireless adb
`192.168.1.9:5555`.
**Branch:** `fix/hyprland-shm-presentation` (pending owner review/merge).
**APK:** `0.6.0-gate4.1`, versionCode 7 (unchanged).
**Image:** `gate4.2-20261225a` (`previous` on device: `gate4.1-20261224b`).

## 1. Reported symptoms

Three Gate 4.1 regressions were reported on the Redmi:

1. **Fuzzel selection/Enter desync** — keyboard input advanced fuzzel's
   selection or query, but the Android display showed the previous state; Enter
   opened an item different from the visible highlight.
2. **Kitty typing lag (~0.5 s with wvkbd)** — keyboard input reached Kitty
   immediately, but typed characters appeared in the terminal about 0.5 s
   later; pointer interaction seemed responsive.
3. **Floating keyboard first show** — showing the floating wvkbd for the first
   time after enabling it rendered blank/garbled white rows or only the Android
   drag/close handle; dragging the keyboard made the keys appear and accept
   taps.

All three had one root cause.

## 2. Root cause

`CMonitorState::ensureBufferPresent()` in Hyprland 0.57.2
(`src/output/Monitor.cpp`, lines 2589–2606 in the patched tree) only keeps the
pending output buffer when it is a DMA-BUF with the expected format:

```cpp
if (STATE.buffer) {
    if (const auto params = STATE.buffer->dmabuf();
        params.success && params.format == m_owner->m_drmFormat)
        return;
}

LOG(Log::DEBUG, "CMonitorState::ensureBufferPresent: no buffer or mismatched format, attaching one from the swapchain for modeset being possible");
m_owner->m_output->state->setBuffer(m_owner->m_output->swapchain->next(nullptr));
m_owner->m_output->swapchain->rollback(); // restore the counter, don't advance the swapchain
```

The patched nested Wayland backend uses Aquamarine `CSHMBuffer` objects (the
Android SHM allocator from the Omnihome patchset). `CSHMBuffer` inherits
`IBuffer::dmabuf()`, which returns `success = false`. Consequently, on **every**
composed frame:

- `CHyprGLRenderer::endRender()` has already rendered into the current
  swapchain buffer and `CGLRenderbuffer::unbind()` has copied those pixels into
  that buffer's SHM memfd (`STATE.buffer` = rendered buffer);
- `CMonitorState::commit()` calls `ensureBufferPresent()`, which fails the
  DMABUF check and replaces `STATE.buffer` with `swapchain->next(nullptr)` —
  the **other** swapchain buffer;
- `swapchain->rollback()` restores only the swapchain cursor, not the output
  state;
- `CWaylandOutput::commit()` attaches the other buffer, which still contains
  the **previous** frame.

Net effect: every output commit presents the frame rendered one render ago.
The host display server copies exactly the buffer it was sent, so it is not at
fault. An extra render (screencopy/`grim`, keyboard drag causing a full arrange,
or any subsequent client redraw) commits the previously rendered buffer with
the latest state, making the display “catch up”.

A corollary of the same fallback is visible in `hyprland.log` whenever the
swapchain has no free buffer: `swapchain->next(nullptr)` returns `nullptr`,
`setBuffer(nullptr)` clears the state buffer, and the commit is rejected with
`Output WAYLAND-1: pending state rejected: no buffer`.

Why this produces the three symptoms:

- **Fuzzel:** fuzzel advances immediately and commits its new surface; Hyprland
  renders the new state into buffer A and commits buffer B (old list/highlight).
  The display shows the old state while Enter acts on fuzzel's current state.
- **Kitty:** the key reaches Kitty in <75 ms and Kitty/Hyprland commit within
  ~16 ms, but the display receives the previous output buffer. Kitty's next
  render (cursor blink or the next key) presents the typed text; with a 0.5 s
  cursor blink this looks like ~0.5 s typing lag, while pointer motion produces
  continuous frames and hides the one-frame lag.
- **Floating wvkbd first show:** wvkbd's first drawn frame lands in buffer A,
  while buffer B (pre-keyboard desktop) is committed. The Android drag/close
  bar is an app overlay and still appears; dragging the handle triggers an
  arrange/render, committing buffer A and making the keys appear.

## 3. Evidence

Raw pre-fix evidence is in
[`2026-12-25-gate4-presentation-sync-evidence/before-fix/`](2026-12-25-gate4-presentation-sync-evidence/before-fix/)
and the Gate 4.2 verification run is in
[`2026-12-25-gate4-presentation-sync-evidence/`](2026-12-25-gate4-presentation-sync-evidence/).

### 3.1 Device reproduction (old image `gate4.1-20261224b`)

- Fuzzel: typing keys advanced the internal state but the screen showed the
  previous query/highlight; after typing `Q W E R T Y` the screen showed
  `qwert` while `qwerty` had been committed, and after `U` it showed `qwerty`.
  Enter opened the current selection, not the displayed one.
- Kitty: a guest tty keylogger showed wvkbd keys reach Kitty in <75 ms;
  `WAYLAND_DEBUG` showed Kitty buffer attach/commit ~0.9 ms after the key and
  the frame callback in ~16 ms, yet the visible terminal lagged by one frame.
- Floating wvkbd: first show displayed a blank/stale frame with only the
  Android handle; dragging the handle made the keys render and accept taps.

### 3.2 Buffer/presentation proof

- Host app process (pid 12495 at the time) mapped two `/memfd:aquamarine-shm`
  output buffers (9,216,000 bytes each): `0x6f326d9000` (inode 2003050, fd 220)
  and `0x6f34769000` (inode 2003995, fd 216).
- Scanning the app heap for `brazo_buffer`/`brazo_shm_pool` structures found:
  `wl_buffer#14` → pool fd 216/inode 2003995 → mapping `0x6f34769000`, and
  `wl_buffer#17` → pool fd 220/inode 2003050 → mapping `0x6f326d9000`.
- A guest C poller reading `/proc/12495/mem` at millisecond resolution showed
  the just-rendered SHM page update at key+16 ms, before the host present timer
  callback (timestamp key+25 ms). The host released the attached buffer ID and
  copied `last_frame` correctly — but the attached buffer was the *other*
  memfd containing the previous frame. The app's `last_frame` cache and
  SurfaceFlinger presentation matched the stale buffer.
- Triggering an extra render (`grim`, or dragging the keyboard handle which
  rearranges layers) caused the previously rendered buffer to be committed and
  the screen immediately caught up.
- Negative tests on the old image: `HYPRLAND_SHM_GLFINISH=1`,
  `HYPRLAND_SHM_DAMAGE=0`, `debug:damage_tracking=0` and
  `AQ_WAYLAND_SWAPCHAIN=3` did **not** fix the sync; this ruled out SHM
  readback timing/damage/swapchain-length theories and matches the buffer
  replacement in `ensureBufferPresent()`.
- `hyprland.log` on the old image contained
  `Swapchain: all buffers are still owned by the backend` followed by
  `Output WAYLAND-1: pending state rejected: no buffer`, consistent with the
  fallback calling `swapchain->next(nullptr)`.

### 3.3 Pre-fix regression harness

`tools/device-gate4-presentation-sync.sh` was run against the old image before
rebuilding: it failed all three checks (fuzzel list dark ratio stayed at
0.0129 instead of empty, Kitty first-key diff was 0 px while the second key
showed the first key, floating keyboard first-show stddev was 0.0012 versus
0.0349 after a catch-up render with 29,223 changed pixels).

## 4. Local patch layer and fix

The Omnihome patches are kept **verbatim** so their SHA-256 provenance stays
exact. Brazo Native adds a separate local patch applied after them in
`image/gate2/build-graphics.sh`:

- `image/gate2/patches/hyprland-shm-buffer-fix.patch` (SHA-256
  `9d934bf2af334370bb2d3e15be9c38431d0b35b27c2114e769c92c0dc7c2e186`).
- Change in `CMonitorState::ensureBufferPresent()` (`src/output/Monitor.cpp`):
  treat non-DMABUF (SHM) buffers as presentable, and only call `setBuffer()`
  when the fallback swapchain actually returns a free buffer:

```cpp
    if (STATE.buffer) {
        // Non-DMABUF buffers (e.g. SHM on the nested Wayland backend) are
        // already presentable. Replacing the rendered buffer here would commit
        // the other swapchain buffer and present the previous frame.
        const auto params = STATE.buffer->dmabuf();
        if (!params.success || params.format == m_owner->m_drmFormat)
            return;
    }
    ...
    if (const auto BUFFER = m_owner->m_output->swapchain->next(nullptr)) {
        m_owner->m_output->state->setBuffer(BUFFER);
        m_owner->m_output->swapchain->rollback(); // restore the counter, don't advance the swapchain
    }
```

- `image/gate2/sources.json` records `local_patch`, `local_patch_sha256` and
  `local_patch_note`; the Gate 2/3/4 manifest generators and `NOTICE.md` files
  record the patch, and `third_party/omnihome-graphics/README.md` documents its
  provenance.
- The fix is confined to Hyprland. No Aquamarine source change is needed.

## 5. Upstream versions, feasibility and maintenance research

Checked 2026-12-25 (UTC) against GitHub API/raw sources:

| Component | Latest tagged release | Pinned / used | Upstream `main` state |
|---|---|---|---|
| Hyprland | `v0.57.2`, 2026-11-09 | `v0.57.2`, upstream `11cbc6c577b84ffb1edf4df3fc5b6128c3ae6947` | ~575 commits ahead (`0aa6745f` merge-base), last push 2026-12-24; still has the same `ensureBufferPresent()` code |
| Aquamarine | `v0.16.0`, 2026-11-01 | `v0.16.0` | 62 commits ahead, last push 2026-12-19; no SHM output allocator; `CWaylandBackend` still requires parent `linux-dmabuf`/dmabuf feedback and GBM/DRM allocator |

- **Provenance of our Android patchset:** `image/gate2/patches/hyprland.patch`
  (`b3502111…d2ec8`) and `image/gate2/patches/aquamarine.patch`
  (`c08f789c…d55bf6d`) are byte-identical copies of Omnihome/Omdroid's
  `rootfs/graphics-runtime/patches/` at Omnihome commit
  `4371cde0a4f186649c1f20d696ff24eeffcf41ae` (2026-12-12). Omnihome's
  `sources.json` note describes them as combined Omarchy packaging/Android-port
  patches for Hyprland 0.57.2 + Aquamarine 0.16.0. `hyprland-ubuntu-compat.patch`
  is Brazo Native's own libstdc++ 15/C++26 compatibility fix.
- **Omnihome/Omdroid have not moved to newer versions:** as of remote `main`
  (checked 2026-12-25, last push 2026-12-20; Omdroid last push 2026-12-18) they
  still pin Hyprland 0.57.2 / Aquamarine 0.16.0 with the same patch SHA-256s.
  Their 2026-12-17 graphics rebuild (`graphics-runtime-20261216-1`) only
  normalised build paths; no patch changes.
- **Other projects:** BlackFireAlex/omarchy-android and
  zshadow168-hub/omarchy-real-nested pin older Hyprland 0.56.1 / Aquamarine
  0.14.0 with smaller nested patches; `sytelus/womarchy` (WSL) has a separate
  SHM patchset and its research notes independently identify the same
  `ensureBufferPresent()` SHM issue. No project has a ready newer Android
  Hyprland/Aquamarine 0.58/0.17 port.
- **Aquamarine upstream gaps:** issue #228 “Wayland backend, support Shared
  memory buffers (not just dmabuf)” is open since 2025-12-29 with no comments;
  issue #348 (nested output stops presenting after the first committed frame)
  is open since 2026-08-01. Upstream Aquamarine `main` still has only
  DRMDumb/GBM allocators and `CWaylandBuffer` still builds only
  `zwp_linux_buffer_params_v1`.
- **Rebase cost if tracking `main` now:** our Hyprland patch fails against
  upstream `main` on 10 of 19 touched files (8 conflict hunks plus
  `ProtocolManager.cpp` and `input/InputManager.cpp` moved to new directories);
  our Aquamarine patch conflicts on 4 of 27 files (`Swapchain.cpp`,
  `Backend.cpp`, `drm/DRM.cpp`, `drm/impl/Atomic.cpp`). Hyprland `main` has
  structural refactors (module moves, renderer/damage API moves) and no newer
  tagged release. Because the bug is still in upstream `main`, updating would
  add rebase risk without fixing it.

**Decision:** stay on Hyprland 0.57.2 + Aquamarine 0.16.0; apply the small local
patch layer; re-check upstream tags and Omnihome's patch hashes when a newer
release/patchset appears; do not track `main` now.

### 5.1 Upstream PR candidate (not submitted yet)

The fix is small and generic (`Monitor.cpp` function is identical in
upstream `main`). A future upstream PR could use:

```text
Subject: output: keep present non-DMABUF buffers in ensureBufferPresent

CMonitorState::ensureBufferPresent() only accepts the current buffer when
dmabuf() succeeds and matches m_drmFormat. SHM buffers (e.g. from a nested
Wayland backend with a SHM allocator) always fail that check, so every
commit replaces the buffer that was just rendered with swapchain->next()
and presents the previous frame. An extra render is then needed to catch
up (stale selection/typing and blank first frames).

Treat non-DMABUF buffers as presentable, and do not clobber the pending
buffer if the fallback swapchain has no free buffer to attach.
```

Attach `image/gate2/patches/hyprland-shm-buffer-fix.patch` (rebase line
numbers if needed) with a short note that upstream Aquamarine does not yet
ship an SHM output allocator (issue #228), so this is observable with SHM
backends/third-party allocators; it also matches the desired defensive
behaviour for any non-DMABUF output buffer. Do not submit until the owner asks;
when submitting, use a branch on a Hyprland fork and conventional commit/PR
description referencing the nested-Wayland/SHM symptom.

## 6. Build outputs and verification

| Item | Value |
|---|---|
| Image ID | `gate4.2-20261225a` |
| Manifest build date | `2026-12-25T06:10:33Z` |
| Archive | `out/gate4/gate4-rootfs.tar.gz`, 1,506,248,063 bytes, SHA-256 `fcb82d80641e39619dd8dfe9e59f901344f7624c6901b1c7b1536e40d246ce19` |
| Manifest SHA-256 | `c6f29542b8376ccd5cdce2d8ece5b9f3eedf5b0bf1ae79672271dd13a14e5021` (Ed25519 signed; sig starts `2e0efc39…`) |
| Rootfs files | 32,505 entries, list SHA-256 `6d6b82bcac9e51290b52272141e8b16f16d1470db253b1dacf6661d0ce2cec3e` |
| Min app version | `0.6.0-gate4.1` (APK unchanged, versionCode 7, SHA-256 `4768fc9cd778a78b369812f686dba1916f17c0f5b99cabe2140b569a38c8b531`) |
| Hyprland binary | `/usr/bin/Hyprland` SHA-256 `6251000427e7c3cc87624730a0f7a9ca971d8c812593ac6a6693e2a6b58ce409`, 20,664,592 bytes |
| Omnihome Hyprland patch | SHA-256 `b3502111b76b6713ef3e4daa60f7fcf56a5aeb9c6f20711c94228adab68d2ec8` (unchanged) |
| Local SHM buffer patch | SHA-256 `9d934bf2af334370bb2d3e15be9c38431d0b35b27c2114e769c92c0dc7c2e186` |
| Previous image on device | `gate4.1-20261224b` |

Build path: `SKIP_MESA=1 image/gate2/build-graphics.sh` (rebuilt the non-Mesa
graphics stage from pinned sources with the local patch), then
`image/gate4/build-image.sh`, then `tools/device-import-gate4-image.sh`
(`IMPORT_OK image=gate4.2-20261225a`).

### 6.1 Presentation-sync harness results

`tools/device-gate4-presentation-sync.sh`:

| Image | Result | Details |
|---|---|---|
| Pre-fix `gate4.1-20261224b` | **1 PASS / 3 FAIL** (expected) | fuzzel list dark ratio 0.0129 after `q` (window mean 0.947); Kitty key-1 diff 0 px (key-2 diff 101 px); floating keyboard first-show stddev 0.0012 vs 0.0349 after catch-up, 29,223 changed pixels |
| Fixed `gate4.2-20261225a` | **4/4 PASS** | session ready; fuzzel list dark ratio 0.0129112 → 0.00108486 (window mean 0.9536); Kitty key diffs x=101 px, y=109 px; floating keyboard first-show stddev 0.0349471, diff vs extra frame 0 px |

Evidence: `research/2026-12-25-gate4-presentation-sync-evidence/before-fix/`
and `research/2026-12-25-gate4-presentation-sync-evidence/functional/`
(screenshots, OCR, logs, `functional-summary.txt`).

### 6.2 Regression suites on `gate4.2-20261225a`

- Gate 4 regression: **31/31 PASS**
  (`research/2026-12-25-gate4-presentation-sync-evidence/gate4-regression/`),
  including floating/docked wvkbd, sticky modifiers, rollback to
  `gate4.1-20261224b` and back with persistent home preserved.
- Gate 4.1 display regression: **22/22 PASS**
  (`research/2026-12-25-gate4-presentation-sync-evidence/gate41-display/`),
  resolution/scale presets, floating keyboard mapping, persistence and reset to
  native 2560×1600 @ 100%.
- Gate 3 regression: **30/30 PASS**
  (`research/2026-12-25-gate4-presentation-sync-evidence/gate3-regression/`;
  run with clean persistent home for its first-run dotfiles precondition).
- ScreenCast probe: **1/1 PASS**
  (`research/2026-12-25-gate4-presentation-sync-evidence/screencast/`).

## 7. Limitations / notes

- The patch fixes the shared presentation path; it does not implement upstream
  Aquamarine SHM support (issue #228) or address nested output lifecycle issues
  (#348).
- The regression harness exercises hardware-key and layer-shell keyboard paths
  on the actual SurfaceView; it also proves the old image fails the same checks.
- Persistent home data was preserved; the test harness only clears app prefs
  and runtime files as the existing Gate suites do.
