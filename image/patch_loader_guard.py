#!/usr/bin/env python3
"""Patch Ubuntu 26.04 arm64 glibc/loader for Android seccomp, fail-closed.

Only the exact build IDs and SHA-256 hashes recorded in the allowlist are
patched. Any unknown build, hash mismatch, or unexpected patch-site count
prints a REFUSE diagnostic and exits non-zero without modifying anything.

The three syscall sites are the same ones Cortex patches (Apache-2.0,
https://github.com/ssfuisu/cortex, scripts/patch-bootstrap-ld.py):
  * set_robust_list: replace its svc with nop (do not call it)
  * clone3: replace its svc with `mov x0, #-38` (ENOSYS)
  * rseq:   replace its svc with `mov x0, #-38` (ENOSYS)
"""
import argparse
import hashlib
import json
import os
import stat
import struct
import sys

# AArch64 instruction encodings
SVC = b"\x01\x00\x00\xd4"          # svc #0
NOP = b"\x1f\x20\x03\xd5"          # nop
MOV_X0_ENOSYS = b"\xa0\x04\x80\x92"  # mov x0, #-38

PATCHES = [
    ("set_robust_list", b"\x68\x0c\x80\xd2", NOP),            # mov x8, #99 (0x63)
    ("clone3", b"\x68\x36\x80\xd2", MOV_X0_ENOSYS),           # mov x8, #435 (0x1b3)
    ("rseq", b"\xa8\x24\x80\xd2", MOV_X0_ENOSYS),             # mov x8, #293 (0x125)
]
KNOWN_SYSCALLS = tuple(p[0] for p in PATCHES)


def sha256(data: bytes) -> str:
    return hashlib.sha256(data).hexdigest()


def elf_build_id(data: bytes):
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        return None
    e_shoff = struct.unpack_from("<Q", data, 40)[0]
    e_shentsize = struct.unpack_from("<H", data, 58)[0]
    e_shnum = struct.unpack_from("<H", data, 60)[0]
    if e_shentsize < 64:
        return None
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        if off + 48 > len(data):
            break
        sh_type = struct.unpack_from("<I", data, off + 4)[0]
        sh_offset = struct.unpack_from("<Q", data, off + 24)[0]
        sh_size = struct.unpack_from("<Q", data, off + 32)[0]
        if sh_type != 7:  # SHT_NOTE
            continue
        pos = sh_offset
        end = min(len(data), sh_offset + sh_size)
        while pos + 12 <= end:
            namesz, descsz, ntype = struct.unpack_from("<III", data, pos)
            name_off = pos + 12
            desc_off = name_off + ((namesz + 3) & ~3)
            name = data[name_off:name_off + namesz].rstrip(b"\0")
            desc = data[desc_off:desc_off + descsz]
            if name == b"GNU" and ntype == 3:
                return desc.hex()
            pos = desc_off + ((descsz + 3) & ~3)
    return None


def executable_segments(data: bytes):
    if len(data) < 64 or data[:4] != b"\x7fELF" or data[4] != 2 or data[5] != 1:
        raise ValueError("not an ELF64 little-endian file")
    if struct.unpack_from("<H", data, 18)[0] != 183:  # EM_AARCH64
        raise ValueError("not an AArch64 ELF")
    e_phoff = struct.unpack_from("<Q", data, 32)[0]
    e_phentsize = struct.unpack_from("<H", data, 54)[0]
    e_phnum = struct.unpack_from("<H", data, 56)[0]
    segs = []
    if e_phentsize >= 56:
        for i in range(e_phnum):
            off = e_phoff + i * e_phentsize
            if off + 40 > len(data):
                break
            p_type, p_flags = struct.unpack_from("<II", data, off)
            p_offset = struct.unpack_from("<Q", data, off + 8)[0]
            p_filesz = struct.unpack_from("<Q", data, off + 32)[0]
            if p_type == 1 and (p_flags & 1):
                segs.append((max(0, p_offset), min(len(data), p_offset + p_filesz)))
    return segs


def scan_and_patch(data: bytearray):
    counts = {name: 0 for name in KNOWN_SYSCALLS}
    sites = []
    for seg_start, seg_end in executable_segments(bytes(data)):
        start = (seg_start + 3) & ~3
        end = seg_end & ~3
        for pos in range(start, max(start, end - 4), 4):
            for sc_name, pat, repl in PATCHES:
                if data[pos:pos + 4] != pat:
                    continue
                for svc_pos in range(pos + 4, min(end, pos + 68), 4):
                    if data[svc_pos:svc_pos + 4] == SVC:
                        data[svc_pos:svc_pos + 4] = repl
                        counts[sc_name] += 1
                        sites.append({
                            "syscall": sc_name,
                            "mov_offset": pos,
                            "svc_offset": svc_pos,
                            "replacement": repl.hex(),
                        })
                        break
    return counts, sites


def refuse(msg: str):
    print(f"REFUSE: {msg}", file=sys.stderr)
    sys.exit(2)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", required=True, help="rootfs directory")
    ap.add_argument("--allowlist", required=True, help="allowed-loaders.json")
    ap.add_argument("--report", required=True, help="write JSON patch report here")
    args = ap.parse_args()

    with open(args.allowlist, "r", encoding="utf-8") as f:
        allow = json.load(f)
    targets = allow.get("targets")
    if not isinstance(targets, list) or not targets:
        refuse("allowlist has no targets")

    staged = []
    for target in targets:
        rel = target["path"]
        if rel.startswith("/") or ".." in rel.split("/"):
            refuse(f"invalid allowlist path: {rel!r}")
        full = os.path.join(args.root, rel)
        try:
            st = os.lstat(full)
        except FileNotFoundError:
            refuse(f"required loader/libc file missing: {rel}")
        if not stat.S_ISREG(st.st_mode):
            refuse(f"loader/libc path is not a regular file: {rel}")
        with open(full, "rb") as f:
            original = f.read()

        got_sha = sha256(original)
        got_build_id = elf_build_id(original)
        exp_sha = target["original_sha256"]
        exp_build_id = target["build_id"]
        if got_sha != exp_sha or got_build_id != exp_build_id:
            refuse(
                f"loader/libc identity mismatch for {rel}: "
                f"build_id={got_build_id or 'none'} sha256={got_sha} "
                f"(allowlist expects build_id={exp_build_id} sha256={exp_sha}); "
                "unknown glibc/loader build, refusing to patch blindly"
            )
        if "original_size" in target and len(original) != target["original_size"]:
            refuse(f"size mismatch for {rel}: got {len(original)}, expected {target['original_size']}")

        data = bytearray(original)
        counts, sites = scan_and_patch(data)
        expected = {name: int(target.get("expected_patches", {}).get(name, 0)) for name in KNOWN_SYSCALLS}
        if counts != expected:
            refuse(
                f"unexpected syscall patch-site counts for {rel}: got {counts}, expected {expected}; "
                "refusing partial/guessed patch"
            )
        staged.append({
            "rel": rel,
            "full": full,
            "mode": stat.S_IMODE(st.st_mode),
            "original": original,
            "patched": bytes(data),
            "target": target,
            "counts": counts,
            "sites": sites,
        })

    report = {
        "format": 1,
        "allowlist": {
            "ubuntu_image": allow.get("ubuntu_image"),
            "snapshot": allow.get("snapshot"),
            "glibc_version": allow.get("glibc_version"),
        },
        "targets": [],
        "total_patches": 0,
    }

    # All targets verified before any file is written.
    for item in staged:
        rel = item["rel"]
        full = item["full"]
        patched = item["patched"]
        tmp = full + ".brazo-patch.tmp"
        with open(tmp, "wb") as f:
            f.write(patched)
            f.flush()
            os.fsync(f.fileno())
        os.chmod(tmp, item["mode"])
        os.replace(tmp, full)
        entry = {
            "path": rel,
            "build_id": item["target"]["build_id"],
            "original_sha256": sha256(item["original"]),
            "patched_sha256": sha256(patched),
            "original_size": len(item["original"]),
            "patched_size": len(patched),
            "patches": item["sites"],
            "patch_counts": item["counts"],
        }
        report["targets"].append(entry)
        report["total_patches"] += len(item["sites"])
        print(
            f"patched {rel}: build_id={entry['build_id']} "
            f"{len(item['sites'])} site(s), patched_sha256={entry['patched_sha256']}"
        )

    os.makedirs(os.path.dirname(os.path.abspath(args.report)), exist_ok=True)
    with open(args.report, "w", encoding="utf-8") as f:
        json.dump(report, f, indent=2, sort_keys=True)
        f.write("\n")
    print(f"wrote report {args.report} ({report['total_patches']} total patches)")


if __name__ == "__main__":
    main()
