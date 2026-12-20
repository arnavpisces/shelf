#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
app=Shelf.app/Contents
mkdir -p "$app"/{MacOS,Resources}
cp Info.plist "$app/"
cp Player/{controls,sync}.lua Shelf.icns web/assets/{InstrumentSerif-Regular.ttf,OFL.txt} "$app/Resources/"
(cd Engine && go build -trimpath -buildvcs=false -ldflags="-s -w" -o "../$app/MacOS/shelf-engine" .) &
helper=$!
swiftc -Osize -whole-module-optimization -target arm64-apple-macos15.0 Sources/*.swift -o "$app/MacOS/Shelf"
wait "$helper"
cp -R Notices "$app/Resources/"
codesign --force -s - "$app/MacOS/shelf-engine"
codesign --force -s - Shelf.app
codesign --verify --deep --strict Shelf.app
