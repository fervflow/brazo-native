# Host and tablet setup

**Checked:** 2026-12-17T15:59:48Z on the development machine and with `adb`.
**Purpose:** record what is already available, what the implementing agent will
provision, and what still needs the owner. No root, bootloader unlock or changes
to the existing `brazo/` install are required.

## 1. Current state

### Host

| Tool / capability | State on 2026-12-17 |
|---|---|
| Host | x86_64, Omarchy, 64 GB free on the workspace filesystem |
| Docker | 29.10.1, usable; `qemu-aarch64` binfmt registered; buildx supports `linux/arm64` |
| Podman | installed |
| adb | installed (`1.0.41`, platform-tools 37.0.0p1) |
| GitHub CLI | authenticated as `fervflow` with repo/workflow scopes |
| Java | Temurin 27.0.1.1 via mise |
| JDK 21 | not installed; available through mise (latest checked: 21.0.13.1+2.0.LTS) |
| Node / pnpm | available via mise; pnpm 10/12 available |
| Python, CMake, Clang/GCC, zstd, qemu-aarch64-static | installed |
| Android SDK / NDK | **not installed**, no `.toolchain/` yet, no `ANDROID_HOME`/`ANDROID_SDK_ROOT` set |
| Global Gradle | not installed (the project will use its own Gradle wrapper) |
| Meson / Ninja | not installed on host (install inside the arm64 image build container) |
| Rust / Go | not installed on host (not needed by the v1 host app or hook; install project-locally or in the container only if a component requires them) |

### Tablet (verified with adb, 2026-12-17 15:59 UTC)

| Property | Value |
|---|---|
| Connection | **Wireless adb, connected and authorized**: `192.168.1.9:5555` |
| `adb devices -l` | `192.168.1.9:5555 device product:flute_global model:25099RP13G device:flute` |
| Model | 25099RP13G (Redmi Pad 2 Pro, `flute`) |
| Android | 16 (API 36), build `OS3.0.304.0.WPWMIXM` |
| ABI | `arm64-v8a` |
| `settings_enable_monitor_phantom_procs` | `false` |

The wireless serial/IP can change; always use `adb devices -l` as the source of
truth. At preparation time no USB cable was attached and none is required.

## 2. Already approved for the implementing agent

- The project root is `brazo-native/`; put all generated code, build artifacts
  and context here.
- Provision the Android SDK/NDK and other project-local tools under
  `brazo-native/.toolchain/` (gitignored). No Android Studio or global SDK
  install is needed.
- Use `mise` for Java/other mise-managed tools. Current global Java is 27; if
  the selected Android Gradle Plugin needs a supported LTS JDK, install and pin
  JDK 21 (for example in `brazo-native/.mise.toml`) instead of changing the
  user's global Java 27.
- Initialise `brazo-native/` as a GPL-3.0 git repository. A remote GitHub repo
  is not required to start; `gh` is authenticated if one is wanted later.
- Use Docker with arm64 binfmt for the Ubuntu 26.04 image build; put
  Meson/Ninja/Rust/Go/etc. inside the build container.

## 3. Still needing owner involvement

- **Android SDK licence acceptance.** Downloading Google's command-line tools
  does not require accepting the SDK licences, but installing `platforms;android-36`,
  build-tools and the NDK through `sdkmanager` does. The owner needs to accept
  the prompts once (interactive `sdkmanager --licenses`) or explicitly authorize
  the agent to accept them in the project-local SDK.
- **On-device install confirmations.** HyperOS may show an install confirmation
  or refuse plain `adb install`. If that happens, use `adb push` into
  `/data/local/tmp` plus the on-device `pm install` path and ask the owner to
  confirm on the tablet.
- **Unlock the tablet** if the screen is locked when an install or UI test needs
  it. Wireless adb is already paired and authorized.

No further host installation is required from the owner.

## 4. Tablet settings — current status and later steps

Verified already in effect:

- Developer options enabled.
- Wireless debugging paired and authorized for this host.
- Disable child process restrictions enabled
  (`settings_enable_monitor_phantom_procs = false`).

After Brazo Native is installed, recommend to the owner:

- Settings → Apps → Brazo Native → Battery → **Unrestricted** (and background
  activity if HyperOS exposes it).
- Developer options → **Stay awake** while charging during long test sessions.
- Leave the existing Termux/Brazo install alone; Brazo Native uses a separate
  package ID and does not replace it.

If the wireless connection drops, reconnect from the tablet's Wireless debugging
screen (`adb pair` then `adb connect <ip>:<port>`) or use USB debugging. The
existing Termux/Brazo installation must not be modified.

## 5. Verification commands

```bash
adb devices -l
# expected: <wireless-or-usb-serial>  device  product:flute_global model:25099RP13G device:flute
adb shell getprop ro.build.version.sdk
# expected: 36
adb shell getprop ro.product.cpu.abi
# expected: arm64-v8a
adb shell settings get global settings_enable_monitor_phantom_procs
# expected: false
```

Host checks after provisioning:

```bash
brazo-native/.toolchain/android-sdk/cmdline-tools/latest/bin/sdkmanager --version
java -version
docker run --rm --platform linux/arm64 ubuntu:26.04 uname -m
# expected: aarch64
```

## 6. Start sequence

1. Agent scaffolds WP0 (`brazo-native/android/`, `native/`, `image/`, `tools/`)
   and provisions the project-local SDK/NDK and JDK as needed.
2. Empty debug APK builds and installs on the wirelessly connected Redmi.
3. Gate 1 starts: pinned Ubuntu 26.04 test image, Cortex-derived hook and
   `libdexec.so`, correctness matrix, benchmark against current Brazo.
4. Gate 2 starts only after Gate 1 passes.
