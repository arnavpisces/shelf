#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
stage=$(mktemp -d .build/app.XXXXXXXX)
trap 'rm -rf "$stage"' EXIT
app="$stage/Shelf.app/Contents"
mkdir -p "$app"/{MacOS,Resources}
cp Info.plist "$app/"
cp Shelf.icns web/assets/{InstrumentSerif-Regular.ttf,OFL.txt} "$app/Resources/"
(cd Engine && go build -trimpath -buildvcs=false -ldflags="-s -w" -o "../$app/MacOS/shelf-engine" .) &
helper=$!
Tools/compile.sh "$app" Shelf -Osize -whole-module-optimization Sources/*.swift
wait "$helper"
cp -R Notices "$app/Resources/"
cp -R .build/media/licenses "$app/Resources/Notices/Media"
codesign --force -s - "$app/MacOS/shelf-engine"
codesign --force -s - "$stage/Shelf.app"
codesign --verify --deep --strict "$stage/Shelf.app"
if [[ -d Shelf.app ]]; then mv Shelf.app "$stage/old.app"; fi
mv "$stage/Shelf.app" Shelf.app
