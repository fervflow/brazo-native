# Gate 3 follow-up — Starship, direct guest execution and dotfiles pin

**Updated:** 2026-12-20T21:48:50Z — image `gate3-20261220c` adds eza and
zoxide (the `ll`/eza aliases were inactive because the binary was absent) and
ships the keyboard/touch shortcut sheet and `brazo-help`; see
[`2026-12-20T214850Z-gate3-followup-eza-shortcuts.md`](2026-12-20T214850Z-gate3-followup-eza-shortcuts.md).
The `gate3-20261220b` results below remain as recorded for that build.

**Written:** 2026-12-20T21:13:53Z
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, build `BP2A.250605.031.A3`, Adreno 810, wireless adb
`192.168.1.9:5555`.
**Branch:** `feat/gate3-followups` (squash-merged into `main`).
**Scope:** follow-up to [`2026-12-20T174500Z-gate3-report.md`](2026-12-20T174500Z-gate3-report.md).
No Gate 4 work; no proot/Termux/Termux:X11/apt on the path.

## 1. Why

The Gate 3 report and the `brazo-dotfiles` comment said Android W^X prevented
running cloned scripts or home executables directly, and therefore Oh My Posh
had to be baked into `/usr/local/bin`. That wording was stale: the hook already
routes dynamic ELF, static ELF and `#!` scripts in the rootfs **and persistent
`$HOME`** through the image loader/runner (`libdexec.so` in `nativeLibraryDir`
starts Ubuntu's `ld.so` or the static program; scripts start their interpreter).
Android's kernel still refuses `execve()` on app-storage files outside a hooked
guest process, but normal development commands run from the guest shell do not
hit that limit.

Verified on the tablet with the final image (temporary files removed):

- `cd ~/dotfiles && ./dotfiles list` → exit 0, no stderr, from bash, zsh, and
  the app command runner.
- A fresh `#!/usr/bin/env bash` script in `$HOME` → runs.
- A fresh `#!/usr/bin/env node` script in `$HOME` → runs.
- `gcc` output in `$HOME` and a copied `/usr/bin/true` → run.
- A copied static Go `oh-my-posh` binary in `~/.local/bin` → runs (proving
  baking was a delivery choice, not a W^X requirement).

One real edge was reproduced before this change: an executable text file in
`$HOME` **without** a `#!` line failed with `Permission denied` (rc 126),
because the kernel's SELinux EACCES arrived before bash could see ENOEXEC and
fall back to `/bin/sh`.

## 2. What changed

### 2.1 Hook: ENOEXEC for shebang-less guest scripts

- `native/hook/hook/exec.c`: `is_shebangless_script()` recognises a regular,
  executable file in the rootfs or persistent home that is neither ELF nor
  `#!`. `brazo_execve()` returns `-1`/`ENOEXEC` and `brazo_posix_spawn()`
  returns `ENOEXEC` for it, matching Linux exec semantics so bash/zsh run it
  with `/bin/sh`. A file without an execute bit still reaches the kernel and
  gets its `EACCES`.
- `tests/guest/matrix-gate1.sh`: added `shebangless_script`,
  `shebangless_execvp` and `plain_script_needs_exec_bit` checks for the next
  matrix run.
- `third_party/cortex/README.md`: modification list now records persistent-home
  exec routing, the ENOEXEC rule and the Starship example.

### 2.2 Image `gate3-20261220b`: Starship replaces Oh My Posh

- Pinned **Starship 1.28.1** arm64 musl release
  (`starship-aarch64-unknown-linux-musl.tar.gz`, SHA-256
  `d75976c3…12bdb4`) in `image/gate3/sources.json`, fetched and installed to
  `/usr/local/bin/starship` by `image/gate3/build-image.sh`.
- Licence: ISC; source licence copied to
  `image/gate3/licenses/starship-LICENSE` (SHA-256 `2587580d…1b13e2`) and into
  the image at `/usr/share/doc/brazo-native/starship-LICENSE`. The image notice
  was updated.
- Removed the Oh My Posh binary, `licenses/oh-my-posh-COPYING`, its
  `sources.json` entry and its `oh_my_posh` manifest field. The manifest's
  `gate3` section now carries `starship`.
- Image ID bumped to `gate3-20261220b` so the original Gate 3 archive and this
  build are distinguishable; archive and manifest are signed with the existing
  dev Ed25519 key.

### 2.3 Dotfiles and helper

- `fervflow/dotfiles` **`aae7af2c1d3d0efb9e8b0f4b7e8b9c4ce762f9ae`** (pushed to
  `master`; external repository, not vendored) adds Brazo Native support:
  - `IS_BRAZO_NATIVE` is detected from `BRAZO_ROOT` plus
    `/etc/brazo/brazo-env.sh`.
  - On Brazo Native `prompt-starship` is a default module and `prompt-omp` is
    not; the zsh prompt defaults to Starship when `DOTFILES_PROMPT` is unset.
  - `keyd` is skipped on Brazo Native (needs systemd/real input devices).
  - The `mise` module records the binary actually found on `PATH`
    (`/usr/local/bin/mise`) instead of hard-coding `~/.local/bin/mise`, and
    removes a stale old manifest entry so `./dotfiles status` is clean.
  - README documents the Brazo Native guest; `tests/run.sh` adds tests for the
    mise path, stale-entry cleanup and Brazo Native defaults (**90 passed,
    0 failed**).
- `image/gate3/overlay/usr/local/bin/brazo-dotfiles`:
  - Pin updated to `aae7af2c1d3d0efb9e8b0f4b7e8b9c4ce762f9ae`.
  - Default modules: `zsh bash-bridge prompt-starship mise terminal-kitty git`.
  - Runs the cloned `~/dotfiles` wrapper directly (`./dotfiles status` /
    `./dotfiles --yes apply …`) instead of `bash "$DIR/bin/dotfiles"`; the stale
    W^X comment is gone.
- Functional harness (`tools/device-gate3-functional.sh`) checks Starship
  1.28.1, Oh My Posh absent, clean dotfiles status, Starship prompt, direct
  `./dotfiles`, direct scripts with and without `#!`, and clean zsh.
- Import helpers clear stale `brazo-*`/other image import artifacts before
  pushing the intended manifest (a leftover `brazo-manifest.json` would
  otherwise win the app's manifest preference order). Update harness expects
  image `gate3-20261220b`.

### 2.4 Documentation corrections

- `README.md`, `image/README.md`, `third_party/cortex/README.md`: Starship
  replaced Oh My Posh; Brazo Native defaults and direct execution documented.
- The Gate 3 report body stays as the dated snapshot; it gets an **Updated:**
  pointer to this note that corrects the stale "W^X prevents executing cloned
  scripts / home executables" statements.

## 3. Build outputs and pins

| Item | Value |
|---|---|
| Image ID | `gate3-20261220b` |
| Manifest build date | `2026-12-20T21:04:58Z` |
| Archive | `out/gate3/gate3-rootfs.tar.gz`, 1,498,134,476 bytes, SHA-256 `5df964301e043a06d7834e135bbe3348304ca23775977db60ab73a51ce0554a6` |
| Manifest SHA-256 | `46056ebc951f19a09023631648c90f41849ac7e7f906d56e478f3b303e48897f` (Ed25519 signed) |
| Rootfs files | 32,119 entries, list SHA-256 `c5c25e2a52b1569db06151285a85fac5271b3d0232cde0e8a680af7ca1368ad9` |
| Hook | SHA-256 `af831db06ec6d666405cf3f83f719b1b5ac6a99ffc431f421192dd5d0473acc2`, size 369,760, build ID `cecd2e1525c6b86f0ec7115aa9be74c5574aa3f7` |
| Starship | 1.28.1, tarball SHA-256 `d75976c3c9dc52da148657e7615ac04f7aa93ae0c87e5c67cd938e252812bdb4`, license ISC |
| Dotfiles pin | `aae7af2c1d3d0efb9e8b0f4b7e8b9c4ce762f9ae` |
| APK | unchanged `0.4.0-gate3` (hook comes from the image rootfs; app code unchanged) |

## 4. Verification

- **Build:** `image/gate3/build-image.sh` completed; manifest contains
  `gate3.starship`, no `gate3.oh_my_posh`, and the image has
  `/usr/local/bin/starship` and no `/usr/local/bin/oh-my-posh`.
- **Functional suite:** **29/29 PASS** on the tablet
  (`functional/functional-summary.txt`, `functional/functional.log`, 8
  screenshots, raw per-check output under `functional/`). The three dotfiles
  checks cover the pinned commit and clean status, `zsh` + Starship prompt, and
  direct execution (`./dotfiles`, shebang script, shebang-less script via the
  hook fallback). `05-dotfiles.txt` shows `mise applied /usr/local/bin/mise`
  and all other default modules applied.
- **Update/rollback suite:** **10/10 PASS**
  (`update/update-summary.txt`), re-run with active
  `gate3-20261220b` / previous `gate2-20261217`: persistent home preserved across
  Gate 3 → Gate 2 → Gate 3 rollback, resumable download, bad signature, bad
  checksum, low-space guard, runtime ABI mismatch rollback and clean session
  restart.
- **Host:** dotfiles `tests/run.sh` **90 passed, 0 failed**; `bash -n` on
  changed scripts and `python3 -m json.tool` on `sources.json` passed.
- **Evidence:** this directory's `functional/` and `update/` subdirectories.

## 5. Remaining limits (unchanged)

Direct execution applies inside the hooked guest, not from adb/Android-side
launchers; static guests are patched on first launch; symlinks in the rootfs
and persistent home route through the hook. No user namespaces, root or
mounting: sandboxing limits (Zed bwrap, Firefox/Chromium sandboxes), the
Document portal FUSE mount, PipeWire/RealtimeKit portals and the other Gate 3
limitations stand as listed in the Gate 3 report.
