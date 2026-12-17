#!/usr/bin/env bash
# Install the pinned Android SDK/NDK packages into the project-local .toolchain.
# Requires the owner to have accepted the Android SDK licences in this SDK
# (interactive: sdkmanager --sdk_root="$ANDROID_HOME" --licenses).
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

if [[ ! -x "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" ]]; then
    echo "error: sdkmanager not found under $ANDROID_HOME" >&2
    exit 1
fi

if [[ ! -f "$ANDROID_HOME/licenses/android-sdk-license" ]]; then
    echo "error: Android SDK licences have not been accepted in $ANDROID_HOME" >&2
    echo "       run once:" >&2
    echo "       (cd \"$ROOT\" && mise exec -- \"$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager\" --sdk_root=\"$ANDROID_HOME\" --licenses)" >&2
    exit 1
fi

echo "Installing pinned SDK packages into $ANDROID_HOME ..."
run_with_pinned_jdk "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" \
    --sdk_root="$ANDROID_HOME" \
    --install \
    "platform-tools" \
    "platforms;${BRAZO_ANDROID_PLATFORM}" \
    "build-tools;${BRAZO_ANDROID_BUILD_TOOLS}" \
    "ndk;${BRAZO_ANDROID_NDK_VERSION}"

echo "Installed. Versions present:"
for pkg in \
    "cmdline-tools/latest/source.properties" \
    "platform-tools/source.properties" \
    "platforms/${BRAZO_ANDROID_PLATFORM}/source.properties" \
    "build-tools/${BRAZO_ANDROID_BUILD_TOOLS}/source.properties" \
    "ndk/${BRAZO_ANDROID_NDK_VERSION}/source.properties"; do
    if [[ -f "$ANDROID_HOME/$pkg" ]]; then
        { grep -E '^Pkg\.(Revision|Path)[[:space:]]*=' "$ANDROID_HOME/$pkg" || true; } | sed "s|^|  $pkg: |"
    else
        echo "  MISSING: $pkg" >&2
    fi
done
