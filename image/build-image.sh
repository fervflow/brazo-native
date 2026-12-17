#!/usr/bin/env bash
# Build the pinned Ubuntu 26.04 arm64 Gate 1 test image archive and manifest.
# Outputs (gitignored) under out/gate1/:
#   rootfs-gate1.tar.gz   rootfs archive (extract to <filesDir>/images/<image_id>/rootfs)
#   manifest.json         signed-by-dev-key image manifest
#   manifest.json.sig     Ed25519 signature over manifest.json
#   dev-signing-pub.pem   dev public key (also copied into the app assets by tools/build-apk)
#   metadata.json         raw build metadata extracted from the rootfs image
#   files.sha256          sha256 list of regular files in the rootfs
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

OUT="$ROOT/out/gate1"
# The workspace filesystem is NTFS, which cannot hold dpkg's "<pkg>:arm64" filenames;
# stage/extract the rootfs on tmpfs under /tmp/opencode and only write the archive,
# manifest and sha256 lists to the workspace.
STAGE="$(mktemp -d /tmp/opencode/brazo-rootfs-stage.XXXXXX)"
IMAGE_TAG="brazo-native-gate1-rootfs"
IMAGE_ID="gate1-20261217"
UBUNTU_IMAGE="ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd"
SNAPSHOT="20261217T000000Z"
CORTEX_COMMIT="47190a58589dd6b774296a819ad738d71b2add84"

mkdir -p "$OUT"
rm -rf "$OUT/rootfs-stage" "$OUT/rootfs-export.tar"

echo "==> Building image rootfs container (linux/arm64)"
docker build --platform linux/arm64 \
    -f "$ROOT/image/Dockerfile" \
    --target rootfs \
    -t "$IMAGE_TAG" \
    "$ROOT"

echo "==> Exporting rootfs"
CID="$(docker create --platform linux/arm64 "$IMAGE_TAG" true)"
cleanup() {
    docker rm -f "$CID" >/dev/null 2>&1 || true
    rm -rf "$STAGE"
}
trap cleanup EXIT
docker cp "$CID:/etc/brazo/metadata.json" "$OUT/metadata.json"
docker export "$CID" > "$STAGE.tar"
cleanup
trap - EXIT
mkdir -p "$STAGE"

echo "==> Staging rootfs and applying boot etc files"
tar -xf "$STAGE.tar" -C "$STAGE"
rm -f "$STAGE.tar"
trap 'rm -rf "$STAGE"' EXIT
if [[ -d "$STAGE/etc/brazo/rootfs-etc" ]]; then
    cp -f "$STAGE/etc/brazo/rootfs-etc/hostname" "$STAGE/etc/hostname"
    cp -f "$STAGE/etc/brazo/rootfs-etc/hosts" "$STAGE/etc/hosts"
    cp -f "$STAGE/etc/brazo/rootfs-etc/resolv.conf" "$STAGE/etc/resolv.conf"
    rm -rf "$STAGE/etc/brazo/rootfs-etc"
fi
# Make sure Docker's runtime files did not leak into the image.
chmod 0644 "$STAGE/etc/hostname" "$STAGE/etc/hosts" "$STAGE/etc/resolv.conf"

echo "==> Rewriting absolute rootfs symlinks to relative targets"
python3 - "$STAGE" <<'PY'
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
    cd "$STAGE"
    find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum
) > "$OUT/files.sha256"
FILE_COUNT="$(wc -l < "$OUT/files.sha256")"
FILES_SHA="$(sha256sum "$OUT/files.sha256" | awk '{print $1}')"
echo "hashed $FILE_COUNT regular files (list sha256 $FILES_SHA)"

echo "==> Packing rootfs archive"
ARCHIVE="$OUT/rootfs-gate1.tar.gz"
rm -f "$ARCHIVE" "$OUT/rootfs-gate1.tar.zst"
# --hard-dereference: Android app storage cannot create hard links; duplicate
# regular-file hard links in the archive so toybox tar can extract as the app UID.
tar --numeric-owner --owner=0 --group=0 --hard-dereference -C "$STAGE" -cf - . | gzip -6 -c > "$ARCHIVE"
ARCHIVE_SHA="$(sha256sum "$ARCHIVE" | awk '{print $1}')"
ARCHIVE_SIZE="$(stat -c %s "$ARCHIVE")"
echo "archive $ARCHIVE ($ARCHIVE_SIZE bytes, sha256 $ARCHIVE_SHA)"

echo "==> Generating manifest"
python3 - "$OUT" "$IMAGE_ID" "$UBUNTU_IMAGE" "$SNAPSHOT" "$CORTEX_COMMIT" "$ARCHIVE" "$ARCHIVE_SHA" "$ARCHIVE_SIZE" "$FILE_COUNT" "$FILES_SHA" <<'PY'
import datetime, json, os, sys
out, image_id, ubuntu_image, snapshot, cortex_commit, archive, arch_sha, arch_size, file_count, files_sha = sys.argv[1:]
with open(os.path.join(out, "metadata.json"), encoding="utf-8") as f:
    meta = json.load(f)

manifest = {
    "format": 1,
    "image_id": image_id,
    "human_version": "Brazo Native Gate 1 test image (Ubuntu 26.04.1 LTS arm64, snapshot 20261217T000000Z)",
    "build_date": datetime.datetime.now(datetime.timezone.utc).strftime("%Y-%m-%dT%H:%M:%SZ"),
    "architecture": "arm64-v8a",
    "runtime_abi": 1,
    "hook_abi": meta["hook"]["abi"],
    "min_app_version": "0.2.0-gate1",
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
    "upstream_pins": {
        "cortex": {
            "url": "https://github.com/ssfuisu/cortex",
            "commit": cortex_commit,
            "release": "1.30.7",
            "license": "Apache-2.0",
        },
        "ubuntu_base_image": ubuntu_image,
        "ubuntu_snapshot": snapshot,
        "glibc": meta["glibc_packages"],
    },
    "patches": {
        "loader_guard_allowlist": "image/allowed-loaders.json",
        "patch_script": "image/patch_loader_guard.py",
        "hook_modifications": "third_party/cortex/README.md",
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
# metadata.json + loader-report.json inside the rootfs describe the image build;
# the signed manifest.json lives next to the rootfs directory on the device.

echo "Image build complete:"
ls -lh "$OUT/rootfs-gate1.tar.gz" "$OUT/manifest.json" "$OUT/manifest.json.sig" "$OUT/dev-signing-pub.pem"
