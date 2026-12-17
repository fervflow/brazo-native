#!/usr/bin/env bash
# Host test for image/patch_loader_guard.py:
#   1. reconstruct the allowlisted 2.43-2ubuntu2.8 originals from the patched image
#      (restore svc at the recorded patched sites) -> patch must succeed and
#      reproduce the manifest's patched hashes
#   2. tampered/unknown loader -> REFUSE, non-zero, no file modified
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

if ! docker image inspect brazo-native-gate1-rootfs >/dev/null 2>&1; then
    echo "skip: brazo-native-gate1-rootfs image not built"
    exit 0
fi

TMP="$(mktemp -d /tmp/opencode/brazo-loader-guard-test.XXXXXX)"
cleanup() { rm -rf "$TMP"; }
trap cleanup EXIT

CID="$(docker create --platform linux/arm64 brazo-native-gate1-rootfs true)"
cleanup_all() { docker rm -f "$CID" >/dev/null 2>&1 || true; cleanup; }
trap cleanup_all EXIT
docker cp "$CID:/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1" "$TMP/ld.so" >/dev/null
docker cp "$CID:/usr/lib/aarch64-linux-gnu/libc.so.6" "$TMP/libc.so" >/dev/null
docker cp "$CID:/etc/brazo/loader-report.json" "$TMP/image-report.json" >/dev/null
docker rm "$CID" >/dev/null
trap cleanup EXIT

python3 - "$ROOT/image/allowed-loaders.json" "$TMP/image-report.json" "$TMP/ld.so" "$TMP/libc.so" "$TMP/good" "$TMP/bad" <<'PY'
import hashlib, json, os, shutil, sys
allow_path, report_path, ld_path, libc_path, good_dir, bad_dir = sys.argv[1:]
allow = json.load(open(allow_path))
report = json.load(open(report_path))
by_path = {t["path"]: t for t in report["targets"]}
assert len(by_path) == len(allow["targets"])
sources = {
    "usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1": ld_path,
    "usr/lib/aarch64-linux-gnu/libc.so.6": libc_path,
}
for t in allow["targets"]:
    rel = t["path"]
    data = bytearray(open(sources[rel], "rb").read())
    rep = by_path[rel]
    for patch in rep["patches"]:
        site = patch["svc_offset"]
        # All three patches replace the svc #0 instruction at svc_offset.
        data[site:site + 4] = b"\x01\x00\x00\xd4"
    got = hashlib.sha256(data).hexdigest()
    if got != t["original_sha256"]:
        raise SystemExit(f"reconstructed original mismatch for {rel}: {got} != {t['original_sha256']}")
    for base in (good_dir, bad_dir):
        d = os.path.join(base, rel)
        os.makedirs(os.path.dirname(d), exist_ok=True)
        open(d, "wb").write(data)
print("reconstructed allowlisted originals from patched image")
PY

echo "== good allowlisted loader/libc =="
python3 "$ROOT/image/patch_loader_guard.py" \
    --root "$TMP/good" \
    --allowlist "$ROOT/image/allowed-loaders.json" \
    --report "$TMP/good-report.json"

python3 - "$TMP/good-report.json" "$TMP/image-report.json" "$ROOT/out/gate1/manifest.json" <<'PY'
import json, os, sys
rep = json.load(open(sys.argv[1]))
imgrep = json.load(open(sys.argv[2]))
got = {t["path"]: t["patched_sha256"] for t in rep["targets"]}
img = {t["path"]: t["patched_sha256"] for t in imgrep["targets"]}
if got != img:
    raise SystemExit(f"patched hashes differ from built image: {got} != {img}")
manifest_path = sys.argv[3]
if os.path.exists(manifest_path):
    man = json.load(open(manifest_path))
    exp = {t["path"]: t["patched_sha256"] for t in man["loader_guard"]["targets"]}
    if got != exp:
        raise SystemExit(f"patched hashes differ from manifest: {got} != {exp}")
print("good base patch reproduces patched hashes")
PY

echo "== tampered loader (unknown build) must fail closed =="
printf Z | dd of="$TMP/bad/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1" bs=1 count=1 seek=100 conv=notrunc status=none
set +e
OUT="$(python3 "$ROOT/image/patch_loader_guard.py" \
    --root "$TMP/bad" \
    --allowlist "$ROOT/image/allowed-loaders.json" \
    --report "$TMP/bad-report.json" 2>&1)"
RC=$?
set -e
if [[ $RC -eq 0 ]]; then
    echo "FAIL: guard accepted tampered loader" >&2
    exit 1
fi
grep -q "REFUSE:" <<<"$OUT" || { echo "FAIL: missing REFUSE diagnostic: $OUT" >&2; exit 1; }
grep -q "identity mismatch" <<<"$OUT" || { echo "FAIL: missing identity mismatch diagnostic: $OUT" >&2; exit 1; }
if [[ -e "$TMP/bad/usr/lib/aarch64-linux-gnu/ld-linux-aarch64.so.1.brazo-patch.tmp" ]]; then
    echo "FAIL: guard left temp file" >&2
    exit 1
fi
echo "PASS: loader guard fails closed on unknown/tampered build"
echo "  $OUT"
