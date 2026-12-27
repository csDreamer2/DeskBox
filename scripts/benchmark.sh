#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
case "${1:-glass}" in
    clear|blur|glass) export DESKBOX_STYLE=${1:-glass} ;;
    *) echo "usage: $0 [glass|blur|clear]" >&2; exit 2 ;;
esac
# Separate scratch directory keeps instrumentation out of regular Release builds.
flags=(--scratch-path "$PWD/.build/benchmark" -c release -Xswiftc -DDESKBOX_BENCHMARK)
swift build "${flags[@]}" --product DeskBox
binary="$(swift build "${flags[@]}" --show-bin-path)/DeskBox"
exec "$binary"
