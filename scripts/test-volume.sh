#!/bin/bash
# Run the optional cross-volume tests without touching any external drive.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
scratch=$(mktemp -d "$PWD/.build/volume-XXXXXXXX")
mount="$scratch/mount"
image="$scratch/test.dmg"
mkdir "$mount"
cleanup() {
    if [[ "$(stat -f %d "$mount")" != "$(stat -f %d "$scratch")" ]]; then
        hdiutil detach "$mount" || { echo "请检查测试卷 $mount" >&2; return 1; }
    fi
    if [[ -f "$image" ]]; then unlink "$image"; fi
    rmdir "$mount" "$scratch"
}
trap cleanup EXIT
hdiutil create -size 128m -fs HFS+ -volname DeskBoxQA "$image"
hdiutil attach -nobrowse -mountpoint "$mount" "$image"
[[ "$(stat -f %d "$mount")" != "$(stat -f %d "$scratch")" ]]
DESKBOX_TEST_VOLUME="$mount" DESKBOX_TEST_SMALL_IMAGE=1 swift test
