#!/usr/bin/env bash
# Build the pinned Ubuntu 26.04 arm64 Gate 4 image:
# Gate 3 daily-driver stack + Gate 4 wvkbd floating keyboard controls and
# updated launcher scripts.
# Outputs (gitignored) under out/gate4/:
#   gate4-rootfs.tar.gz, manifest.json, manifest.json.sig,
#   dev-signing-pub.pem, metadata.json, files.sha256, graphics-sha256.json
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

WORK="${GATE4_WORK:-/var/tmp/brazo-gate4}"
GATE3_WORK="${GATE3_WORK:-/var/tmp/brazo-gate3}"
GATE2_WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$GATE2_WORK/sysroot"
GRAPHICS_STAGE="$GATE2_WORK/stage"
CONTEXT="$WORK/context"
STAGE_DIR="$WORK/rootfs-stage"
ARTIFACTS="$WORK/artifacts"
OUT="$ROOT/out/gate4"
IMAGE_TAG="brazo-native-gate4-rootfs"
IMAGE_ID="gate4.2-20261225a"
UBUNTU_IMAGE="ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd"
SNAPSHOT="20261217T000000Z"
CORTEX_COMMIT="47190a58589dd6b774296a819ad738d71b2add84"
OMNIHOME_GRAPHICS_COMMIT="4371cde0a4f186649c1f20d696ff24eeffcf41ae"

if [[ ! -d "$SYSROOT/usr/include" ]]; then
    echo "==> Sysroot missing; building it with image/gate2/prepare-sysroot.sh"
    "$ROOT/image/gate2/prepare-sysroot.sh"
fi
if [[ ! -f "$GRAPHICS_STAGE/usr/bin/Hyprland" || ! -d "$GRAPHICS_STAGE/opt/brazo/mesa" || "${REBUILD_GRAPHICS:-0}" = 1 ]]; then
    echo "==> Gate 2 graphics runtime missing; building with image/gate2/build-graphics.sh"
    "$ROOT/image/gate2/build-graphics.sh"
fi

mkdir -p "$WORK" "$ARTIFACTS" "$OUT"

fetch() { # name url sha256
    local name="$1" url="$2" sha="$3"
    if [[ ! -f "$ARTIFACTS/$name" ]]; then
        if [[ -f "$GATE3_WORK/artifacts/$name" ]]; then
            cp -f "$GATE3_WORK/artifacts/$name" "$ARTIFACTS/$name"
        fi
    fi
    if [[ ! -f "$ARTIFACTS/$name" ]]; then
        curl -fsSL "$url" -o "$ARTIFACTS/$name.partial"
        echo "$sha  $ARTIFACTS/$name.partial" | sha256sum -c -
        mv "$ARTIFACTS/$name.partial" "$ARTIFACTS/$name"
    fi
    echo "$sha  $ARTIFACTS/$name" | sha256sum -c - >/dev/null
}

echo "==> Fetching pinned Gate 4 artifacts (reusing cached Gate 3 artifacts when present)"
fetch zed-linux-aarch64.tar.gz \
    "https://github.com/zed-industries/zed/releases/download/v1.33.0/zed-linux-aarch64.tar.gz" \
    "c5070589df922cdad12f247d2da66229a79baf648961171fcf6bd4e5b463158f"
fetch firefox_162.0.1~build1_arm64_8f8524c5336089bb39f929c5d95b8732.deb \
    "https://packages.mozilla.org/apt/pool/mozilla/firefox_162.0.1~build1_arm64_8f8524c5336089bb39f929c5d95b8732.deb" \
    "acf108d18997d6cee38e84cbe6d1554c4e6db84d4e3c1d247bc5988c268c4c15"
fetch luciole_1.2.0-1ubuntu1_arm64.deb \
    "https://pkg.noctalia.dev/deb/resolute/luciole_1.2.0-1ubuntu1_arm64.deb" \
    "e4956fc56231379f360637850da1ebcebd7e261cc968cf6e277b908193148388"
fetch fonts-noctalia-tabler_5.8.0-2ubuntu1_all.deb \
    "https://pkg.noctalia.dev/deb/resolute/fonts-noctalia-tabler_5.8.0-2ubuntu1_all.deb" \
    "a85349eb890a30c4a42f7a249f112c2cd7b2fc54e87d1d5a835facdb7beeb6d4"
fetch node-v26.15.1-linux-arm64.tar.xz \
    "https://nodejs.org/dist/v26.15.1/node-v26.15.1-linux-arm64.tar.xz" \
    "47740c479c839dec174bfffccda8207540211c4d33031759fa168472f2fa6420"
fetch mise-v2026.12.14-linux-arm64.tar.gz \
    "https://github.com/jdx/mise/releases/download/v2026.12.14/mise-v2026.12.14-linux-arm64.tar.gz" \
    "c89d1af453f34a5042d274ea84bba4a4ac31f26ef129f1c7ce0a0d86dbb1e648"
fetch JetBrainsMono.zip \
    "https://github.com/ryanoasis/nerd-fonts/releases/download/v3.5.1/JetBrainsMono.zip" \
    "fab782a66f7d3019da64f6572db9fc5d3a4bcb19f9fa13e2d8a62e3693d6396e"
fetch starship-aarch64-unknown-linux-musl.tar.gz \
    "https://github.com/starship/starship/releases/download/v1.28.1/starship-aarch64-unknown-linux-musl.tar.gz" \
    "d75976c3c9dc52da148657e7615ac04f7aa93ae0c87e5c67cd938e252812bdb4"
fetch hyprtoolkit-v0.7.0.tar.gz \
    "https://codeload.github.com/hyprwm/hyprtoolkit/tar.gz/refs/tags/v0.7.0" \
    "7dc82a531537fd068f51110fa49c4cab01f3419d9e2cb8c2c2f2e8c49e26bcde"
fetch xdg-desktop-portal-hyprland-v1.5.0.tar.gz \
    "https://codeload.github.com/hyprwm/xdg-desktop-portal-hyprland/tar.gz/d1467fea8d1895cb7835829c2fbb271a0d37760a" \
    "7ef6fc31785a6794954051e30fe11c0867cb9b216c15a1beac9d0a33bccb87f1"

rm -rf "$CONTEXT"
mkdir -p "$CONTEXT/image" "$CONTEXT/native" "$CONTEXT/licenses" \
    "$CONTEXT/artifacts" "$CONTEXT/stage-extra" "$OUT"
cp -a "$ROOT/image/." "$CONTEXT/image/"
cp -a "$ROOT/native/hook" "$CONTEXT/native/hook"
cp -a "$ROOT/native/exec" "$CONTEXT/native/exec"
for deb in firefox_162.0.1~build1_arm64_8f8524c5336089bb39f929c5d95b8732.deb \
           luciole_1.2.0-1ubuntu1_arm64.deb fonts-noctalia-tabler_5.8.0-2ubuntu1_all.deb; do
    cp -a "$ARTIFACTS/$deb" "$CONTEXT/artifacts/$deb"
done
cp -a "$ARTIFACTS/hyprtoolkit-v0.7.0.tar.gz" \
      "$ARTIFACTS/xdg-desktop-portal-hyprland-v1.5.0.tar.gz" "$CONTEXT/artifacts/"

echo "==> Staging Gate 2 development files for xdg-desktop-portal-hyprland"
DEV="$CONTEXT/gate2-devel/usr"
mkdir -p "$DEV/include" "$DEV/lib/aarch64-linux-gnu/pkgconfig" \
    "$DEV/lib/aarch64-linux-gnu/cmake" "$DEV/share/pkgconfig" \
    "$DEV/share/hyprland-protocols" "$DEV/bin"
cp -a "$GRAPHICS_STAGE/usr/include/." "$DEV/include/"
for pat in 'libhyprutils.so*' 'libhyprgraphics.so*' 'libaquamarine.so*' 'libhyprwire.so*'; do
    # shellcheck disable=SC2086
    cp -a "$GRAPHICS_STAGE"/usr/lib/aarch64-linux-gnu/$pat "$DEV/lib/aarch64-linux-gnu/"
done
cp -a "$GRAPHICS_STAGE"/usr/lib/aarch64-linux-gnu/pkgconfig/{hyprutils,hyprgraphics,aquamarine,hyprwire}.pc \
    "$DEV/lib/aarch64-linux-gnu/pkgconfig/"
cp -a "$SYSROOT/usr/bin/hyprwayland-scanner" "$DEV/bin/"
cp -a "$SYSROOT"/usr/lib/aarch64-linux-gnu/libOpenGL.so* "$DEV/lib/aarch64-linux-gnu/"
cp -a "$SYSROOT/usr/lib/aarch64-linux-gnu/pkgconfig/hyprwayland-scanner.pc" \
    "$DEV/lib/aarch64-linux-gnu/pkgconfig/"
cp -a "$SYSROOT/usr/lib/aarch64-linux-gnu/cmake/hyprwayland-scanner" \
    "$DEV/lib/aarch64-linux-gnu/cmake/"
cp -a "$SYSROOT/usr/share/pkgconfig/hyprland-protocols.pc" "$DEV/share/pkgconfig/"
cp -a "$SYSROOT/usr/share/hyprland-protocols/." "$DEV/share/hyprland-protocols/"
# Runtime libraries of libaquamarine needed when linking the share picker.
DEVX="$CONTEXT/gate2-extra-libs/usr/lib/aarch64-linux-gnu"
mkdir -p "$DEVX"
cp -a "$SYSROOT"/usr/lib/aarch64-linux-gnu/libseat.so* \
      "$SYSROOT"/usr/lib/aarch64-linux-gnu/libinput.so* \
      "$SYSROOT"/usr/lib/aarch64-linux-gnu/libdisplay-info.so* \
      "$SYSROOT"/usr/lib/aarch64-linux-gnu/libmtdev.so* \
      "$SYSROOT"/usr/lib/aarch64-linux-gnu/libevdev.so* \
      "$SYSROOT"/usr/lib/aarch64-linux-gnu/libwacom.so* \
      "$SYSROOT"/usr/lib/aarch64-linux-gnu/libgudev-1.0.so* "$DEVX/"

echo "==> Building patched Gate 4 wvkbd (tablet layouts + floating controls)"
"$ROOT/image/gate4/build-wvkbd.sh"
mkdir -p "$CONTEXT/overlay/usr/bin"
cp -f "$ROOT/out/gate4/native/wvkbd-mobintl" "$CONTEXT/overlay/usr/bin/wvkbd-mobintl"
cp -f "$ROOT/out/gate4/native/wvkbd-COPYING" "$CONTEXT/licenses/wvkbd-COPYING" 2>/dev/null || true
cp -f "$ROOT/out/gate4/native/wvkbd-COPYING_WESTON" "$CONTEXT/licenses/wvkbd-COPYING_WESTON" 2>/dev/null || true

echo "==> Building ScreenCast portal handshake probe"
"$ROOT/tools/build-screencast-probe.sh"
mkdir -p "$CONTEXT/overlay/usr/local/bin"
cp -f "$ROOT/out/gate4/native/brazo-screencast-probe" "$CONTEXT/overlay/usr/local/bin/brazo-screencast-probe"
chmod 0755 "$CONTEXT/overlay/usr/local/bin/brazo-screencast-probe"

echo "==> Pruning Gate 2 graphics stage into runtime overlay"
R="$CONTEXT/stage-runtime"
mkdir -p "$R/usr/bin" "$R/usr/lib/aarch64-linux-gnu" "$R/usr/share" "$R/opt/brazo"
for b in Hyprland hyprland hyprctl start-hyprland; do
    if [[ -e "$GRAPHICS_STAGE/usr/bin/$b" || -L "$GRAPHICS_STAGE/usr/bin/$b" ]]; then
        cp -a "$GRAPHICS_STAGE/usr/bin/$b" "$R/usr/bin/"
    fi
done
for pat in 'libaquamarine.so*' 'libhyprcursor.so*' 'libhyprgraphics.so*' 'libhyprutils.so*' 'libhyprwire.so*'; do
    # shellcheck disable=SC2086
    cp -a "$GRAPHICS_STAGE"/usr/lib/aarch64-linux-gnu/$pat "$R/usr/lib/aarch64-linux-gnu/"
done
for d in hypr hyprland-protocols wayland-sessions xdg-desktop-portal; do
    if [[ -d "$GRAPHICS_STAGE/usr/share/$d" ]]; then
        cp -a "$GRAPHICS_STAGE/usr/share/$d" "$R/usr/share/"
    fi
done
cp -a "$GRAPHICS_STAGE/opt/brazo/mesa" "$R/opt/brazo/"
echo "==> Building Wayland host protocol smoke client"
"$ROOT/image/gate2/build-smoke-client.sh"
mkdir -p "$R/usr/local/bin"
cp -f "$ROOT/out/gate2/native/brazo-wayland-smoke" "$R/usr/local/bin/brazo-wayland-smoke"
chmod 0755 "$R/usr/local/bin/brazo-wayland-smoke"
# Development-only files in the Mesa prefix are not part of the runtime image.
rm -rf "$R/opt/brazo/mesa/include" "$R/opt/brazo/mesa/share/doc" \
    "$R/opt/brazo/mesa/share/man" "$R/opt/brazo/mesa/lib/pkgconfig" \
    "$R/opt/brazo/mesa/lib/cmake" 2>/dev/null || true
find "$R/opt/brazo/mesa" -name '*.a' -delete 2>/dev/null || true

echo "==> Preparing extra runtime stage (Zed, Node, mise)"
EX="$CONTEXT/stage-extra"
mkdir -p "$EX/opt/zed" "$EX/opt/brazo" "$EX/usr/share/applications" \
    "$EX/usr/share/icons/hicolor/512x512/apps" "$EX/usr/share/icons/hicolor/1024x1024/apps"
tar -xzf "$ARTIFACTS/zed-linux-aarch64.tar.gz" -C "$EX/opt/zed"
cp -f "$EX/opt/zed/zed.app/share/applications/dev.zed.Zed.desktop" "$EX/usr/share/applications/"
cp -f "$EX/opt/zed/zed.app/share/icons/hicolor/512x512/apps/zed.png" \
    "$EX/usr/share/icons/hicolor/512x512/apps/zed.png"
cp -f "$EX/opt/zed/zed.app/share/icons/hicolor/1024x1024/apps/zed.png" \
    "$EX/usr/share/icons/hicolor/1024x1024/apps/zed.png"
tar -xJf "$ARTIFACTS/node-v26.15.1-linux-arm64.tar.xz" -C "$EX/opt/brazo"
mv "$EX/opt/brazo/node-v26.15.1-linux-arm64" "$EX/opt/brazo/node"
tar -xzf "$ARTIFACTS/mise-v2026.12.14-linux-arm64.tar.gz" -C "$EX/opt/brazo"
mkdir -p "$EX/usr/local/bin"
tar -xzf "$ARTIFACTS/starship-aarch64-unknown-linux-musl.tar.gz" -C "$EX/usr/local/bin" starship
chmod 0755 "$EX/usr/local/bin/starship"
python3 - "$ARTIFACTS/JetBrainsMono.zip" "$EX/usr/share/fonts/truetype/JetBrainsMonoNerdFont" "$EX/usr/share/doc/brazo-native" <<'PY'
import os, sys, zipfile
archive, dest, lic_dest = sys.argv[1:]
wanted = {
    "JetBrainsMonoNerdFont-Regular.ttf",
    "JetBrainsMonoNerdFont-Bold.ttf",
    "JetBrainsMonoNerdFont-Italic.ttf",
    "JetBrainsMonoNerdFont-BoldItalic.ttf",
}
os.makedirs(dest, exist_ok=True)
os.makedirs(lic_dest, exist_ok=True)
with zipfile.ZipFile(archive) as z:
    names = set(z.namelist())
    for name in sorted(wanted):
        if name not in names:
            raise SystemExit(f"missing font {name} in {archive}")
        with z.open(name) as src, open(os.path.join(dest, name), "wb") as out:
            out.write(src.read())
    with z.open("OFL.txt") as src, open(os.path.join(lic_dest, "JetBrainsMono-OFL.txt"), "wb") as out:
        out.write(src.read())
print("staged JetBrainsMono Nerd Font (4 faces)")
PY

echo "==> Recording graphics runtime hashes"
python3 - "$R" "$OUT/graphics-sha256.json" <<'PY'
import hashlib, json, os, sys
root, out = sys.argv[1], sys.argv[2]
items = {}
for dirpath, dirnames, filenames in os.walk(root):
    for name in sorted(filenames):
        path = os.path.join(dirpath, name)
        if os.path.islink(path) or not os.path.isfile(path):
            continue
        rel = "/" + os.path.relpath(path, root)
        h = hashlib.sha256()
        with open(path, "rb") as f:
            for chunk in iter(lambda: f.read(1 << 20), b""):
                h.update(chunk)
        items[rel] = {"sha256": h.hexdigest(), "size": os.path.getsize(path)}
with open(out, "w", encoding="utf-8") as f:
    json.dump(items, f, indent=2, sort_keys=True)
    f.write("\n")
print(f"hashed {len(items)} graphics runtime files")
PY

echo "==> Assembling licence/notice files"
cp -f "$ROOT/LICENSE" "$CONTEXT/licenses/LICENSE"
cp -f "$ROOT/image/gate2/sources.json" "$CONTEXT/licenses/gate2-sources.json"
cp -f "$ROOT/image/gate3/sources.json" "$CONTEXT/licenses/gate3-sources.json"
cp -f "$ROOT/image/gate4/sources.json" "$CONTEXT/licenses/sources.json"
cp -f "$ROOT/image/gate3/licenses/starship-LICENSE" "$CONTEXT/licenses/starship-LICENSE"
cp -f "$ROOT/image/gate3/licenses/hyprtoolkit-LICENSE" "$CONTEXT/licenses/hyprtoolkit-LICENSE"
cp -f "$ROOT/image/gate3/licenses/xdg-desktop-portal-hyprland-LICENSE" "$CONTEXT/licenses/xdg-desktop-portal-hyprland-LICENSE"
cp -f "$EX/opt/zed/zed.app/licenses.md" "$CONTEXT/licenses/zed-licenses.md"
cp -f "$EX/opt/brazo/node/LICENSE" "$CONTEXT/licenses/node-LICENSE" 2>/dev/null || true
cp -f "$EX/opt/brazo/mise/LICENSE" "$CONTEXT/licenses/mise-LICENSE" 2>/dev/null || true
if [[ -f "$ROOT/third_party/cortex/README.md" ]]; then
    cp -f "$ROOT/third_party/cortex/README.md" "$CONTEXT/licenses/cortex-hook-NOTICE.md"
fi
if [[ -f "$ROOT/third_party/cortex/LICENSE" ]]; then
    cp -f "$ROOT/third_party/cortex/LICENSE" "$CONTEXT/licenses/cortex-Apache-2.0-LICENSE"
fi
if [[ -f "$ROOT/third_party/omnihome-graphics/README.md" ]]; then
    cp -f "$ROOT/third_party/omnihome-graphics/README.md" "$CONTEXT/licenses/omnihome-graphics-NOTICE.md"
fi
if [[ -f "$ROOT/third_party/omnihome-graphics/LICENSE" ]]; then
    cp -f "$ROOT/third_party/omnihome-graphics/LICENSE" "$CONTEXT/licenses/omnihome-graphics-MIT-LICENSE"
fi
for src_lic in "$GATE2_WORK/sources/hyprland/LICENSE" "$GATE2_WORK/sources/aquamarine/LICENSE" \
               "$GATE2_WORK/sources/mesa/LICENSE" "$GATE2_WORK/sources/hyprwire/LICENSE"; do
    if [[ -f "$src_lic" ]]; then
        name="$(basename "$(dirname "$src_lic")")-LICENSE"
        cp -f "$src_lic" "$CONTEXT/licenses/$name"
    fi
done
cat > "$CONTEXT/licenses/NOTICE.md" <<'EOF'
# Brazo Native Gate 4 image — component notices

Brazo Native is licensed under GPL-3.0-only (see LICENSE).

The image bundles or links the following components:

- Brazo Native hook and exec runner, derived from Cortex
  (https://github.com/ssfuisu/cortex, Apache-2.0); notices and modification
  list in cortex-hook-NOTICE.md and cortex-Apache-2.0-LICENSE.
- Hyprland 0.57.2 (BSD-3-Clause) and Aquamarine 0.16.0 (BSD-3-Clause), built
  with Android patches from Omnihome
  (https://github.com/omacom-org/omnihome at
  4371cde0a4f186649c1f20d696ff24eeffcf41ae, MIT); see
  omnihome-graphics-NOTICE.md. Our additional libstdc++ 15 compatibility patch
  is recorded in image/gate2/patches/hyprland-ubuntu-compat.patch; our local
  SHM presentation fix is recorded in
  image/gate2/patches/hyprland-shm-buffer-fix.patch.
- hyprutils 0.14.4, hyprgraphics 0.7.0, hyprcursor 0.1.14,
  hyprwayland-scanner 0.4.6, hyprwire 0.3.1, hyprland-protocols 0.8.0
  (BSD-3-Clause), glaze 9.1.0 (MIT), wayland-protocols 1.50 (MIT),
  udis86 (BSD-2-Clause), Mesa 27.0.0-devel from
  lfdevs/mesa-for-android-container (MIT).
- Zed 1.33.0 official arm64 Linux build (GPL-3.0; license text in
  zed-licenses.md; source URL and checksum in sources.json).
- Mozilla Firefox 162.0.1~build1 arm64 package (MPL-2.0; package copyright and
  notices under /usr/lib/firefox and /usr/share/doc/firefox).
- Luciole 1.2.0-1ubuntu1 arm64 package and fonts-noctalia-tabler 5.8.0-2ubuntu1
  from the Noctalia repository (MIT; license under /usr/share/licenses/luciole
  and in sources.json).
- Node.js 26.15.1 (MIT; node-LICENSE), mise 2026.12.14 (MIT; mise-LICENSE),
  pnpm 12.30.1 (MIT), opencode-ai 1.19.6 (MIT), Playwright 1.66.1 (Apache-2.0)
  and its bundled Chromium browser; JetBrainsMono Nerd Font 3.5.1 (SIL OFL
  1.1; JetBrainsMono-OFL.txt); Starship 1.28.1 (ISC; starship-LICENSE).
- xdg-desktop-portal-hyprland 1.5.0 and hyprtoolkit 0.7.0 (BSD-3-Clause;
  xdg-desktop-portal-hyprland-LICENSE and hyprtoolkit-LICENSE), built from
  pinned sources for Hyprland 0.57.2; PipeWire 1.6.2, WirePlumber 0.5.13,
  grim 1.4.0 and slurp 1.6.0 from the Ubuntu snapshot.
- wvkbd 0.15 (GPL-3.0-only; wvkbd-COPYING) with Gate 3 tablet layouts and
  Gate 4 floating-controls patches (image/gate3/patches and
  image/gate4/patches).
- The user shell layer `fervflow/dotfiles` is external and cloned into the
  persistent home by `brazo-dotfiles` (not vendored in the image or repo).
- Ubuntu 26.04 packages from the 20261217T000000Z snapshot retain their own
  licences and copyright files under /usr/share/doc.

Exact source URLs, commits and SHA-256 pins: sources.json,
gate3-sources.json and gate2-sources.json.
EOF

echo "==> Building Gate 4 rootfs image (linux/arm64)"
docker build --platform linux/arm64 \
    -f "$ROOT/image/gate4/Dockerfile" \
    --target rootfs \
    -t "$IMAGE_TAG" \
    "$CONTEXT"

echo "==> Exporting rootfs"
CID="$(docker create --platform linux/arm64 "$IMAGE_TAG" true)"
cleanup() { docker rm -f "$CID" >/dev/null 2>&1 || true; }
trap cleanup EXIT
docker cp "$CID:/etc/brazo/metadata.json" "$OUT/metadata.json"
docker export "$CID" > "$WORK/rootfs-export.tar"
cleanup
trap - EXIT
rm -rf "$STAGE_DIR"
mkdir -p "$STAGE_DIR"
tar -xf "$WORK/rootfs-export.tar" -C "$STAGE_DIR"
rm -f "$WORK/rootfs-export.tar"

echo "==> Applying boot etc files and symlink normalisation"
if [[ -d "$STAGE_DIR/etc/brazo/rootfs-etc" ]]; then
    cp -f "$STAGE_DIR/etc/brazo/rootfs-etc/hostname" "$STAGE_DIR/etc/hostname"
    cp -f "$STAGE_DIR/etc/brazo/rootfs-etc/hosts" "$STAGE_DIR/etc/hosts"
    cp -f "$STAGE_DIR/etc/brazo/rootfs-etc/resolv.conf" "$STAGE_DIR/etc/resolv.conf"
    rm -rf "$STAGE_DIR/etc/brazo/rootfs-etc"
fi
chmod 0644 "$STAGE_DIR/etc/hostname" "$STAGE_DIR/etc/hosts" "$STAGE_DIR/etc/resolv.conf"
chmod 0755 "$STAGE_DIR/usr/local/bin/brazo-session" "$STAGE_DIR/usr/local/bin/brazo-session-stop" \
    "$STAGE_DIR/usr/local/bin/brazo-clipboard-bridge" "$STAGE_DIR/usr/local/bin/brazo-osk-toggle" \
    "$STAGE_DIR/usr/local/bin/firefox" "$STAGE_DIR/usr/local/bin/zed" \
    "$STAGE_DIR/usr/local/bin/brazo-osk-config" \
    "$STAGE_DIR/usr/local/bin/brazo-session-sync-env" \
    "$STAGE_DIR/usr/local/bin/brazo-dotfiles" "$STAGE_DIR/usr/local/bin/brazo-help"
chmod 0644 "$STAGE_DIR/etc/brazo/hypr/hyprland.lua" \
    "$STAGE_DIR/etc/xdg/xdg-desktop-portal/hyprland-portals.conf"
python3 - "$STAGE_DIR" <<'PY'
import os, sys
stage = sys.argv[1]
host_prefixes = ("/proc/", "/dev/", "/sys/", "/data/", "/sdcard/", "/storage/",
                 "/system/", "/vendor/", "/apex/", "/product/", "/odm/", "/oem/",
                 "/linkerconfig", "/config")
converted = 0
for dirpath, dirnames, filenames in os.walk(stage):
    for name in dirnames + filenames:
        full = os.path.join(dirpath, name)
        if not os.path.islink(full):
            continue
        target = os.readlink(full)
        if not target.startswith("/") or target.startswith(host_prefixes):
            continue
        rel_target = target.lstrip("/")
        rel_link = os.path.relpath(full, stage)
        parent = os.path.dirname(rel_link) or "."
        new_target = os.path.relpath(rel_target, parent)
        os.unlink(full)
        os.symlink(new_target, full)
        converted += 1
print(f"converted {converted} absolute symlinks to relative")
PY

for req in usr/bin/Hyprland usr/lib/aarch64-linux-gnu/libaquamarine.so.15 \
           opt/brazo/mesa/lib/libEGL.so.1 usr/local/bin/brazo-session usr/local/bin/brazo-session-sync-env \
           etc/brazo/hypr/hyprland.lua usr/lib/libbrazo-hook.so \
           usr/local/bin/firefox usr/lib/firefox/firefox \
           usr/bin/luciole usr/local/bin/zed opt/zed/zed.app/bin/zed \
           usr/local/bin/node opt/brazo/node/bin/node \
           usr/local/bin/mise opt/brazo/mise/bin/mise \
           usr/local/bin/pnpm usr/local/bin/opencode usr/local/bin/playwright \
           usr/bin/pulseaudio usr/bin/gnome-keyring-daemon \
           usr/bin/wvkbd-mobintl usr/local/bin/brazo-dotfiles usr/local/bin/brazo-help \
           usr/local/bin/brazo-screencast-probe usr/local/bin/brazo-display-apply \
           usr/local/bin/starship usr/bin/eza usr/bin/zoxide \
           usr/libexec/xdg-desktop-portal-hyprland usr/bin/hyprland-share-picker \
           usr/share/dbus-1/services/org.freedesktop.impl.portal.desktop.hyprland.service \
           usr/share/xdg-desktop-portal/portals/hyprland.portal \
           usr/bin/pipewire usr/bin/wireplumber usr/bin/grim usr/bin/slurp \
           usr/share/doc/brazo-native/keyboard-shortcuts.md \
           usr/share/fonts/truetype/JetBrainsMonoNerdFont/JetBrainsMonoNerdFont-Regular.ttf \
           usr/libexec/xdg-desktop-portal usr/libexec/xdg-desktop-portal-gtk; do
    if [[ ! -e "$STAGE_DIR/$req" ]]; then
        echo "error: expected runtime file missing from image: /$req" >&2
        exit 1
    fi
done
if ! find "$STAGE_DIR/opt/brazo/ms-playwright" -type f \( -name chrome -o -name headless_shell \) 2>/dev/null | grep -q .; then
    echo "error: Playwright Chromium browser missing from image" >&2
    exit 1
fi


echo "==> Hashing rootfs files"
(
    cd "$STAGE_DIR"
    find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
) > "$OUT/files.sha256"
FILE_COUNT="$(wc -l < "$OUT/files.sha256")"
FILES_SHA="$(sha256sum "$OUT/files.sha256" | awk '{print $1}')"
echo "hashed $FILE_COUNT regular files (list sha256 $FILES_SHA)"

echo "==> Packing rootfs archive"
ARCHIVE="$OUT/gate4-rootfs.tar.gz"
rm -f "$ARCHIVE"
tar --numeric-owner --owner=0 --group=0 --hard-dereference -C "$STAGE_DIR" -cf - . | gzip -6 -c > "$ARCHIVE"
ARCHIVE_SHA="$(sha256sum "$ARCHIVE" | awk '{print $1}')"
ARCHIVE_SIZE="$(stat -c %s "$ARCHIVE")"
echo "archive $ARCHIVE ($ARCHIVE_SIZE bytes, sha256 $ARCHIVE_SHA)"

echo "==> Generating manifest"
python3 - "$ROOT" "$OUT" "$IMAGE_ID" "$UBUNTU_IMAGE" "$SNAPSHOT" "$CORTEX_COMMIT" \
    "$OMNIHOME_GRAPHICS_COMMIT" "$ARCHIVE" "$ARCHIVE_SHA" "$ARCHIVE_SIZE" \
    "$FILE_COUNT" "$FILES_SHA" <<'PY'
import datetime, json, os, sys
(root, out, image_id, ubuntu_image, snapshot, cortex_commit, omnihome_commit,
 archive, arch_sha, arch_size, file_count, files_sha) = sys.argv[1:]
with open(os.path.join(out, "metadata.json"), encoding="utf-8") as f:
    meta = json.load(f)
with open(os.path.join(root, "image/gate4/sources.json"), encoding="utf-8") as f:
    sources = json.load(f)
with open(os.path.join(root, "image/gate3/sources.json"), encoding="utf-8") as f:
    g3sources = json.load(f)
with open(os.path.join(root, "image/gate2/sources.json"), encoding="utf-8") as f:
    g2sources = json.load(f)
with open(os.path.join(out, "graphics-sha256.json"), encoding="utf-8") as f:
    graphics_hashes = json.load(f)

g2 = g2sources["components"]
g3 = g3sources["components"]
g4 = sources["components"]
manifest = {
    "format": 1,
    "image_id": image_id,
    "human_version": "Brazo Native Gate 4.2 image (Ubuntu 26.04.1 LTS arm64, Hyprland 0.57.2 + Aquamarine 0.16.0 Android patch + local SHM presentation fix, Mesa 27.0.0-devel kgsl, Zed 1.33.0, Firefox 162.0.1, Luciole 1.2.0, floating wvkbd controls, live output resolution/scale)",
    "build_date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "architecture": "arm64-v8a",
    "runtime_abi": 1,
    "hook_abi": meta["hook"]["abi"],
    "min_app_version": "0.6.0-gate4.1",
    "ubuntu_image": ubuntu_image,
    "package_source": {
        "type": "ubuntu-snapshot",
        "url": f"https://snapshot.ubuntu.com/ubuntu/{snapshot}/",
        "snapshot": snapshot,
    },
    "os_release": meta["os_release"],
    "glibc_packages": meta["glibc_packages"],
    "loader_guard": meta["loader_guard"],
    "hook": meta["hook"],
    "packages": meta["packages"],
    "package_count": meta["package_count"],
    "archive": {
        "filename": os.path.basename(archive),
        "sha256": arch_sha,
        "size": int(arch_size),
    },
    "files": {
        "list": "files.sha256",
        "sha256": files_sha,
        "entries": int(file_count),
    },
    "graphics": {
        "hyprland": g2["hyprland"]["version"],
        "hyprland_upstream_sha": g2["hyprland"]["upstream_sha"],
        "hyprland_patch_sha256": g2["hyprland"]["patch_sha256"],
        "hyprland_local_patch_sha256": g2["hyprland"]["local_patch_sha256"],
        "aquamarine": g2["aquamarine"]["version"],
        "aquamarine_patch_sha256": g2["aquamarine"]["patch_sha256"],
        "mesa": g2["mesa-android"],
        "wayland_protocols": g2["wayland-protocols"]["version"],
        "presentation": "shm-copy",
        "runtime_hashes": "graphics-sha256.json",
        "runtime_file_count": len(graphics_hashes),
    },
    "gate3": {
        "zed": g3["zed"],
        "firefox": g3["firefox"],
        "luciole": g3["luciole"],
        "fonts_noctalia_tabler": g3["fonts-noctalia-tabler"],
        "node": g3["node"],
        "mise": g3["mise"],
        "pnpm": g3["pnpm"],
        "opencode": g3["opencode"],
        "playwright": g3["playwright"],
        "jetbrains_mono_nerd_font": g3["jetbrains-mono-nerd-font"],
        "starship": g3["starship"],
        "xdg_desktop_portal_hyprland": g3["xdg-desktop-portal-hyprland"],
        "hyprtoolkit": g3["hyprtoolkit"],
        "dotfiles_external": g3["dotfiles"],
    },
    "gate4": {
        "wvkbd": g4["wvkbd"],
    },
    "gate41": {
        "display_mode": {
            "description": "Output resolution presets and Hyprland monitor scale via BRAZO_HOST_RUN/display.conf",
            "resolution_presets": ["2560x1600", "2240x1400", "1920x1200", "1600x1000", "1280x800", "960x600"],
            "scale_presets": [1.0, 1.25, 1.3333334, 1.6, 2.0],
        },
    },
    "upstream_pins": {
        "cortex": {
            "url": "https://github.com/ssfuisu/cortex",
            "commit": cortex_commit,
            "release": "1.30.7",
            "license": "Apache-2.0",
        },
        "omnihome_graphics": {
            "url": "https://github.com/omacom-org/omnihome",
            "commit": omnihome_commit,
            "license": "MIT",
        },
        "ubuntu_base_image": ubuntu_image,
        "ubuntu_snapshot": snapshot,
        "glibc": meta["glibc_packages"],
        "components": {**g2, **g4},
    },
    "patches": {
        "loader_guard_allowlist": "image/allowed-loaders.json",
        "patch_script": "image/patch_loader_guard.py",
        "hook_modifications": "third_party/cortex/README.md",
        "hyprland_omnihome_android": "image/gate2/patches/hyprland.patch",
        "aquamarine_omnihome_android": "image/gate2/patches/aquamarine.patch",
        "hyprland_libstdcxx_compat": "image/gate2/patches/hyprland-ubuntu-compat.patch",
        "hyprland_shm_buffer_fix": "image/gate2/patches/hyprland-shm-buffer-fix.patch",
        "graphics_build_script": "image/gate2/build-graphics.sh",
        "gate2_sources_pins": "image/gate2/sources.json",
        "gate3_build_script": "image/gate3/build-image.sh",
        "gate3_sources_pins": "image/gate3/sources.json",
        "gate4_build_script": "image/gate4/build-image.sh",
        "gate4_sources_pins": "image/gate4/sources.json",
        "wvkbd_gate3_tablet_layouts": "image/gate3/patches/wvkbd-tablet-layouts.patch",
        "wvkbd_gate4_floating_controls": "image/gate4/patches/wvkbd-floating-controls.patch",
    },
    "signature": {
        "alg": "Ed25519",
        "file": "manifest.json.sig",
        "public_key": "dev-signing-pub.pem",
    },
}
with open(os.path.join(out, "manifest.json"), "w", encoding="utf-8") as f:
    json.dump(manifest, f, indent=2, sort_keys=True)
    f.write("\n")
print("wrote manifest.json")
PY

echo "==> Signing manifest with dev Ed25519 key"
SIGN_DIR="$ROOT/.toolchain/signing"
mkdir -p "$SIGN_DIR"
KEY="$SIGN_DIR/brazo-dev-ed25519.pem"
if [[ ! -f "$KEY" ]]; then
    openssl genpkey -algorithm ED25519 -out "$KEY"
    chmod 0600 "$KEY"
    echo "generated dev signing key at $KEY (gitignored)"
fi
openssl pkey -in "$KEY" -pubout -out "$OUT/dev-signing-pub.pem" >/dev/null 2>&1
openssl pkeyutl -sign -rawin -inkey "$KEY" -in "$OUT/manifest.json" -out "$OUT/manifest.json.sig"
cp -f "$OUT/manifest.json" "$OUT/gate4-manifest.json"
cp -f "$OUT/manifest.json.sig" "$OUT/gate4-manifest.json.sig"

echo "Image build complete:"
ls -lh "$OUT/gate4-rootfs.tar.gz" "$OUT/manifest.json" "$OUT/manifest.json.sig" \
    "$OUT/dev-signing-pub.pem" "$OUT/graphics-sha256.json"
