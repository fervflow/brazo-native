#!/usr/bin/env bash
# Inject a physical-keyboard-like key sequence through Android's accessibility
# input filter on the connected device. Development/test helper for the Brazo
# key capture service; `adb shell input` bypasses the input filter instead.
# Usage: tools/device-key-inject-filter.sh "META_LEFT:125:DOWN,R:19:DOWN,R:19:UP,META_LEFT:125:UP"
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

SPEC="${1:?usage: $0 \"KEY[:SCAN]:DOWN|UP,...\"}"
BUILD="$ROOT/out/keyinject"
DEX="$BUILD/InjectFilter.dex"
SRC="$ROOT/tools/key-inject/InjectFilter.java"

mkdir -p "$BUILD/classes"
if [[ ! -f "$DEX" || "$SRC" -nt "$DEX" ]]; then
    ( cd "$ROOT" && mise exec -- javac \
        -source 8 -target 8 -Xlint:-options \
        -cp "$ANDROID_HOME/platforms/$BRAZO_ANDROID_PLATFORM/android.jar" \
        -d "$BUILD/classes" "$SRC" )
    "$ANDROID_HOME/build-tools/$BRAZO_ANDROID_BUILD_TOOLS/d8" \
        --output "$BUILD" "$BUILD/classes/InjectFilter.class"
    mv -f "$BUILD/classes.dex" "$DEX"
fi

adb push "$DEX" /data/local/tmp/brazo-key-inject.dex >/dev/null
adb shell "CLASSPATH=/data/local/tmp/brazo-key-inject.dex app_process /system/bin InjectFilter '$SPEC'"
