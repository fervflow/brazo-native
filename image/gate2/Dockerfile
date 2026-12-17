# syntax=docker/dockerfile:1.7
# Brazo Native Gate 2 builders (all linux/arm64).
# Stage sysroot: arm64 Ubuntu 26.04 cross-build sysroot with matched dev packages.

ARG UBUNTU_IMAGE=ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
ARG SNAPSHOT=20261217T000000Z

FROM ${UBUNTU_IMAGE} AS sysroot
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive
COPY image/gate2/packages-build.txt /tmp/packages-build.txt
RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends ca-certificates >/dev/null 2>&1
RUN rm -f /etc/apt/sources.list /etc/apt/sources.list.d/* && \
    printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s/\nSuites: resolute resolute-updates resolute-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources && \
    rm -rf /var/lib/apt/lists/* && apt-get update -qq && \
    apt-get install -y --no-install-recommends --allow-downgrades \
        $(cat /tmp/packages-build.txt) >/dev/null 2>&1 && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /tmp/* /var/tmp/*
