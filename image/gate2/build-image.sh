#!/usr/bin/env bash
# Build the pinned Ubuntu 26.04 arm64 Gate 2 image (Hyprland 0.57.2 +
# Aquamarine 0.16.0 Android patch + Mesa kgsl + Kitty/fuzzel/wvkbd/Xwayland)
# and its signed manifest. Outputs (gitignored) under out/gate2/:
#   gate2-rootfs.tar.gz, manifest.json, manifest.json.sig,
#   dev-signing-pub.pem, metadata.json, files.sha256, graphics-sha256.json
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

WORK="${GATE2_WORK:-/var/tmp/brazo-gate2}"
SYSROOT="$WORK/sysroot"
STAGE="$WORK/stage"
CONTEXT="$WORK/context"
STAGE_DIR="$WORK/rootfs-stage"
OUT="$ROOT/out/gate2"
IMAGE_TAG="brazo-native-gate2-rootfs"
IMAGE_ID="gate2-20261217"
UBUNTU_IMAGE="ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd"
SNAPSHOT="20261217T000000Z"
CORTEX_COMMIT="47190a58589dd6b774296a819ad738d71b2add84"
OMNIHOME_GRAPHICS_COMMIT="4371cde0a4f186649c1f20d696ff24eeffcf41ae"

if [[ ! -d "$SYSROOT/usr/include" ]]; then
    echo "==> Sysroot missing; building it with image/gate2/prepare-sysroot.sh"
    "$ROOT/image/gate2/prepare-sysroot.sh"
fi
if [[ ! -f "$STAGE/usr/bin/Hyprland" || ! -d "$STAGE/opt/brazo/mesa" || "${REBUILD_GRAPHICS:-0}" = 1 ]]; then
    echo "==> Graphics runtime missing; building with image/gate2/build-graphics.sh"
    "$ROOT/image/gate2/build-graphics.sh"
fi

rm -rf "$CONTEXT"
mkdir -p "$CONTEXT/image" "$CONTEXT/native" "$CONTEXT/licenses" "$OUT"
cp -a "$ROOT/image/." "$CONTEXT/image/"
cp -a "$ROOT/native/hook" "$CONTEXT/native/hook"
cp -a "$ROOT/native/exec" "$CONTEXT/native/exec"

echo "==> Pruning graphics stage into runtime overlay"
R="$CONTEXT/stage-runtime"
mkdir -p "$R/usr/bin" "$R/usr/lib/aarch64-linux-gnu" "$R/usr/share" "$R/opt/brazo"
for b in Hyprland hyprland hyprctl start-hyprland; do
    if [[ -e "$STAGE/usr/bin/$b" || -L "$STAGE/usr/bin/$b" ]]; then
        cp -a "$STAGE/usr/bin/$b" "$R/usr/bin/"
    fi
done
for pat in 'libaquamarine.so*' 'libhyprcursor.so*' 'libhyprgraphics.so*' 'libhyprutils.so*' 'libhyprwire.so*'; do
    # shellcheck disable=SC2086
    cp -a "$STAGE"/usr/lib/aarch64-linux-gnu/$pat "$R/usr/lib/aarch64-linux-gnu/"
done
for d in hypr hyprland-protocols wayland-sessions xdg-desktop-portal; do
    if [[ -d "$STAGE/usr/share/$d" ]]; then
        cp -a "$STAGE/usr/share/$d" "$R/usr/share/"
    fi
done
cp -a "$STAGE/opt/brazo/mesa" "$R/opt/brazo/"
echo "==> Building Wayland host protocol smoke client"
"$ROOT/image/gate2/build-smoke-client.sh"
mkdir -p "$R/usr/local/bin"
cp -f "$OUT/native/brazo-wayland-smoke" "$R/usr/local/bin/brazo-wayland-smoke"
chmod 0755 "$R/usr/local/bin/brazo-wayland-smoke"
# Development-only files in the Mesa prefix are not part of the runtime image.
rm -rf "$R/opt/brazo/mesa/include" "$R/opt/brazo/mesa/share/doc" \
    "$R/opt/brazo/mesa/share/man" "$R/opt/brazo/mesa/lib/pkgconfig" \
    "$R/opt/brazo/mesa/lib/cmake" 2>/dev/null || true
find "$R/opt/brazo/mesa" -name '*.a' -delete 2>/dev/null || true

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
cp -f "$ROOT/image/gate2/sources.json" "$CONTEXT/licenses/sources.json"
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
for src_lic in "$WORK/sources/hyprland/LICENSE" "$WORK/sources/aquamarine/LICENSE" \
               "$WORK/sources/mesa/LICENSE" "$WORK/sources/hyprwire/LICENSE"; do
    if [[ -f "$src_lic" ]]; then
        name="$(basename "$(dirname "$src_lic")")-LICENSE"
        cp -f "$src_lic" "$CONTEXT/licenses/$name"
    fi
done
cat > "$CONTEXT/licenses/NOTICE.md" <<'EOF'
# Brazo Native Gate 2 image — component notices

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
- Ubuntu 26.04 packages from the 20261217T000000Z snapshot retain their own
  licences and copyright files under /usr/share/doc.

Exact source URLs, commits and SHA-256 pins: sources.json.
EOF

echo "==> Building Gate 2 rootfs image (linux/arm64)"
docker build --platform linux/arm64 \
    -f "$ROOT/image/gate2/Dockerfile" \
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
chmod 0755 "$STAGE_DIR/usr/local/bin/brazo-session" "$STAGE_DIR/usr/local/bin/brazo-session-stop"
chmod 0644 "$STAGE_DIR/etc/brazo/hypr/hyprland.lua"
for req in usr/bin/Hyprland usr/lib/aarch64-linux-gnu/libaquamarine.so.15 \
           opt/brazo/mesa/lib/libEGL.so.1 usr/local/bin/brazo-session \
           etc/brazo/hypr/hyprland.lua usr/lib/libbrazo-hook.so; do
    if [[ ! -e "$STAGE_DIR/$req" ]]; then
        echo "error: expected runtime file missing from image: /$req" >&2
        exit 1
    fi
done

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

echo "==> Hashing rootfs files"
(
    cd "$STAGE_DIR"
    find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
) > "$OUT/files.sha256"
FILE_COUNT="$(wc -l < "$OUT/files.sha256")"
FILES_SHA="$(sha256sum "$OUT/files.sha256" | awk '{print $1}')"
echo "hashed $FILE_COUNT regular files (list sha256 $FILES_SHA)"

echo "==> Packing rootfs archive"
ARCHIVE="$OUT/gate2-rootfs.tar.gz"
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
with open(os.path.join(root, "image/gate2/sources.json"), encoding="utf-8") as f:
    sources = json.load(f)
with open(os.path.join(out, "graphics-sha256.json"), encoding="utf-8") as f:
    graphics_hashes = json.load(f)

components = sources["components"]
manifest = {
    "format": 1,
    "image_id": image_id,
    "human_version": "Brazo Native Gate 2 image (Ubuntu 26.04.1 LTS arm64, Hyprland 0.57.2 + Aquamarine 0.16.0 Android patch, Mesa 27.0.0-devel kgsl)",
    "build_date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "architecture": "arm64-v8a",
    "runtime_abi": 1,
    "hook_abi": meta["hook"]["abi"],
    "min_app_version": "0.3.0-gate2",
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
        "hyprland": components["hyprland"]["version"],
        "hyprland_upstream_sha": components["hyprland"]["upstream_sha"],
        "hyprland_patch_sha256": components["hyprland"]["patch_sha256"],
        "hyprland_local_patch_sha256": components["hyprland"]["local_patch_sha256"],
        "aquamarine": components["aquamarine"]["version"],
        "aquamarine_patch_sha256": components["aquamarine"]["patch_sha256"],
        "mesa": components["mesa-android"],
        "wayland_protocols": components["wayland-protocols"]["version"],
        "presentation": "shm-copy",
        "runtime_hashes": "graphics-sha256.json",
        "runtime_file_count": len(graphics_hashes),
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
        "components": components,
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
        "sources_pins": "image/gate2/sources.json",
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
cp -f "$OUT/manifest.json" "$OUT/gate2-manifest.json"
cp -f "$OUT/manifest.json.sig" "$OUT/gate2-manifest.json.sig"

echo "Image build complete:"
ls -lh "$OUT/gate2-rootfs.tar.gz" "$OUT/manifest.json" "$OUT/manifest.json.sig" \
    "$OUT/dev-signing-pub.pem" "$OUT/graphics-sha256.json"
