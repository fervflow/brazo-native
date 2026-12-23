# Firefox seccomp-only reduced sandbox — Gate 4 experiment

**Written:** 2026-12-23T23:39:46Z
**Device:** Redmi Pad 2 Pro, Android 16 / API 36, `arm64-v8a`, image
`gate4-20261223a`, APK `0.5.0-gate4`.
**Question:** can Firefox use a seccomp-BPF-only reduced content sandbox on the
unrooted Android guest (where `CONFIG_USER_NS` is unavailable) without the
current `MOZ_DISABLE_CONTENT_SANDBOX=1` wrapper flag?

## Method and result

- **Headless page render** with
  `env -u MOZ_DISABLE_CONTENT_SANDBOX MOZ_ENABLE_WAYLAND=1 MOZ_SHM_NO_SEALS=1
  MOZ_DISABLE_GMP_SANDBOX=1 MOZ_DISABLE_RDD_SANDBOX=1
  MOZ_DISABLE_SOCKET_PROCESS_SANDBOX=1 /usr/lib/firefox/firefox --headless
  --no-remote --profile <tmp> --screenshot <png> data:text/html,...`:
  rc 0, 12,057-byte PNG rendered (`headless-page.png`); log showed
  `Sandbox: Couldn't list /dev` but no crash. 8 fork-server/content processes
  were present.
- **GUI Wayland launch** with the same environment on a temporary profile
  loaded `file:///tmp/...`; window `class: firefox` mapped and the page
  rendered behind the first-run welcome dialog (`gui-page.png`); log showed
  `WARNING: Glycin running without sandbox.` and `[pid] Sandbox: Couldn't list
  /dev`.
- **Seccomp status check** while the GUI content processes were alive:
  parent and all fork-server/content processes showed `Seccomp: 2`,
  `Seccomp_filters: 1` — exactly the same single inherited Android app filter
  count as plain guest shell processes, **not** an additional Firefox filter
  (`process-filters.txt`).
- **Cause:** the Cortex-derived Brazo hook deliberately returns `ENOSYS` for
  `seccomp()` (`native/hook/hook/privileged.c`, allowed operation check then
  `errno = ENOSYS`). A direct guest probe confirms `seccomp` syscall
  (`arm64 __NR_seccomp = 277`) returns `-1`, `errno=38` (`seccomp-syscall.txt`).
  Firefox logs sandbox policy decisions (`MOZ_SANDBOX_LOGGING=1`) but cannot
  install a seccomp filter in the content process, so pages simply run without
  the filter.

## Conclusion

Unsetting `MOZ_DISABLE_CONTENT_SANDBOX` does not crash Firefox on this image,
but it provides **no seccomp sandbox gain**: the hook blocks the `seccomp()`
syscall and the content processes remain at the base filter count. Keep the
existing sandbox-disabled wrapper flags and the documented limitation. A real
Firefox reduced sandbox would require allowing `seccomp()` in the hook (a
separate security review and image change, not part of Gate 4).

Evidence: `research/2026-12-23-gate4-evidence/firefox-seccomp/`.
