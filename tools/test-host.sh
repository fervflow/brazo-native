#!/usr/bin/env bash
# Run host-side unit/verification tests from tests/host/.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
# shellcheck source=tools/toolchain.env.sh
source "$ROOT/tools/toolchain.env.sh"

shopt -s nullglob
TESTS=("$ROOT"/tests/host/test_*.sh)
if [[ ${#TESTS[@]} -eq 0 ]]; then
    echo "No host tests found in $ROOT/tests/host/test_*.sh"
    exit 0
fi

for test_script in "${TESTS[@]}"; do
    echo "==> $test_script"
    bash "$test_script"
done
echo "All host tests passed (${#TESTS[@]} script(s))."
