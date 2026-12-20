#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .context/tmp/modules
tmp=.context/tmp
flags=(-O -whole-module-optimization -swift-version 5 -module-cache-path "$tmp/modules" -target arm64-apple-macosx15.0)
core=(Sources/{Mesh,Koi,Paint,Land,Renderer,Score,Weave,World}.swift)
./build.sh
codesign --verify --deep --strict Vesper.app
echo 'PASS bundle signature'
Vesper.app/Contents/MacOS/Vesper --window-check
swiftc "${flags[@]}" "${core[@]}" Sources/Interface.swift Tests/StudioCheck.swift -o "$tmp/studioCheck"
"$tmp/studioCheck"
swiftc "${flags[@]}" -D AUDIO_CHECK Sources/Sound.swift Tests/SoundCheck.swift -o "$tmp/soundCheck"
"$tmp/soundCheck"
swiftc "${flags[@]}" "${core[@]}" Sources/{Sound,Movie}.swift Tests/MovieCheck.swift -o "$tmp/movieCheck"
"$tmp/movieCheck"
