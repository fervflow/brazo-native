# Omnihome/Omdroid Android graphics patches (reference for Gate 2)

The Android adaptations used as the starting point for Brazo Native's Gate 2
Hyprland/Aquamarine builds come from the local Omnihome/Omdroid checkout
(`../omnihome`, commit `4371cde0a4f186649c1f20d696ff24eeffcf41ae`,
2026-12-12), `rootfs/graphics-runtime/patches/`:

- `aquamarine.patch` (SHA-256
  `c08f789ce8990607c36a95d00cd2d693dd9bbb8fa1a1ce75ebe00d8a5d55bf6d`) —
  Android SHM/DMA-heap/Vulkan allocators, nested Wayland presentation, touch
  and damage changes on Aquamarine 0.16.0 (BSD-3-Clause upstream).
- `hyprland.patch` (SHA-256
  `b3502111b76b6713ef3e4daa60f7fcf56a5aeb9c6f20711c94228adab68d2ec8`) —
  Android KGSL/dmabuf detection, surfaceless EGL, SHM damage and related
  changes on Hyprland 0.57.2 (BSD-3-Clause upstream).

The Omnihome/Omdroid repository is MIT-licensed (licence copy in this
directory, `LICENSE`). Upstream Hyprland/Aquamarine are BSD-3-Clause; their
licence files are included in the built stage/image and source pins are in
[`image/gate2/sources.json`](../../image/gate2/sources.json). Brazo Native is
GPL-3.0; these permissive components are compatible and their notices are
preserved.
