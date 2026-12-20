#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
tmp=.context/tmp
mkdir -p "$tmp/modules" "$tmp/Vesper.iconset"
app="$tmp/Vesper.app"
bundle="$app/Contents"
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp Info.plist "$bundle/"
cat Shaders/Vesper.metal Shaders/Koi.metal > "$bundle/Resources/Vesper.metal"
if [[ ! -f "$tmp/Vesper.icns" || Tools/Icon.swift -nt "$tmp/Vesper.icns" ]]; then
    swift -module-cache-path "$tmp/modules" Tools/Icon.swift "$tmp/icon.png"
    for size in 16 32 128 256 512; do
        for scale in 1 2; do
            suffix=""
            if [[ $scale == 2 ]]; then suffix="@2x"; fi
            sips -z $((size*scale)) $((size*scale)) "$tmp/icon.png" --out "$tmp/Vesper.iconset/icon_${size}x${size}${suffix}.png" >/dev/null
        done
    done
    iconutil -c icns "$tmp/Vesper.iconset" -o "$tmp/Vesper.icns"
fi
cp "$tmp/Vesper.icns" "$bundle/Resources/"
swiftc -target arm64-apple-macosx15.0 -swift-version 5 -O -whole-module-optimization -module-cache-path "$tmp/modules" Sources/*.swift -o "$bundle/MacOS/Vesper"
plutil -lint "$bundle/Info.plist"
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --deep "$app"
# Only replace a prior build after the new bundle passes verification.
if [[ -d Vesper.app ]]; then
    previous=$(mktemp -d "$tmp/previous.XXXXXX")
    mv Vesper.app "$previous/"
fi
mv "$app" Vesper.app
echo 'Ready: Vesper.app'
