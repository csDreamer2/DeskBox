#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build.sh release
binary="$(swift build --configuration release --show-bin-path)/DeskBox"
plutil -lint Resources/Info.plist
mkdir -p dist
stage=$(mktemp -d "$PWD/dist/.package.XXXXXXXX")
trap 'rm -rf "$stage"' EXIT
bundle="$stage/DeskBox.app"
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
swift scripts/icon.swift "$stage/DeskBox.iconset"
iconutil -c icns "$stage/DeskBox.iconset" -o "$bundle/Contents/Resources/DeskBox.icns"
install -m 755 "$binary" "$bundle/Contents/MacOS/DeskBox"
install -m 644 Resources/Info.plist "$bundle/Contents/Info.plist"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict --verbose=2 "$bundle"

# Only replace the previous build once the new bundle has passed verification.
output="$PWD/dist/DeskBox.app"
if [[ -e "$output" ]]; then
    if [[ -L "$output" || "$(plutil -extract CFBundleIdentifier raw "$output/Contents/Info.plist")" != local.deskbox.DeskBox ]]; then
        echo "目标并非本项目的应用包，已停止：$output" >&2
        exit 1
    fi
    mv "$output" "$stage/previous.app"
fi
if ! mv "$bundle" "$output"; then
    if [[ -d "$stage/previous.app" ]]; then
        trap - EXIT
        mv "$stage/previous.app" "$output"
    fi
    exit 1
fi
echo "已生成 $output"
