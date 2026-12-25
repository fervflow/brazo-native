# Gate 4.3 — physical keyboard capture, Lock keys and shortcuts sheet

**Written:** 2026-12-25T17:37:42Z
**Updated:** 2026-12-25T17:57:12Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36 (`sdk_full=36.0`), `arm64-v8a`, build `BP2A.250605.031.A3`, HyperOS
`OS3.0.304.0.WPWMIXM`, wireless adb `192.168.1.9:5555`.
**Branch:** `feat/physical-keyboard-capture` (pending owner review/merge).
**APK:** `0.7.0-gate4.3`, versionCode 8, SHA-256
`eca576d9008f4d115870671732ef412c968ad41436e714f01a35e12b2b9c67df`
(3,004,090 bytes).
**Image:** `gate4.2-20261225a` unchanged (no guest files changed for runtime;
the source shortcut sheet under `image/gate4/overlay` is updated for future
image builds).

## 1. Reported problem

Physical keyboard shortcuts were not reliable: HyperOS/Android consumed Meta
(Super), Alt+Tab and other system combinations before the app, and the
hardware Left Alt did not match Hyprland's Super modifier. The owner asked for
all physical keys to reach the Linux session while locked (default), a toggle
in the floating menu to disable that lock, and a centered translucent floating
sheet listing every Brazo key binding.

## 2. Root cause and implementation

### 2.1 Android version and capture path

`WindowManager.LayoutParams.setKeyboardCaptureEnabled()` /
`hasKeyboardCapture()` and `Manifest.permission.CAPTURE_KEYBOARD` are Android
16 QPR2+ (API 36.1) APIs. A reflection probe on this tablet (`sdk_full=36.0`)
confirmed both methods and the permission constant are absent. The manifest
still declares `CAPTURE_KEYBOARD` and `KeyCapture` applies native capture by
reflection when available; on this device the fallback path is used.

`BrazoKeyService` is a minimal `AccessibilityService` with
`canRequestFilterKeyEvents=true` and no window-content access. `KeyCapture`
requests `FLAG_REQUEST_FILTER_KEY_EVENTS` (logcat tag `BrazoKeyCapture`) only
while `keys_locked && session_running && activity_focused`; otherwise the
filter flag is cleared so Android keyboard use is unaffected. While active the
service consumes all non-exempt physical key events and forwards evdev codes
to `DisplayServer.nativeKey`, before policy/IME/apps. Power, volume, brightness,
Home and Overview keys remain with Android; repeat events are consumed without
re-injection because Wayland clients perform key repeat. Pressed keys are
released to the guest when lock/session/focus deactivates, and key-up is only
consumed if its down was consumed.

The existing `com.termux.x11/.utils.KeyInterceptor` accessibility entry is
left untouched. On this device HyperOS logs
`MiuiInputKey: application accessibility handled this event,
info=dev.fervflow.brazonative/.BrazoKeyService` for captured keys.

### 2.2 Left Alt as Super/Meta and key mapping

`KeyMap.evdevFromKeyEvent` now maps physical left Alt (evdev 56) to
`KEY_LEFTMETA` (125) while right Alt remains AltGr, matching the Brazo
convention that left Alt is the Super/Meta modifier. Hardware scan codes map
directly; the Android-keycode fallback table was extended with punctuation and
PrintScreen. On-screen extra-keys sticky **Super** still sends Meta and sticky
**Alt** still sends Alt.

### 2.3 Floating menu and shortcuts sheet

- New **Lock keys** chip (default ON, persisted as `keys_locked=true`) with live
  status row: captured (via accessibility or window capture), off, or an
  actionable warning that opens/enables capture. With the optional
  `WRITE_SECURE_SETTINGS` dev grant the app auto-adds its own service to
  `enabled_accessibility_services` on launch while preserving other entries;
  without it the row opens Android Accessibility settings.
  `tools/install-debug.sh` grants this permission for debug installs.
- New **Shortcuts** chip opens a centered `ScrollView` panel with 15 key-binding
  rows in two columns (APPS, WINDOWS, WORKSPACES, SESSION), keycap styling,
  close X and footer notes. Panel background is `0x59` alpha (35 %), more
  translucent than the keys panel `0x99` (60 %) and wvkbd `--alpha 180` (71 %).
- Menu vertical spacing/chip/action heights were compacted so all existing
  keyboard, display and image/session actions remain directly visible without
  scrolling (Gate 4 menu-label check stays green).
- Added `ic_lock.xml`, `ic_shortcuts.xml`, `res/xml/brazo_key_service.xml`, and
  strings for the accessibility service description.

## 3. Verification

New driver: `tools/device-gate43-keyboard.sh` (**21/21 PASS**,
`research/2026-12-25-gate43-keyboard-evidence/`). Because `adb shell input`
intentionally bypasses Android's accessibility input filter, the test helper
`tools/device-key-inject-filter.sh` (source
`tools/key-inject/InjectFilter.java`) calls
`IAccessibilityManager.injectInputEventToInputFilter` as shell with physical
scan codes, exercising the same filter path as a hardware keyboard.

Verified:

- fresh prefs default `keys_locked=true`; service auto-enabled while preserving
  the Termux:X11 accessibility entry;
- filter capture active log state
  `locked=true session=true focused=true native=false serviceEnabled=true
  serviceConnected=true active=true`;
- `Meta+R` (scan 125 + 19) through the filter opens fuzzel; HyperOS logs the
  event handled by `BrazoKeyService`; `Escape` closes it;
- physical `Left Alt+R` (scan 56 + 19) opens fuzzel (Alt→Meta translation);
- `Meta+2` / `Meta+1` switch Hyprland workspaces 2/1;
- **Lock keys** off releases the filter (`active=false`), `Meta+R` does not
  reach Linux, toggling back on restores capture and fuzzel launches;
  `keys_locked=true` persists;
- **Shortcuts** sheet lists all 15 binding rows, is centered at 1280,799 in a
  1800×789 px panel on the 2560×1600 screen, and closes with its X.

Regression evidence in `research/2026-12-25-gate43-keyboard-evidence/`:

| Suite | Result | Location |
|---|---:|---|
| Gate 4.3 keyboard/Lock keys/Shortcuts | **21/21** | `functional-summary.txt`, `screenshots/` |
| Gate 4 floating shell/keyboard | **31/31** | `gate4-regression/` |
| Gate 4.1 display/scale | **22/22** | `gate41-display/` |
| Gate 4.2 presentation sync | **4/4** | `gate42-presentation/` |
| Gate 3 daily-driver | **30/30** | `gate3-regression/` |

Screenshots: `screenshots/01-menu-lock.png`, `02-lock-off.png`,
`03-shortcuts.png` (OCR readable; desktop visible through the panel).

## 4. Limitations and follow-ups

- The paired Bluetooth keyboard (`BT Keyboard`) was disconnected throughout the
  automated run, so verification used the accessibility input filter with
  physical scan codes rather than live hardware key presses. The owner should
  confirm once with the keyboard powered on; `getevent`/`dumpsys input` showed
  no external keyboard device during this run.
- Native API 36.1 `setKeyboardCaptureEnabled` cannot be exercised on this
  device (API 36.0) and is guarded by reflection; the AccessibilityService path
  is what runs here.
- The active `gate4.2-20261225a` image was not rebuilt; `brazo-help` inside the
  current image still shows the previous shortcut sheet until the next image
  build picks up the updated `image/gate4/overlay` copy. The Android Shortcuts
  sheet is current.
