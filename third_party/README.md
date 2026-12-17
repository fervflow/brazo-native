# Third-party notices and source pins

Brazo Native itself is GPL-3.0 (see [`../LICENSE`](../LICENSE)).

This directory is the inventory for third-party components reused in Brazo
Native.

## Currently included

- [`cortex/`](cortex/README.md) — Cortex (`ssfuisu/cortex`, commit
  `47190a58589dd6b774296a819ad738d71b2add84`, Release 1.30.7, Apache-2.0):
  source of the renamed Cortex-derived hook (`libbrazo-hook.so`) and
  freestanding exec runner (`libdexec.so`). Full `LICENSE` and modification
  notes are kept there.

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
| Cortex-derived `libbrazo-hook.so` + `libdexec.so` | Apache-2.0 (Cortex-derived; GPL-3.0 project) | Bundled Gate 1; `third_party/cortex/` + pin `47190a5…` |
| Hyprland 0.57.2 | BSD-3-Clause | Not started (Gate 2) |
| Aquamarine 0.16.0 (Android-patched) | BSD-3-Clause | Not started (Gate 2) |
| Ubuntu 26.04 LTS arm64 Gate 1 test image | mixed (manifest per package) | Built Gate 1; snapshot 20261217T000000Z, 190 packages recorded in manifest/evidence |
| Zed (official arm64 build) | GPL-3.0 | Not started (Gate 3) |
| Firefox (Mozilla arm64 `.deb`) | MPL-2.0 and notices | Not started (Gate 3) |
| Luciole v1.2.0 | see upstream | Not started (Gate 3) |

When a component is added, create `third_party/<component>/` with its licence
text, notice file, and `SOURCE` pin record, and update this table.

Note: `libdexec.so` is a renamed/modified derivative of Cortex's
`cortex-exec.c` (Apache-2.0), not an independent GPL-only file; both derived
components preserve the Apache-2.0 notice and licence in `third_party/cortex/`.
