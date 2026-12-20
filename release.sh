#!/bin/bash
# Local packaging only. Publishing a release is a separate, explicit step.
set -euo pipefail
cd "$(dirname "$0")"
./build.sh
version=$(plutil -extract CFBundleShortVersionString raw Info.plist)
image="Shelf-$version-arm64.dmg"
temp=$(mktemp -d .build/image.XXXXXXXX)
trap 'rm -r "$temp"' EXIT
mkdir -p "$temp/stage"
ditto --noextattr --noqtn Shelf.app "$temp/stage/Shelf.app"
ln -s /Applications "$temp/stage/Applications"
hdiutil create -quiet -fs HFS+ -volname Shelf -srcfolder "$temp/stage" -format ULMO "$temp/$image"
hdiutil verify -quiet "$temp/$image"
mv "$temp/$image" .build/
(cd .build && shasum -a 256 "$image" > "$image.sha256" && ls -lh "$image")
