# Ubuntu image build

Not started in WP0. WP1 will add the pinned Ubuntu 26.04 LTS arm64 Docker image
build (`Dockerfile`, `packages/`, `overlay/`, `build-image.sh`, manifest and
archive outputs). The WP0 host check `tools/check-arm64-container.sh` only
confirms Docker can execute `linux/arm64` containers.
