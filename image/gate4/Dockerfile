# syntax=docker/dockerfile:1.7
# Brazo Native Gate 4 image (all linux/arm64) based on the Gate 3 stack.
# Stage hook-builder: builds libbrazo-hook.so (same sources as Gate 1/2).
# Stage rootfs: pinned Ubuntu 26.04 snapshot + Gate 2 graphics stack +
#               Gate 3 fixed stack (Zed, Firefox, Luciole, portals, keyring,
#               PulseAudio, toolchain) plus Gate 4 wvkbd floating controls.

ARG UBUNTU_IMAGE=ubuntu:26.04@sha256:a8417def3fc37c2d8cf513fe69ef871d415a45a27847779fae461c5047710edd
ARG SNAPSHOT=20261217T000000Z

FROM ${UBUNTU_IMAGE} AS hook-builder
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends ca-certificates >/dev/null 2>&1
RUN rm -f /etc/apt/sources.list /etc/apt/sources.list.d/* && \
    printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s/\nSuites: resolute resolute-updates resolute-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources && \
    rm -rf /var/lib/apt/lists/* && apt-get update -qq && \
    apt-get install -y --no-install-recommends --allow-downgrades \
        ca-certificates gcc libc6-dev binutils golang-go >/dev/null 2>&1
WORKDIR /src
COPY native/hook /src/native/hook
COPY native/exec /src/native/exec
RUN set -eux; \
    bash native/hook/build-gosys.sh; \
    mkdir -p /out; \
    gcc -std=gnu11 -shared -fPIC -O3 -fno-delete-null-pointer-checks \
        -Wall -Wno-nonnull-compare \
        -Wl,-z,max-page-size=16384 -Wl,-Bsymbolic-functions \
        -o /out/libbrazo-hook.so native/hook/brazo-hook.c -ldl; \
    ls -l /out/libbrazo-hook.so

FROM ${UBUNTU_IMAGE} AS xdph-builder
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive
RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends ca-certificates >/dev/null 2>&1
RUN rm -f /etc/apt/sources.list /etc/apt/sources.list.d/* && \
    printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s/\nSuites: resolute resolute-updates resolute-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources && \
    rm -rf /var/lib/apt/lists/* && apt-get update -qq && \
    apt-get install -y --no-install-recommends --allow-downgrades \
        build-essential cmake ninja-build pkg-config \
        libpipewire-0.3-dev libspa-0.2-dev libsdbus-c++-dev \
        libgbm-dev libdrm-dev uuid-dev wayland-protocols libwayland-dev libwayland-bin \
        libegl-dev libgles-dev libgl-dev libpixman-1-dev libxkbcommon-dev \
        libpango1.0-dev libcairo2-dev libiniparser-dev libabsl-dev libhyprlang-dev \
        libpugixml1v5 libjpeg-turbo8-dev libwebp-dev librsvg2-dev libmagic-dev libpng-dev \
        >/dev/null 2>&1
COPY gate2-devel/usr/ /usr/
COPY artifacts/hyprtoolkit-v0.7.0.tar.gz artifacts/xdg-desktop-portal-hyprland-v1.5.0.tar.gz /tmp/
RUN set -eux; \
    mkdir -p /src/hyprtoolkit /build/hyprtoolkit; \
    tar -xzf /tmp/hyprtoolkit-v0.7.0.tar.gz -C /src/hyprtoolkit --strip-components=1; \
    cmake -S /src/hyprtoolkit -B /build/hyprtoolkit -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_INSTALL_LIBDIR=lib/aarch64-linux-gnu -DBUILD_TESTING=OFF; \
    cmake --build /build/hyprtoolkit -j"$(nproc)"; \
    cmake --install /build/hyprtoolkit
COPY gate2-extra-libs/usr/ /usr/
RUN set -eux; \
    mkdir -p /src/xdph /build/xdph; \
    tar -xzf /tmp/xdg-desktop-portal-hyprland-v1.5.0.tar.gz -C /src/xdph --strip-components=1; \
    cmake -S /src/xdph -B /build/xdph -G Ninja \
        -DCMAKE_BUILD_TYPE=Release -DCMAKE_INSTALL_PREFIX=/usr \
        -DCMAKE_INSTALL_LIBDIR=lib/aarch64-linux-gnu \
        -DCMAKE_INSTALL_LIBEXECDIR=/usr/libexec \
        -DSYSTEMD_SERVICES=OFF -DBUILD_TESTING=OFF; \
    cmake --build /build/xdph -j"$(nproc)"; \
    cmake --install /build/xdph; \
    ls -l /usr/libexec/xdg-desktop-portal-hyprland /usr/bin/hyprland-share-picker /usr/lib/aarch64-linux-gnu/libhyprtoolkit.so*

FROM ${UBUNTU_IMAGE} AS rootfs
ARG SNAPSHOT
ENV DEBIAN_FRONTEND=noninteractive
ENV PATH=/opt/brazo/node/bin:/opt/brazo/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin
ENV PLAYWRIGHT_BROWSERS_PATH=/opt/brazo/ms-playwright
COPY image/gate4/packages-runtime.txt /tmp/packages-runtime.txt
COPY artifacts/ /tmp/artifacts/
RUN apt-get update -qq && \
    apt-get install -y --no-install-recommends ca-certificates >/dev/null 2>&1
RUN rm -f /etc/apt/sources.list /etc/apt/sources.list.d/* && \
    printf 'Types: deb\nURIs: https://snapshot.ubuntu.com/ubuntu/%s/\nSuites: resolute resolute-updates resolute-security\nComponents: main restricted universe multiverse\nSigned-By: /usr/share/keyrings/ubuntu-archive-keyring.gpg\n' "$SNAPSHOT" > /etc/apt/sources.list.d/ubuntu.sources && \
    rm -rf /var/lib/apt/lists/* && apt-get update -qq && \
    apt-get install -y --allow-remove-essential --no-install-recommends --allow-downgrades \
        libc6=2.43-2ubuntu2.8 libc-bin=2.43-2ubuntu2.8 \
        coreutils-from-gnu coreutils coreutils-from-uutils- \
        $(cat /tmp/packages-runtime.txt) \
        /tmp/artifacts/fonts-noctalia-tabler_5.8.0-2ubuntu1_all.deb \
        /tmp/artifacts/luciole_1.2.0-1ubuntu1_arm64.deb \
        /tmp/artifacts/firefox_162.0.1~build1_arm64_8f8524c5336089bb39f929c5d95b8732.deb && \
    (apt-get purge -y rust-coreutils >/dev/null 2>&1 || true) && \
    rm -rf /var/lib/apt/lists/* /var/cache/apt/archives/*.deb /tmp/* /var/tmp/* && \
    id --version | grep -q 'GNU coreutils' && \
    test -x /usr/lib/firefox/firefox && test -x /usr/bin/luciole && \
    test -x /usr/libexec/xdg-desktop-portal && test -x /usr/libexec/xdg-desktop-portal-gtk && \
    test -x /usr/bin/gnome-keyring-daemon && test -x /usr/bin/pulseaudio

COPY image/setup-rootfs.sh /tmp/setup-rootfs.sh
COPY image/patch_loader_guard.py /tmp/patch_loader_guard.py
COPY image/allowed-loaders.json /tmp/allowed-loaders.json
COPY image/make-metadata.py /tmp/make-metadata.py
COPY stage-runtime/ /
COPY stage-extra/ /
COPY overlay/ /
COPY licenses/ /usr/share/doc/brazo-native/

RUN set -eux; \
    ln -sf /opt/brazo/node/bin/node /usr/local/bin/node; \
    ln -sf /opt/brazo/node/bin/npm /usr/local/bin/npm; \
    ln -sf /opt/brazo/node/bin/npx /usr/local/bin/npx; \
    ln -sf /opt/brazo/mise/bin/mise /usr/local/bin/mise; \
    ls -l /opt/brazo/node/bin/node /opt/brazo/mise/bin/mise /opt/zed/zed.app/bin/zed; \
    npm install -g --no-fund --no-audit pnpm@12.30.1 opencode-ai@1.19.6 playwright@1.66.1; \
    npm cache clean --force; \
    ln -sf /opt/brazo/node/bin/pnpm /usr/local/bin/pnpm; \
    ln -sf /opt/brazo/node/bin/opencode /usr/local/bin/opencode; \
    ln -sf /opt/brazo/node/bin/playwright /usr/local/bin/playwright; \
    /opt/brazo/node/bin/playwright install chromium

COPY --from=hook-builder /out/libbrazo-hook.so /usr/lib/libbrazo-hook.so
COPY --from=xdph-builder /usr/libexec/xdg-desktop-portal-hyprland /usr/libexec/
COPY --from=xdph-builder /usr/bin/hyprland-share-picker /usr/bin/
COPY --from=xdph-builder /usr/share/dbus-1/services/org.freedesktop.impl.portal.desktop.hyprland.service /usr/share/dbus-1/services/
COPY --from=xdph-builder /usr/share/xdg-desktop-portal/portals/hyprland.portal /usr/share/xdg-desktop-portal/portals/
COPY --from=xdph-builder /usr/lib/aarch64-linux-gnu/libhyprtoolkit.so* /usr/lib/aarch64-linux-gnu/
COPY image/gate3/overlay/ /
COPY image/gate4/overlay/ /

RUN set -eux; \
    chmod 755 /usr/lib/libbrazo-hook.so /tmp/setup-rootfs.sh \
        /usr/local/bin/brazo-session /usr/local/bin/brazo-session-stop \
        /usr/local/bin/brazo-clipboard-bridge /usr/local/bin/brazo-osk-toggle \
        /usr/local/bin/firefox /usr/local/bin/zed /usr/local/bin/brazo-osk-config \
        /usr/local/bin/brazo-session-sync-env /usr/local/bin/brazo-dotfiles \
        /usr/local/bin/brazo-help /usr/local/bin/brazo-screencast-probe \
        /usr/local/bin/brazo-display-apply; \
    fc-cache -f >/dev/null 2>&1 || true; \
    chmod 644 /etc/brazo/hypr/hyprland.lua /etc/brazo/vulkan/freedreno_icd.json \
        /etc/xdg/xdg-desktop-portal/hyprland-portals.conf; \
    bash /tmp/setup-rootfs.sh; \
    python3 /tmp/patch_loader_guard.py --root / \
        --allowlist /tmp/allowed-loaders.json \
        --report /etc/brazo/loader-report.json; \
    python3 /tmp/make-metadata.py --root / \
        --loader-report /etc/brazo/loader-report.json \
        --hook /usr/lib/libbrazo-hook.so \
        --out /etc/brazo/metadata.json; \
    rm -f /tmp/setup-rootfs.sh /tmp/patch_loader_guard.py /tmp/allowed-loaders.json /tmp/make-metadata.py /tmp/packages-runtime.txt; \
    chmod 0644 /etc/brazo/loader-report.json /etc/brazo/metadata.json; \
    ls -l /etc/brazo /usr/lib/libbrazo-hook.so /usr/bin/Hyprland /opt/brazo/mesa/lib
