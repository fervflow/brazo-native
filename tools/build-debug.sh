#!/usr/bin/env bash
# Build the debug APK using the project-local toolchain and Gradle wrapper.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

if ! command -v mise >/dev/null 2>&1; then
    echo "error: mise not found. Install mise and run 'mise install' in $ROOT" >&2
    exit 1
fi
if [[ ! -x "$ROOT/android/gradlew" ]]; then
    echo "error: Gradle wrapper missing at $ROOT/android/gradlew" >&2
    exit 1
fi
if [[ ! -d "$ANDROID_HOME/platforms/$BRAZO_ANDROID_PLATFORM" ]]; then
    echo "error: Android SDK platform $BRAZO_ANDROID_PLATFORM not installed in $ANDROID_HOME" >&2
    echo "       run: tools/install-sdk.sh (requires SDK licences accepted in the project-local SDK)" >&2
    exit 1
fi
if [[ ! -f "$ROOT/android/app/src/main/jniLibs/arm64-v8a/libdexec.so" || ! -f "$ROOT/android/app/src/main/jniLibs/arm64-v8a/libbrazo-hook.so" ]]; then
    echo "==> Native libs missing; running tools/build-native.sh"
    "$ROOT/tools/build-native.sh"
fi
if [[ ! -f "$ROOT/android/app/src/main/jniLibs/arm64-v8a/libbrazo-display.so" ]]; then
    echo "==> Display server library missing; running tools/build-display.sh"
    "$ROOT/tools/build-display.sh"
fi
if [[ ! -f "$ROOT/android/app/src/main/jniLibs/arm64-v8a/libbrazo-audio.so" ]]; then
    echo "==> Audio bridge library missing; running tools/build-audio.sh"
    "$ROOT/tools/build-audio.sh"
fi
if [[ ! -f "$ROOT/android/app/src/main/assets/brazo-manifest-pub.pem" ]]; then
    if [[ -f "$ROOT/out/gate1/dev-signing-pub.pem" ]]; then
        mkdir -p "$ROOT/android/app/src/main/assets"
        cp "$ROOT/out/gate1/dev-signing-pub.pem" "$ROOT/android/app/src/main/assets/brazo-manifest-pub.pem"
    else
        echo "error: missing app manifest public key; run image/build-image.sh first" >&2
        exit 1
    fi
fi

echo "Building debug APK with project JDK pin $BRAZO_JDK_PIN (via mise)..."
run_with_pinned_jdk "$ROOT/android/gradlew" \
    -p "$ROOT/android" \
    --console=plain \
    assembleDebug "$@"

APK="$ROOT/android/app/build/outputs/apk/debug/app-debug.apk"
if [[ ! -f "$APK" ]]; then
    echo "error: expected APK not found: $APK" >&2
    exit 1
fi
echo "APK: $APK"
sha256sum "$APK"
