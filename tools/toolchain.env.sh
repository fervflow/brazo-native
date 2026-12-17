#!/usr/bin/env bash
# Project-local Android toolchain pins for Brazo Native.
# Source this from project scripts; do not add these exports to your global shell.

BRAZO_NATIVE_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
export BRAZO_NATIVE_ROOT

# Pinned versions (keep in sync with README.md and docs/2026-12-17-wp0-environment.md).
export BRAZO_ANDROID_CMDLINE_TOOLS_VERSION="19.0"
export BRAZO_ANDROID_PLATFORM="android-36"
export BRAZO_ANDROID_PLATFORM_REVISION="2"
export BRAZO_ANDROID_BUILD_TOOLS="36.0.0"
export BRAZO_ANDROID_NDK_VERSION="28.2.13676358"
export BRAZO_ANDROID_PLATFORM_TOOLS="37.0.3"
export BRAZO_GRADLE_VERSION="9.9.4"
export BRAZO_AGP_VERSION="9.5.3"
export BRAZO_JDK_PIN="21.0.13.1+2.0.LTS"
export BRAZO_APPLICATION_ID="dev.fervflow.brazonative"

export ANDROID_HOME="$BRAZO_NATIVE_ROOT/.toolchain/android-sdk"
export ANDROID_SDK_ROOT="$ANDROID_HOME"
export ANDROID_NDK_HOME="$ANDROID_HOME/ndk/$BRAZO_ANDROID_NDK_VERSION"
export ANDROID_NDK_ROOT="$ANDROID_NDK_HOME"
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

# Run a command with the project-pinned JDK from .mise.toml (never the global Java).
run_with_pinned_jdk() {
    ( cd "$BRAZO_NATIVE_ROOT" && mise exec -- "$@" )
}
