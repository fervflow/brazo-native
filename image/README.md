# Ubuntu image build

Gate 1 image implemented (2026-12-17):

- `Dockerfile` — pinned `ubuntu:26.04@sha256:a8417def…` arm64 builder +
  rootfs stages.
- `build-image.sh` — builds the snapshot-pinned (20261217T000000Z) Gate 1 rootfs,
  rewrites absolute symlinks, dereferences hard links, writes `files.sha256`,
  packs `out/gate1/rootfs-gate1.tar.gz`, generates and Ed25519-signs
  `out/gate1/manifest.json` with a gitignored dev key.
- `patch_loader_guard.py` + `allowed-loaders.json` — strict build-ID/SHA-256
  allowlist for glibc 2.43-2ubuntu2.8 loader/libc, fail-closed.
- `make-metadata.py`, `setup-rootfs.sh` — package/loader/hook metadata and
  minimal guest users/files.

See `research/2026-12-17T172936Z-gate1-report.md`. The Windows/NTFS workspace staging
happens under `/tmp/opencode` because dpkg filenames contain `:`.
