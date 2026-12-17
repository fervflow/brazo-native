# Third-party notices and source pins

Brazo Native itself is GPL-3.0 (see [`../LICENSE`](../LICENSE)).

This directory is the inventory for third-party components reused in Brazo
Native. At WP0 no third-party code or binaries are bundled; only the empty
Android application scaffold and host build scripts exist.

## Rules

- Keep the upstream licence text and copyright notices for every reused
  component in this directory.
- Record the exact upstream version/commit, source URL, downloaded artefact
  checksum, and local patch files (under `../patches/`) for every component.
- Do not commit binaries or artefacts without notices and corresponding source.
- Do not bake VS Code or Chrome into a distributed image.

## Planned components (not yet bundled)

| Component | Expected licence | Status / source pin |
|---|---|---|
| Cortex-derived `libbrazo-hook.so` | Apache-2.0 (preserve notices) | Not started (Gate 1) |
| `libdexec.so` | GPL-3.0 (project code) | Not started (Gate 1) |
| Hyprland 0.57.2 | BSD-3-Clause | Not started (Gate 2) |
| Aquamarine 0.16.0 (Android-patched) | BSD-3-Clause | Not started (Gate 2) |
| Ubuntu 26.04 LTS arm64 base image | mixed (manifest per package) | Not started (Gate 1) |
| Zed (official arm64 build) | GPL-3.0 | Not started (Gate 3) |
| Firefox (Mozilla arm64 `.deb`) | MPL-2.0 and notices | Not started (Gate 3) |
| Luciole v1.2.0 | see upstream | Not started (Gate 3) |

When a component is added, create `third_party/<component>/` with its licence
text, notice file, and `SOURCE` pin record, and update this table.
