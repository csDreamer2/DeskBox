#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
configuration=${1:-debug}
case "$configuration" in
    debug|release) ;;
    *) echo "用法：$0 [debug|release]" >&2; exit 2 ;;
esac
swift build --configuration "$configuration" --product DeskBox
