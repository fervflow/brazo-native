#!/usr/bin/env bash
# WP0 host verification: project-local JDK/SDK/Gradle pins are present and usable.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

fail() {
    echo "FAIL: $*" >&2
    exit 1
}

echo "Checking project-pinned JDK via mise..."
JAVA_LINE="$(run_with_pinned_jdk java -version 2>&1 | head -n 1)"
echo "  $JAVA_LINE"
grep -q "21\.0\.13\.1" <<<"$JAVA_LINE" || fail "unexpected java version: $JAVA_LINE"

echo "Checking Gradle wrapper..."
[[ -x "$ROOT/android/gradlew" ]] || fail "missing executable android/gradlew"
[[ -f "$ROOT/android/gradle/wrapper/gradle-wrapper.jar" ]] || fail "missing gradle-wrapper.jar"
grep -q "gradle-${BRAZO_GRADLE_VERSION}-bin.zip" "$ROOT/android/gradle/wrapper/gradle-wrapper.properties" \
    || fail "wrapper is not pinned to Gradle $BRAZO_GRADLE_VERSION"

echo "Checking project-local Android SDK..."
[[ -d "$ANDROID_HOME" ]] || fail "missing ANDROID_HOME: $ANDROID_HOME"
[[ -d "$ANDROID_HOME/cmdline-tools/latest" ]] || fail "missing cmdline-tools"
[[ -d "$ANDROID_HOME/platform-tools" ]] || fail "missing platform-tools"
[[ -d "$ANDROID_HOME/platforms/$BRAZO_ANDROID_PLATFORM" ]] || fail "missing platform $BRAZO_ANDROID_PLATFORM"
[[ -d "$ANDROID_HOME/build-tools/$BRAZO_ANDROID_BUILD_TOOLS" ]] || fail "missing build-tools $BRAZO_ANDROID_BUILD_TOOLS"
[[ -d "$ANDROID_HOME/ndk/$BRAZO_ANDROID_NDK_VERSION" ]] || fail "missing NDK $BRAZO_ANDROID_NDK_VERSION"

SDKMANAGER_VERSION="$(run_with_pinned_jdk "$ANDROID_HOME/cmdline-tools/latest/bin/sdkmanager" --version | tr -d '\r')"
echo "  sdkmanager $SDKMANAGER_VERSION"
[[ "$SDKMANAGER_VERSION" == "$BRAZO_ANDROID_CMDLINE_TOOLS_VERSION" ]] \
    || fail "unexpected sdkmanager version: $SDKMANAGER_VERSION"

echo "PASS: host toolchain pins verified."
