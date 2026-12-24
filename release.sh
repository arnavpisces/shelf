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
cp "Tools/Start Here.txt" "$temp/stage/Start Here.txt"
hdiutil create -quiet -fs HFS+ -volname Shelf -srcfolder "$temp/stage" -format ULMO "$temp/$image"
hdiutil verify -quiet "$temp/$image"
mv "$temp/$image" .build/
(cd .build && shasum -a 256 "$image" > "$image.sha256" && ls -lh "$image")
# Keep the exact upstream source archives and local build recipe available
# alongside the binary for redistribution, outside the installer.
sources="Shelf-$version-media-sources.zip"
mkdir -p "$temp/source/Tools" "$temp/source/.build/media"
cp Tools/{build-media.sh,media.lock,direct-render.py,shelf-frame.h,shelf-render.h} "$temp/source/Tools/"
while read -r name digest url; do
    file=".build/media/$name.tar"
    echo "$digest  $file" | shasum -a256 -c - >/dev/null
    cp "$file" "$temp/source/.build/media/"
done < Tools/media.lock
(cd "$temp/source" && zip -q -0 -X -r "../$sources" Tools .build/media)
mv "$temp/$sources" .build/
(cd .build && shasum -a 256 "$sources" > "$sources.sha256")
