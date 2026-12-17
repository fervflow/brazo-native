# syntax=docker/dockerfile:1.7
# Brazo Native Gate 1 builders (all linux/arm64).
# Stage builder: compiles the Cortex-derived glibc hook, libdexec.so and static test programs.
# Stage rootfs:  pinned Ubuntu 26.04 LTS snapshot test rootfs with patched loader/libc.

ARG UBUNTU_IMAGE=ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
ARG SNAPSHOT=20261217T000000Z

FROM ${UBUNTU_IMAGE} AS builder
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive
# Bootstrap ca-certificates from the base image's archive over HTTP (apt verifies
# the Release signatures), then switch all package installs to the pinned snapshot.
RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends ca-certificates >/dev/null 2>&1
RUN rm -f /etc/apt/sources.list /etc/apt/sources.list.d/* && \
    printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s/\nSuites: resolute resolute-updates resolute-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources && \
    rm -rf /var/lib/apt/lists/* && apt-get update -qq && \
    apt-get install -y --no-install-recommends --allow-downgrades \
        ca-certificates gcc libc6-dev binutils file golang-go rustc >/dev/null 2>&1

WORKDIR /src
COPY native/hook /src/native/hook
COPY native/exec /src/native/exec
COPY tests/guest /src/tests/guest

RUN set -eux; \
    bash native/hook/build-gosys.sh; \
    mkdir -p /out/guest-tests; \
    gcc -std=gnu11 -shared -fPIC -O3 -fno-delete-null-pointer-checks \
        -Wall -Wno-nonnull-compare \
        -Wl,-z,max-page-size=16384 -Wl,-Bsymbolic-functions \
        -o /out/libbrazo-hook.so native/hook/brazo-hook.c -ldl; \
    gcc -std=c11 -shared -fPIC -O2 -ffreestanding -fno-builtin \
        -fno-stack-protector -fno-unwind-tables -fno-asynchronous-unwind-tables \
        -fvisibility=hidden -mgeneral-regs-only -nostdlib \
        -Wl,-e,_start -Wl,-Bsymbolic -Wl,--no-undefined \
        -Wl,-z,max-page-size=16384 -I native/hook \
        -o /out/libdexec.so native/exec/brazo-exec.c; \
    bash tests/guest/build-static.sh /out/guest-tests; \
    ls -l /out /out/guest-tests

FROM ${UBUNTU_IMAGE} AS rootfs
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive
COPY image/gate1-packages.txt /tmp/gate1-packages.txt
RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends ca-certificates >/dev/null 2>&1
RUN rm -f /etc/apt/sources.list /etc/apt/sources.list.d/* && \
    printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s/\nSuites: resolute resolute-updates resolute-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources && \
    rm -rf /var/lib/apt/lists/* && apt-get update -qq && \
    apt-get install -y --allow-remove-essential --no-install-recommends --allow-downgrades \
        libc6=2.43-2ubuntu2.8 libc-bin=2.43-2ubuntu2.8 libc6-dev=2.43-2ubuntu2.8 \
        coreutils-from-gnu coreutils coreutils-from-uutils- \
        $(cat /tmp/gate1-packages.txt) >/dev/null 2>&1 && \
    (apt-get purge -y rust-coreutils >/dev/null 2>&1 || true) && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /tmp/* /var/tmp/* && \
    id --version | grep -q 'GNU coreutils'

COPY image/setup-rootfs.sh /tmp/setup-rootfs.sh
COPY image/patch_loader_guard.py /tmp/patch_loader_guard.py
COPY image/allowed-loaders.json /tmp/allowed-loaders.json
COPY image/make-metadata.py /tmp/make-metadata.py
COPY --from=builder /out/libbrazo-hook.so /usr/lib/libbrazo-hook.so
COPY --from=builder /out/guest-tests/ /usr/local/tests/
COPY tests/guest /usr/local/tests/src

RUN set -eux; \
    chmod 755 /usr/local/tests/* /usr/lib/libbrazo-hook.so /tmp/setup-rootfs.sh; \
    bash /tmp/setup-rootfs.sh; \
    python3 /tmp/patch_loader_guard.py --root / \
        --allowlist /tmp/allowed-loaders.json \
        --report /etc/brazo/loader-report.json; \
    python3 /tmp/make-metadata.py --root / \
        --loader-report /etc/brazo/loader-report.json \
        --hook /usr/lib/libbrazo-hook.so \
        --out /etc/brazo/metadata.json; \
    rm -f /tmp/setup-rootfs.sh /tmp/patch_loader_guard.py /tmp/allowed-loaders.json /tmp/make-metadata.py /tmp/gate1-packages.txt; \
    chmod 0644 /etc/brazo/loader-report.json /etc/brazo/metadata.json; \
    ls -l /etc/brazo /usr/lib/libbrazo-hook.so /usr/local/tests
