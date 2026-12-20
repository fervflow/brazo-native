#!/bin/bash
# Brazo Native Gate 3 guest environment, sourced by brazo-session and by
# diagnostic/test commands that need Mesa/Vulkan, Hyprland or desktop settings.
# The app sets BRAZO_ROOT to the host rootfs path and XDG_RUNTIME_DIR to the
# app-private runtime directory (both are real host paths visible to hooks).
export PATH=/opt/brazo/node/bin:/opt/brazo/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin
export XDG_SESSION_TYPE=wayland
export XDG_CURRENT_DESKTOP=Hyprland
export XDG_SESSION_DESKTOP=Hyprland
export XDG_SESSION_CLASS=user
export XDG_DATA_DIRS=/usr/local/share:/usr/share
export XDG_CONFIG_DIRS=/etc/xdg
export PLAYWRIGHT_BROWSERS_PATH=/opt/brazo/ms-playwright
export EDITOR="${EDITOR:-zed --wait}"
export VISUAL="${VISUAL:-zed --wait}"
export BROWSER="${BROWSER:-firefox}"
export MOZ_ENABLE_WAYLAND=1
export MOZ_SHM_NO_SEALS=1
export MOZ_DISABLE_CONTENT_SANDBOX=1
export MOZ_DISABLE_GMP_SANDBOX=1
export MOZ_DISABLE_RDD_SANDBOX=1
export MOZ_DISABLE_SOCKET_PROCESS_SANDBOX=1

if [ -n "${BRAZO_ROOT:-}" ]; then
    MESA_DIR="$BRAZO_ROOT/opt/brazo/mesa"
    if [ -d "$MESA_DIR" ]; then
        export LD_LIBRARY_PATH="$MESA_DIR/lib${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"
        export LIBGL_DRIVERS_PATH="$MESA_DIR/lib/dri"
        export GBM_BACKENDS_PATH="$MESA_DIR/lib/gbm"
        # ICD JSON uses a soname resolved through LD_LIBRARY_PATH.
        if [ -f "${BRAZO_ROOT}/etc/brazo/vulkan/freedreno_icd.json" ]; then
            export VK_ICD_FILENAMES="${BRAZO_ROOT}/etc/brazo/vulkan/freedreno_icd.json"
            export VK_DRIVER_FILES="$VK_ICD_FILENAMES"
        fi
    fi
fi

if [ "${BRAZO_SOFTWARE:-0}" = 1 ]; then
    export MESA_LOADER_DRIVER_OVERRIDE=softpipe
    export GALLIUM_DRIVER=softpipe
    export LIBGL_ALWAYS_SOFTWARE=1
    unset VK_ICD_FILENAMES VK_DRIVER_FILES FD_KGSL_ENABLE_DMABUF HYPRLAND_ANDROID_DMABUF
else
    export MESA_LOADER_DRIVER_OVERRIDE=kgsl
    export FD_KGSL_ENABLE_DMABUF=1
    # Hyprland's Android-patched linux-dmabuf v3 path: accepts linear KGSL
    # client buffers (Vulkan Wayland WSI, Chromium/ANGLE) without a DRM node.
    # Aquamarine's nested output still presents to the host over SHM because
    # the host advertises no linux-dmabuf global.
    export HYPRLAND_ANDROID_DMABUF=1
fi

export AQ_NO_KMS_REQUIREMENT=1
export AQ_NO_MODIFIERS=1
export AQ_WAYLAND_REFRESH_MHZ="${AQ_WAYLAND_REFRESH_MHZ:-60000}"
export AQ_WAYLAND_SWAPCHAIN="${AQ_WAYLAND_SWAPCHAIN:-2}"
export HYPRLAND_SHM_DAMAGE=1
export HYPRLAND_EGL_SURFACELESS=1
export HYPRLAND_EGL_NO_MODIFIERS=1
export HYPRLAND_NO_SD_NOTIFY=1
export HYPRLAND_NO_SD_VARS=1
export HYPRLAND_NO_RT=1
export XWAYLAND_NO_GLAMOR=1
export QT_QPA_PLATFORM=wayland
export GDK_BACKEND=wayland
export SDL_VIDEODRIVER=wayland
export MALLOC_ARENA_MAX=2
export MESA_SHADER_CACHE_MAX_SIZE=128M
export XKB_DEFAULT_RULES=evdev
export XKB_DEFAULT_MODEL=pc105
export XKB_DEFAULT_LAYOUT=us
