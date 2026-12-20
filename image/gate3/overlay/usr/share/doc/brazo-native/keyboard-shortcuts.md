# Brazo Native — keyboard and touch shortcuts

The guest desktop is Hyprland, configured by
`/etc/brazo/hypr/hyprland.lua`. **Super** is the Windows/Command/Meta key.
On the tablet without a hardware keyboard, use the touch controls below.

## Open an app

| Shortcut | Action |
|---|---|
| **Super + R** | Open **fuzzel**, the app launcher. Type a name (`kitty`, `firefox`, `luciole`, `zed`, …) and press Enter. |
| **Super + Return** | Open a new **Kitty** terminal (one Kitty also starts with the session). |
| **Super + B** | Open **Firefox**. |
| **Super + E** | Open **Luciole** file manager. |
| **Super + Z** | Open **Zed** editor. |

### Without a hardware keyboard

1. Tap **Keys** in the Android top bar to show the extra-keys bar. It has
   sticky **Ctrl**, **Alt**, **Shift**, **Super**, plus Esc/Tab/arrows/Home/End/
   PgUp/PgDn/Del/Bksp/Enter/F11 and an **OSK** button.
2. Tap **Keyboard** in the top bar (or **OSK** in the extra-keys bar) to show
   or hide the guest on-screen keyboard. Long-press **Keyboard** for layout
   (full/left/right/split) and height options.
3. To open the launcher: tap sticky **Super**, then tap **R**, type the app
   name in fuzzel and press Enter.
   For example: **Super** + **R** → type `firefox` → Enter.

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
| **Super + left-drag** | Move the focused window. |
| **Super + right-drag** | Resize the focused window. |
| **Super + Shift + M** | Exit the guest Hyprland session (the Android app's **Start** button starts it again). |

## Android app top bar

- **Start / Stop** — start or stop the guest session.
- **Keyboard** — show/hide the guest wvkbd on-screen keyboard; long-press for
  layout and size options.
- **Keys** — show/hide the extra-keys bar (sticky modifiers and navigation keys).
- **Menu** — image import/update/rollback, keyboard options, log export, storage
  and images, erase persistent home.

Touch on the desktop is pointer emulation: single-finger tap is a click and
drag is a pointer drag; keyboard-driven work (opening apps, editors, terminal)
is the primary input path.
