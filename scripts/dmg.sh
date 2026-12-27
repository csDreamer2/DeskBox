#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
./scripts/package.sh
version=$(plutil -extract CFBundleShortVersionString raw dist/DeskBox.app/Contents/Info.plist)
arch=$(lipo -archs dist/DeskBox.app/Contents/MacOS/DeskBox | tr ' ' '-')
name="DeskBox-$version-$arch.dmg"
work=$(mktemp -d "$PWD/dist/.dmg.XXXXXXXX")
mount="$work/mount"
cleanup() {
    if [[ -d "$mount" && "$(stat -f %d "$mount")" != "$(stat -f %d "$work")" ]]; then
        hdiutil detach "$mount" || { echo "请手动卸载 $mount" >&2; return 1; }
    fi
    rm -rf "$work"
}
trap cleanup EXIT
mkdir "$work/image" "$mount"
ditto --norsrc --noextattr dist/DeskBox.app "$work/image/DeskBox.app"
ln -s /Applications "$work/image/Applications"
hdiutil create -srcfolder "$work/image" -volname "DeskBox $version" -fs HFS+ -format UDZO "$work/$name"
hdiutil verify "$work/$name"
hdiutil attach -readonly -nobrowse -mountpoint "$mount" "$work/$name"
test "$(readlink "$mount/Applications")" = /Applications
codesign --verify --strict --verbose=2 "$mount/DeskBox.app"
cmp dist/DeskBox.app/Contents/MacOS/DeskBox "$mount/DeskBox.app/Contents/MacOS/DeskBox"
"$mount/DeskBox.app/Contents/MacOS/DeskBox" --smoke-test
hdiutil detach "$mount"
mv "$work/$name" "dist/$name"
(cd dist && shasum -a 256 "$name" > "$name.sha256" && shasum -a 256 -c "$name.sha256")
echo "已生成 $PWD/dist/$name"
