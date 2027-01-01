#!/bin/bash
# Create and validate a compressed, read-only image. This never opens the
# GUI, installs the app or changes Finder preferences on the host.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
py=$(command -v "${PYTHON:-python3}")
"$py" -c 'import ds_store,mac_alias'
app=$(cat .build/last-Release.txt)
[[ -x "$app/Contents/MacOS/FlashSnip" ]] || { echo "Run ./build.sh Release first" >&2;exit 1; }
out=${1:-$root/.build/FlashSnip-1.1.1-arm64.dmg}
[[ ! -e "$out" ]] || { echo "Refusing to overwrite $out" >&2;exit 1; }
tmp=$(mktemp -d -t pinloom-ship)
mount="$tmp/volume"
attached=no
cleanup(){
    if [[ "$attached" == yes ]]; then
        hdiutil detach "$mount" -quiet || { echo "Could not unmount $mount. Keeping the staging area." >&2;return; }
    fi
    if [[ -n "$tmp" && -d "$tmp" ]]; then rm -rf -- "$tmp"; fi
}
trap cleanup EXIT
mkdir -p "$mount" "$tmp/root/.background"
ditto --norsrc --noextattr "$app" "$tmp/root/FlashSnip.app"
codesign --verify --strict --deep "$tmp/root/FlashSnip.app"
ditto --norsrc --noextattr "$app/Contents/Resources/Documentation" "$tmp/root/说明与许可"
ln -s /Applications "$tmp/root/Applications"
xcrun swift Packaging/Backdrop.swift "$tmp"
tiffutil -cathidpicheck "$tmp/install.png" "$tmp/install@2x.png" -out "$tmp/root/.background/install.tiff"
cp -X "$tmp/root/FlashSnip.app/Contents/Resources/AppIcon.icns" "$tmp/root/.VolumeIcon.icns"
hdiutil create -quiet -srcfolder "$tmp/root" -volname "FlashSnip 1.1.1" -fs HFS+ -format UDRW "$tmp/scratch.dmg"
hdiutil attach -quiet -nobrowse -noautoopen -mountpoint "$mount" "$tmp/scratch.dmg"
attached=yes
if xcrun --find SetFile >/dev/null 2>&1; then xcrun SetFile -a C "$mount";fi
"$py" Packaging/arrange.py "$mount"
hdiutil detach -quiet "$mount"
attached=no
hdiutil convert "$tmp/scratch.dmg" -format UDZO -imagekey zlib-level=9 -o "$tmp/final.dmg" -quiet
hdiutil verify "$tmp/final.dmg" -quiet
hdiutil attach -quiet -readonly -nobrowse -noautoopen -mountpoint "$mount" "$tmp/final.dmg"
attached=yes
[[ "$(readlink "$mount/Applications")" == /Applications ]]
[[ -s "$mount/说明与许可/使用指南.html" && -s "$mount/说明与许可/功能对照.html" ]]
codesign --verify --strict --deep --verbose=1 "$mount/FlashSnip.app"
"$mount/FlashSnip.app/Contents/MacOS/FlashSnip" --self-test
hdiutil detach -quiet "$mount"
attached=no
cp -X "$tmp/final.dmg" "$out"
shasum -a 256 "$out"
