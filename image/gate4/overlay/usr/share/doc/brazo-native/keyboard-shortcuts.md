# Brazo Native — keyboard and touch shortcuts

The guest desktop is Hyprland, configured by
`/etc/brazo/hypr/hyprland.lua`. **Super** is the Windows/Command/Meta key.
The physical keyboard's **left Alt** also acts as Super/Meta in the guest
(right Alt stays AltGr). On the tablet without a hardware keyboard, use the
touch controls below.

## Physical keyboard capture

The Android app captures physical keyboard keys before Android/HyperOS system
shortcuts and forwards them to the guest while the session is on screen.
**Lock keys** is ON by default; the floating menu shows its status and a
**Shortcuts** button that opens a centered translucent sheet with all Brazo
bindings. Turning **Lock keys** off returns Android's system shortcuts to
Android while ordinary keys still reach the focused guest app.

On Android 16 QPR2+ the app uses native window keyboard capture; on Android
16.0/HyperOS it uses the **Brazo key capture** accessibility service (enable it
from the menu status row or Android Accessibility settings). Power, volume,
brightness, Home and Overview remain with Android.

## Open an app

| Shortcut | Action |
|---|---|
| **Super + R** | Open **fuzzel**, the app launcher. Type a name (`kitty`, `firefox`, `luciole`, `zed`, …) and press Enter. |
| **Super + Return** | Open a new **Kitty** terminal (one Kitty also starts with the session). |
| **Super + B** | Open **Firefox**. |
| **Super + E** | Open **Luciole** file manager. |
| **Super + Z** | Open **Zed** editor. |

### Without a hardware keyboard

1. Tap the small translucent **edge dock button** on the right or left screen
   edge to open the floating menu.
2. Tap **Keys** to show the floating extra-keys panel (move it by its cross
   handle, close it with the X). It has sticky **Ctrl**, **Alt**, **Shift**,
   **Super**, plus Esc/Tab/Bksp/Enter, arrows, Home/End/PgUp/PgDn, Del/F11 and
   **OSK**.
3. Tap **Keyboard** in the floating menu to show or hide the guest wvkbd
   keyboard. While it is enabled, the menu exposes layout
   (Full/Left/Right/Split), height (Compact/Normal/Large), Docked/Floating and
   a Split-gap slider. A floating keyboard moves by its top handle and closes
   with the X beside it.
4. The **DISPLAY** section of the floating menu changes the guest output live.
   **Resolution** presets are 16:10 (`2560×1600`, `2240×1400`, `1920×1200`,
   `1600×1000`, `1280×800`, `960×600`) and **Scale** presets are `100%`,
   `125%`, `133%`, `160%` and `200%`. The preset pairs are chosen so Hyprland
   gets clean logical sizes. Touch input, the floating keyboard and its handle
   follow the resulting logical resolution. The selected mode is written to
   `$BRAZO_HOST_RUN/display.conf` and restored on the next session start.
5. To open the launcher: tap sticky **Super**, then tap a letter on the
   on-screen keyboard (or use a hardware key). For example: **Super** + **R** →
   type `firefox` → Enter. Sticky modifiers stay active until tapped again.

Inside a guest terminal, `brazo-help` prints this help again. You can also run
`fuzzel` or start apps directly (`kitty`, `firefox`, `luciole`, `zed`).

## Windows and workspaces

| Shortcut | Action |
|---|---|
| **Super + Q** | Close the focused window. |
| **Super + V** | Toggle floating for the focused window. |
| **Super + arrow keys** | Focus the window in that direction. |
| **Super + 1 … 0** | Switch to workspace 1 … 10. |
| **Super + Shift + 1 … 0** | Move the focused window to workspace 1 … 10. |
| **Super + mouse wheel** | Switch to the next/previous workspace (wheel down/up while holding Super). |
| **Super + Shift + left-drag** | Move the focused window. |
| **Super + Shift + right-drag** | Resize the focused window. |
| **Super + Shift + M** | Exit the guest Hyprland session (the Android app's **Start** button starts it again). |

## Android floating controls

- **Edge dock button** — opens the floating menu; drag it to move and snap it
  to either screen edge. Its dot shows session state.
- **Start / Stop** — start or stop the guest session.
- **Keyboard** — show/hide the guest wvkbd on-screen keyboard. Keyboard
  configuration buttons are disabled until the keyboard is enabled.
- **Keys** — show/hide the floating extra-keys panel.
- **Lock keys** — ON by default: capture physical keyboard keys for Linux
  before Android system shortcuts. Turn off to give Android shortcuts back.
- **Shortcuts** — open/close the centered translucent keyboard-shortcut sheet
  with every Brazo key binding.
- **DISPLAY** — live guest output resolution and scale presets. Changing
  either one re-shapes the guest desktop and wvkbd immediately and persists
  across sessions.
- **Image & session actions** — import, URL update, rollback, storage and
  images, export logs, erase persistent home.
- **Output card** — shows storage and command results; close it with its X.

Touch on the desktop is pointer emulation: single-finger tap is a click and
drag is a pointer drag; keyboard-driven work (opening apps, editors, terminal)
is the primary input path.
