# Gate 1 report — native userland spike (WP1)

**Date:** 2026-12-17
**Status:** Gate 1 implementation and local measurement complete; **PASS on the
documented criteria**, pending owner review before Gate 2 starts.
**Scope:** Gate 1 only (WP1). Gate 2/display/compositor work has not started.
**Device:** Redmi Pad 2 Pro (`flute_global`, model `25099RP13G`), Android 16 /
API 36, `arm64-v8a`, HyperOS OS3.0, build `BP2A.250605.031.A3`, wirelessly
connected at `192.168.1.9:5555` for the whole session.

## 1. What was built

- **Hook and exec runner**, derived from Cortex `ssfuisu/cortex`, pinned commit
  `47190a58589dd6b774296a819ad738d71b2add84` (Release 1.30.7, 2026-12-17,
  Apache-2.0; notice, full licence and modification list in
  [`third_party/cortex/`](../third_party/cortex/README.md)):
  - `libbrazo-hook.so`: `LD_PRELOAD` glibc hook, renamed from the Cortex
    namespace (`CORTEX_*` → `BRAZO_*`, `libcortex-hook.so` →
    `libbrazo-hook.so`, `libcortex-exec.so` → `libdexec.so`,
    `/var/lib/cortex` → `/var/lib/brazo`, `user.cortex.*` → `user.brazo.*`).
    Built against Ubuntu 26.04 arm64 glibc 2.43 in the pinned container;
    verified 16 KB-page aligned and no glibc symbol version above 2.43.
  - `libdexec.so`: freestanding exec trampoline in `nativeLibraryDir`
    (`useLegacyPackaging = true`), no `DT_NEEDED`, 16 KB-page aligned. Added
    launch-boundary cleanup of inherited Android signal mask/dispositions
    (SIGQUIT/SIGPIPE/SIGUSR1 blocked and SIGHUP/SIGPIPE ignored in the app
    process; guest now starts with an empty mask and default dispositions, as a
    shell-launched Linux process does).
- **Pinned Ubuntu 26.04 LTS arm64 Gate 1 test image** (`image_id
  gate1-20261217`):
  - Base image `ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd`,
    apt snapshot `https://snapshot.ubuntu.com/ubuntu/20261217T000000Z/`.
  - 190 packages, including bash 5.3-2ubuntu1, GNU coreutils
    9.5-1ubuntu2+0.0.0~ubuntu25, git 1:2.53.0-1ubuntu1.2, python3
    3.14.3-0ubuntu2, nodejs 22.22.1, gcc 4:15.2.0-5ubuntu1 / 15.2.0,
    libc6/libc-bin/libc6-dev 2.43-2ubuntu2.8, findutils, tar, gzip, tzdata,
    ca-certificates.
  - Static C, Go (Go 1.26, `CGO_ENABLED=0`) and Rust (`+crt-static`) test
    programs, plus a dynamic `matrix_helpers` binary.
  - Users/groups: `root` (0) and `brazo` (1000:1000); only one uid/gid 1000.
  - Absolute image symlinks rewritten to relative targets; hard links
    dereferenced in the archive because Android app storage cannot create hard
    links (toybox tar). Archive is gzip (`rootfs-gate1.tar.gz`) because
    Android's toybox has no zstd applet.
  - Archive: `190,681,942` bytes, SHA-256
    `7647bec4f5e5e3b5529f661af47dcb7c7d0d88a8b0dd81a020ef4ea672bfaf60`.
  - Hook in image: `/usr/lib/libbrazo-hook.so`, build ID
    `60901a89f61ffb4dc139401a1c0dcc03beec5bb3`, SHA-256
    `e4b9412a1078b024bb7eafb956344ca18b0aed5a40cc546b244206ed03884995`.
    Runtime ABI 1, hook ABI 1, minimum app version `0.2.0-gate1`.
  - Glibc loader/libc guard (`image/patch_loader_guard.py` +
    `image/allowed-loaders.json`) patches only the pinned snapshot build:
    - `usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1`: build ID
      `a89ff683f9a61b91b526f4dee198882759196d55`, original SHA-256
      `4071d933…33f0f`, patched SHA-256 `f7a5cf1b…e162`; 2 patches
      (`set_robust_list` ×1 → nop, `rseq` ×1 → ENOSYS).
    - `usr/lib/aarch64-linux-gnu/libc.so.6`: build ID
      `783bfc4aea58d8a1c803fc4066754aa7b328f28e`, original SHA-256
      `ff276a81…90f6`, patched SHA-256 `3b1b796d…4ae3`; 4 patches
      (`set_robust_list` ×2, `clone3` ×1, `rseq` ×1).
    - Unknown build/hash or unexpected patch-site count → `REFUSE:` diagnostic
      and non-zero exit, no file modified.
  - Manifest `out/gate1/manifest.json` (copy in evidence) signed with an
    Ed25519 dev key (private key in gitignored `.toolchain/signing/`, public key
    bundled in the APK); full package list, archive hash/size, file list hash
    (`10,039` regular files), loader guard and upstream pins recorded.
- **Android app** (`dev.fervflow.brazonative`, version `0.2.0-gate1`,
  versionCode 2, minSdk/targetSdk 36, arm64-v8a): Kotlin app layer importing
  the image from the app-specific external files dir, verifying Ed25519
  manifest signature, runtime/hook ABI, hook SHA-256 and both loader/libc
  patched hashes on every launch/command, and running guest commands through
  `libdexec.so` + Ubuntu ld.so + bash with separate stdout/stderr and exit
  status. Debug intent extras (`import`, `command`/`script`, `script_file`,
  `result`) support the automated harness.

## 2. Correctness matrix — 57/57 PASS on device

Full result: [`2026-12-17-gate1-evidence/matrix-result.txt`](2026-12-17-gate1-evidence/matrix-result.txt).
Run inside the guest via the app's `script_file` intent. Coverage:

- **System/tooling:** Ubuntu 26.04 os-release, bash, coreutils, git 2.53,
  Python 3.14.4, Node 22, gcc 15.2, tar/find/gzip, compiling C in the guest.
- **Path mapping:** absolute/relative paths, `..` clamping at guest `/` (does
  not expose `rootfs`/`manifest.json`), usrmerge `/bin -> usr/bin`, absolute
  and relative symlinks inside the guest root, outside symlink blocked,
  `/proc/self/exe` (Python process), `openat2` absolute and relative
  (`RESOLVE_BENEATH`), `O_PATH`, `/bin/bash` and `/usr/bin/env bash` shebangs.
- **Process model:** fork/exec/pipelines, background/wait, exit status 42,
  shell script, `posix_spawn`, libc `execveat` and `fexecve`, signal delivery
  (SIGUSR1 termination) and child exit statuses.
- **IPC/runtime:** Unix socket in guest runtime path, pipes, POSIX shm
  (`shm_open`/mmap and Python `multiprocessing.shared_memory`), SysV shm,
  writable `/tmp` and `/dev/shm`.
- **Environment/identity:** `env -i` clean env (guest variables re-injected, no
  ANDROID_ROOT/BOOTCLASSPATH), PATH/HOME, C.UTF-8 locale, ISO-8859-1 iconv
  conversion, UTC and Europe/Berlin timezone data, uid/gid 1000(brazo),
  `BRAZO_BECOME=root` fake-root (`id -u` = 0) proved not real Android root
  (cannot create `/data/local/tmp/brazo-native-root-probe`), emulated
  `chown` root:root ↔ brazo:brazo via owner table.
- **Static/raw-syscall programs:** `static_c`, `static_go`, `static_rust` all
  start, read guest `/etc/os-release` (Ubuntu 26.04), see guest `/usr/bin/bash`,
  report `/proc/self/exe`/cwd, exec `/bin/true` successfully. First-start disk
  changes recorded (see §3).
- **Blocked-syscall-related:** signal mask empty and SIGHUP/SIGUSR1 defaults on
  launch, pty `termios` tcgetattr/tcsetattr, `memfd_create` + write/read +
  sealing + `/proc/self/fd` link, Python threads (clone fallback), Node runs,
  loader/libc/hook hashes re-checked inside guest.
- **No apt/dpkg/Flatpak operation** was run (per Gate 1); apt/dpkg binaries
  remain part of the Ubuntu base test fixture and are not invoked.

### Static-program first-start disk changes (recorded)

| Binary | Before SHA-256 / xattrs | After first start SHA-256 / xattrs |
|---|---|---|
| `static_c` | `24caba8a…507b` / none | `196e1258…5dde` / `user.brazo.execsites user.brazo.seccomp` |
| `static_go` | `7f65a8fd…628c` / none | `19cc05ec…439b` / `user.brazo.seccomp` |
| `static_rust` | `b3306b6b…a3ba8` / none | `e13f2d17…a4a4c` / `user.brazo.execsites user.brazo.seccomp` |

All three are patched once on disk before their first start (LA writes exec
sites/seccomp xattrs and the Go gosys code); second starts succeed unchanged.
This matches `spikes/gate-1-and-gate-2.md`'s requirement to record which
binary changes and when.

## 3. Glibc/loader guard — fail-closed verified

Runtime tamper tests on the imported image via `run-as` (debug APK), each
followed by a real command and restore:

1. Loader +1 byte → `ERROR=VERIFY_FAILED: loader/libc size mismatch for
   usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1: got=201873 expected=201872
   (build_id=a89ff683…); refusing to launch`, `EXIT=-1`, empty stdout; app
   stayed alive (no crash loop).
2. Same-size single-byte loader change → `ERROR=VERIFY_FAILED: loader/libc
   identity mismatch for usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1:
   sha256=fbd40146…d917 expected patched=f7a5cf1b…e162
   (build_id=a89ff683…); unknown or tampered glibc/loader build; refusing to
   launch`, `EXIT=-1`.
3. libc +1 byte → same fail-closed size mismatch message for `libc.so.6`.
4. Restored files → `echo restored-ok` exits 0 again.

Host test `tests/host/test_loader_guard.sh` also reconstructs the exact
allowlisted 2.43-2ubuntu2.8 originals from the patched image, verifies patching
reproduces the manifest hashes, and verifies a tampered loader is refused with
the `REFUSE:` diagnostic without writing files. `tests/host/test_nofilter_container.sh`
runs the rootfs binaries under the arm64 Ubuntu container without Android's app
seccomp filter (bash/Python/git, termios, memfd, SysV/POSIX shm, all static
programs) and passes. The reference Redmi itself runs the real app seccomp
filter (targetSdk 36), so the on-device matrix is the primary blocked-syscall
check; no separate seccomp simulator was required on this device.

## 4. A/B benchmark vs current Brazo (proot)

**Protocol:** Baseline is the existing Brazo active container
`brazo-debian-testing` on the same Redmi (Debian forky/sid, proot
5.1.107.105, Python 3.14.10, git 2.53.0, gcc 16.2, bash 5.3.15), driven
read-only through `run-as com.termux` + `proot-distro login … --user fer`;
only temporary files under guest `/tmp` were created and then removed. Native
side is Ubuntu 26.04.1 LTS, Python 3.14.4, git 2.53.0, gcc 15.2, bash 5.3.9,
`TracerPid=0`. One warmup per side, then **5 interleaved measured runs**
(alternating baseline/native order), same power/thermal session (tablet
temperature 32.0 °C, battery 78% → 80%). Each run prints raw `RESULT` lines;
raw files are preserved in [`2026-12-17-gate1-evidence/bench/raw/`](2026-12-17-gate1-evidence/bench/raw/).
Spread is `(max−min)/median`.

| Metric | Unit | Baseline median (min–max, spread) | Native median (min–max, spread) | Speedup B/N |
|---|---|---:|---:|---:|
| stat | ns/op | 387030.6 (324714.4–432505.4, 27.9%) | 3193.8 (2958.0–5912.2, 92.5%) | **121.18×** |
| open_read_close | ns/op | 294632.4 (222903.2–404803.1, 61.7%) | 7157.7 (6715.6–7287.9, 8.0%) | **41.16×** |
| launch_true | ns/op | 12.28 ms (8.53–12.47, 32.1%) | 4.43 ms (1.90–5.20, 74.4%) | **2.77×** |
| launch_sh | ns/op | 14.84 ms (10.79–15.26, 30.1%) | 4.62 ms (2.47–5.02, 55.3%) | **3.21×** |
| launch_git | ns/op | 26.18 ms (20.63–27.49, 26.2%) | 11.18 ms (7.93–12.96, 45.0%) | **2.34×** |
| tar | ms | 1422.97 ms (872.62–1907.89, 72.8%) | 42.92 ms (18.59–56.43, 88.2%) | **33.15×** |
| find | ms | 164.87 ms (107.40–176.53, 41.9%) | 28.78 ms (24.42–41.52, 59.4%) | **5.73×** |
| git_status | ms | 602.95 ms (331.92–732.47, 66.4%) | 39.68 ms (24.19–49.81, 64.7%) | **15.20×** |
| python_walk | ms | 923.42 ms (645.41–1170.28, 56.8%) | 108.11 ms (99.39–129.57, 27.9%) | **8.54×** |
| cpu_hash (pure CPU control) | ms | 59.08 ms (49.64–62.31, 21.4%) | 47.85 ms (40.26–58.51, 38.1%) | 1.23× (native 0.81× time) |

All path-heavy operations and process launches improve by ≥2× in the median
(lowest 2.34× for `launch_git`; protocol bar 2×); pure-CPU control shows no
native regression (native was 19% faster than proot in this session, within
the observed run-to-run frequency/scheduler variance—the control was not
pinned to a core). Spreads are high on both sides because tablet CPU frequency
and scheduler vary between runs; medians are clear and every run is kept in the
raw evidence. Summary CSV:
[`2026-12-17-gate1-evidence/bench/results.csv`](2026-12-17-gate1-evidence/bench/results.csv).

## 5. Issues found and fixed during Gate 1

- Renaming `CORTEX_*` → `BRAZO_*` shortened env-var names by one byte while
  Cortex had hard-coded `strncmp`/`memcpy` lengths/offsets; audited and fixed
  every occurrence across hook/exec/gosys (env parsing, exec-bin, gosys
  selector, ids lengths).
- Android's app process blocks SIGQUIT/SIGPIPE/SIGUSR1 and ignores
  SIGHUP/SIGPIPE; `libdexec` now resets the signal mask and default
  dispositions before jumping to the guest loader. Verified in the guest
  (`mask=set()`, SIGHUP/SIGUSR1 default; signals test passes).
- Duplicate gid 1000 (`ubuntu` group still present before `brazo`); base
  group renamed to `brazo`, exactly one uid/gid 1000 asserted at build time.
- `/var/lib/brazo/owners` and `/var/lib/brazo/hardlinks` were mistakenly
  created as directories in the rootfs, breaking non-root emulated `chown`
  (hook mmaps them as files); removed, now created on demand.
- Import compatibility on Android: toybox tar lacks zstd (`-Z` tried to exec
  `zstd`) → gzip archive; Android app storage blocks hardlink creation →
  archive packed with `--hard-dereference`; 151 absolute image symlinks
  rewritten to relative so the kernel resolves them inside the rootfs.
- Dataset package switch: Ubuntu 26.04 base `coreutils` metapackage/rust
  coreutils conflicts with `coreutils-from-gnu`; installed GNU coreutils with
  `--allow-remove-essential coreutils-from-uutils-` and purged rust-coreutils.

## 6. Rollback / failure modes and limitations

- **Image activation is guarded:** import checks manifest signature
  (Ed25519), ABI fields, minimum app version and archive SHA-256/size before
  extracting to `rootfs.staging`; it moves any previous rootfs to
  `rootfs.old`, activates the new one, re-verifies manifest/hook/loader/libc
  hashes, and on failure deletes the new rootfs and restores `rootfs.old`.
  Every command run re-verifies the active image; tampering fails closed with
  a clear diagnostic and does not crash-loop. Previous image rollback is
  therefore available at the Gate 1 dev level; full signed image/update
  management remains WP5.
- **Known limits for this spike:** apt/dpkg binaries exist in the base fixture
  but are not tested/used and package lists are removed; final v1 image will
  remove/disable package management per D4. Debug-only intent extras exist in
  `MainActivity` for the harness (release UX is WP5). Touch/display/Wayland
  are Gate 2. Release signing/manifest key custody is WP5 (dev key is
  gitignored; public key bundled).

## 7. Gate 1 assessment

| Gate 1 exit criterion | Result |
|---|---|
| Correctness matrix (paths, process, IPC, env/identity, static, blocked-syscall-related, guard) | **PASS — 57/57 on Redmi** |
| Path-heavy operations and process launch ≥2× median gain vs Brazo proot | **PASS — 2.34×–121.18×, every metric ≥2×** |
| No pure-CPU regression | **PASS — control 47.85 vs 59.08 ms (native 0.81× time; within variance)** |
| Loader/libc guard fails closed on unknown/tampered build | **PASS — build-time host test + runtime tamper tests** |
| No proot/tracer/apt dependency on hot path | **PASS — guest `TracerPid=0`; native apps on Android kernel; no apt used** |
| Failure modes and rollback understood/documented | **PASS — §3 and §6** |

**Stop point:** Gate 1 complete; Gate 2 (app-hosted Wayland server + nested
Hyprland/Aquamarine) has **not** started. Owner review/approval is requested
before starting Gate 2.
