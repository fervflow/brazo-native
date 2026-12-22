# Sandbox options beyond the stock Android app — Shizuku, fake root, AVF

**Written:** 2026-12-22T13:34:09Z
**Device checked:** Redmi Pad 2 Pro (`flute_global`, Android 16 / API 36,
kernel `6.1.157-android14-11-g78a0a76cd7b7-ab15497637`, unrooted).
**Question:** can Shizuku, Brazo's fake-root mode, or a similar privileged
helper make Zed's bwrap AI sandbox or Firefox's namespace sandbox work locally?

## 1. Local checks on the reference tablet

- Kernel config (`zcat /proc/config.gz` on the device):
  - `CONFIG_NAMESPACES=y`
  - `# CONFIG_USER_NS is not set`
  - `# CONFIG_PID_NS is not set`
- From the guest (`python3` + `ctypes` calling `libc.unshare`):
  `unshare(CLONE_NEWUSER)` returned `-1`, `errno=22` (`EINVAL`).
  From `adb shell`, toybox `unshare -Ur id` likewise fails with
  `unshare: Invalid argument`.
- The hook also blocks `unshare`/`setns` (and `landlock`/`seccomp`) with
  `ENOSYS` for dynamically linked guest programs (`native/hook/hook/privileged.c`)
  and patches static programs to answer the same way; Brazo's
  `BRAZO_BECOME=root` only presents virtual uid/gid/ownership and does not
  change kernel credentials or capabilities.
- Result: user namespaces are **not compiled into this kernel**, not merely
  hidden by one permission. A namespace-based sandbox (bwrap, and the
  namespace layer of Firefox's sandbox) cannot work on the reference device
  even with root or a privileged helper, unless the kernel itself is replaced
  with one built with `CONFIG_USER_NS` (and suitable SELinux policy).

## 2. Shizuku

Source: <https://github.com/RikkaApps/Shizuku-API> (README and
`Shizuku.java`, checked 2026-12-22).

- Shizuku runs a helper process as **shell (uid 2000, `u:r:shell:s0`)** when
  started with ADB, or as **root (uid 0)** only when the device is already
  rooted (Sui/Magisk).
- Its `UserService` / deprecated `newProcess` run code with that shell/root
  identity in a separate process. ADB/shell mode still cannot read another
  app's private data (`/data/user/0/<package>`) and has shell's SELinux
  permissions/capabilities, not root.
- Even if the kernel had user namespaces, a shell-uid bwrap helper would run
  as a different UID/domain from the app and its private home, and would still
  need a working namespace kernel. On the reference tablet
  `CONFIG_USER_NS` is off, so **Shizuku in ADB mode cannot enable bwrap or
  Firefox's namespace sandbox**.
- Shizuku in root mode requires an already-rooted device; that changes the
  product model and is not a path for the unrooted v1 app. It also does not
  remove the kernel `CONFIG_USER_NS` requirement for namespace isolation.

## 3. Brazo fake root (`BRAZO_BECOME=root`)

This is a user-space id/ownership presentation in the hook (uid/gid 1000
reported as 0 for selected tools). It does not grant capabilities, does not
change SELinux credentials, and does not bring back `unshare`/`mount`; it
cannot be used to build a sandbox. Real sandboxing needs the kernel features,
not a different `getuid()` answer.

## 4. Android Virtualization Framework (AVF)

Sources: AOSP `packages/modules/Virtualization` framework README
(`android.system.virtualmachine`), Android 16 release notes (AVF/Linux
terminal/Ferrochrome), checked 2026-12-22.

- AVF can run a real VM (Microdroid payload or a custom Linux image) with its
  own kernel; inside that VM, user namespaces, bwrap and ordinary Linux
  sandboxes work normally.
- The framework API is `@SystemApi` and needs
  `android.permission.MANAGE_VIRTUAL_MACHINE` (and
  `USE_CUSTOM_VIRTUAL_MACHINE` for custom images). Per AOSP documentation,
  Android 14 allowed privileged/preinstalled apps, Android 15 extended it to
  preinstalled apps, and it can be granted to other apps via adb for
  development; it is not a normal sideloadable third-party permission. Vendor
  hardware/hypervisor support (pKVM/AVF) also varies.
- That makes AVF a **possible long-term isolation architecture** (run a Linux
  VM and put agent tool calls or a browser inside it, communicating over
  vsock/Binder), not a drop-in fix for Zed's local bwrap or Firefox's Linux
  sandbox. It would be a large platform/architecture project and first needs
  an AVF capability check on the Redmi.

## 5. Other options

- Custom kernel/ROM with `CONFIG_USER_NS=y` (and SELinux allowing
  `userns_create` for the app/helper) could make unprivileged bwrap work, but
  requires replacing the device kernel and weakens the unrooted stock-device
  target.
- Firefox can still use its **seccomp-BPF-only** reduced sandbox without user
  namespaces (the namespace part is skipped by Mozilla when unavailable); this
  is worth a separate Gate 4 experiment without needing any fake-root helper.
- Zed's Linux sandbox is bwrap/namespace-only upstream, so there is no local
  seccomp-only substitute without upstream support or a remote execution
  target.

## 6. Assessment

| Option | Fixes Zed bwrap | Fixes Firefox namespace sandbox | Verdict |
|---|---|---|---|
| Shizuku (ADB/shell) | No (kernel `CONFIG_USER_NS` off; shell UID/data isolation) | No | Not a solution |
| Shizuku (root) | Only with root and a userns-capable kernel | Same | Requires already-rooted device; out of v1 |
| Brazo fake root | No | No | Presentation only |
| AVF VM | Not locally; could host sandboxed workloads | Same | Real isolation but privileged API/heavy; long-term research only |
| Custom kernel/ROM | Yes if userns enabled | Yes | Breaks stock unrooted target |
| Firefox seccomp-only level | N/A | Partial (seccomp-BPF only) | Worth testing separately |
