#!/usr/bin/env bash
# Launch the installed debug activity on the connected tablet and wait for resume.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

adb shell am start -W -n "${BRAZO_APPLICATION_ID}/.MainActivity"
