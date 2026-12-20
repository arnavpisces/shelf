#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/ShelfPreview.app/Contents
mkdir -p "$app"/{Resources,MacOS}
sed -e 's/io.github.arnavpisces.shelf/io.github.arnavpisces.shelf.preview/' -e 's/<string>Shelf<\//<string>ShelfPreview<\//g' Info.plist > "$app/Info.plist"
cp web/assets/InstrumentSerif-Regular.ttf "$app/Resources/"
Tools/compile.sh "$app" ShelfPreview -D CAPTURE Sources/*.swift Tools/Capture.swift
"$app/MacOS/ShelfPreview" -discover.region IN -discover.kind movie -setup.dismissed YES
for name in discover episodes; do
  cwebp -quiet -q 91 ".build/$name.png" -o "web/assets/$name.webp"
done
