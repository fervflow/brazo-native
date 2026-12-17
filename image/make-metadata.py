#!/usr/bin/env python3
"""Collect package, pin and loader-guard metadata from the built rootfs."""
import argparse
import hashlib
import json
import os
import subprocess
import sys


def sha256_file(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1024 * 1024), b""):
            h.update(chunk)
    return h.hexdigest()


def build_id(path):
    sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
    # self-contained minimal parse (avoids importing the removed patch script)
    import struct
    data = open(path, "rb").read(65536)
    full_size = os.path.getsize(path)
    if full_size > len(data):
        with open(path, "rb") as f:
            data = f.read()
    e_shoff = struct.unpack_from("<Q", data, 40)[0]
    e_shentsize = struct.unpack_from("<H", data, 58)[0]
    e_shnum = struct.unpack_from("<H", data, 60)[0]
    for i in range(e_shnum):
        off = e_shoff + i * e_shentsize
        if struct.unpack_from("<I", data, off + 4)[0] != 7:
            continue
        sh_offset = struct.unpack_from("<Q", data, off + 24)[0]
        sh_size = struct.unpack_from("<Q", data, off + 32)[0]
        pos, end = sh_offset, min(len(data), sh_offset + sh_size)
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


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--root", default="/")
    ap.add_argument("--loader-report", required=True)
    ap.add_argument("--hook", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    with open(args.loader_report, "r", encoding="utf-8") as f:
        loader_report = json.load(f)

    out = subprocess.check_output(
        ["dpkg-query", "-W", "-f=${Package}\t${Version}\t${Architecture}\t${Status}\n"],
        text=True,
    )
    packages = []
    for line in sorted(out.splitlines()):
        parts = line.split("\t")
        if len(parts) == 4 and parts[3] == "install ok installed":
            packages.append({"name": parts[0], "version": parts[1], "architecture": parts[2]})

    os_release = {}
    try:
        for line in open("/etc/os-release", encoding="utf-8"):
            if "=" in line:
                k, v = line.rstrip("\n").split("=", 1)
                os_release[k] = v.strip('"')
    except FileNotFoundError:
        pass

    hook_path = args.hook
    hook_sha = sha256_file(hook_path)
    hook_build_id = build_id(hook_path)

    glibc_pkgs = [p for p in packages if p["name"] in ("libc6", "libc-bin", "libc6-dev")]

    metadata = {
        "format": 1,
        "architecture": "arm64-v8a",
        "os_release": os_release,
        "glibc_packages": glibc_pkgs,
        "loader_guard": loader_report,
        "hook": {
            "path": "/usr/lib/libbrazo-hook.so",
            "sha256": hook_sha,
            "size": os.path.getsize(hook_path),
            "build_id": hook_build_id,
            "abi": 1,
        },
        "packages": packages,
        "package_count": len(packages),
    }
    with open(args.out, "w", encoding="utf-8") as f:
        json.dump(metadata, f, indent=2, sort_keys=True)
        f.write("\n")
    print(f"wrote {args.out}: {len(packages)} packages, hook sha256={hook_sha}")


if __name__ == "__main__":
    main()
