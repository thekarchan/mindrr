#!/usr/bin/env bash
set -euo pipefail

stage="$1"
output="$2"
assets="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
work=$(mktemp -d "${stage}/../dmg.XXXXXX")
mountpoint="$work/volume"
mounted=false

cleanup() {
  if $mounted && ! hdiutil detach "$mountpoint" -quiet; then
    return
  fi
  rm -rf "$work"
}
trap cleanup EXIT

swift "$assets/DrawBackground.swift" "$work"
xcrun clang "$assets/BackgroundAlias.c" -framework CoreServices -o "$work/background-alias"
/usr/bin/tiffutil -cathidpicheck "$work/background.png" "$work/background@2x.png" \
  -out "$stage/.background.tiff"
cp App/Resources/AppIcon.icns "$stage/.VolumeIcon.icns"

# Write the background bookmark on the final filesystem so it survives remounting.
mkdir "$mountpoint"
hdiutil create -quiet -fs HFS+ -volname Mindrr -srcfolder "$stage" -format UDRW "$work/writable.dmg"
hdiutil attach "$work/writable.dmg" -quiet -nobrowse -noautoopen -mountpoint "$mountpoint"
mounted=true
/usr/bin/SetFile -a C "$mountpoint"
"$work/background-alias" "$mountpoint/.background.tiff" > "$work/background.alias"
swift "$assets/WriteFinderLayout.swift" "$mountpoint" "$work/background.alias"
codesign --verify --deep --strict "$mountpoint/Mindrr.app"
hdiutil detach "$mountpoint" -quiet
mounted=false
hdiutil convert "$work/writable.dmg" -quiet -format UDZO -ov -o "$output"
