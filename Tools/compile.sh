#!/bin/bash
# Usage: Tools/compile.sh <Contents directory> <binary name> <Swift inputs and flags...>
set -euo pipefail
app=$1; binary=$2; shift 2
Tools/build-media.sh
mkdir -p "$app"/{Frameworks,MacOS,Resources}
cp .build/media/libmpv.dylib "$app/Frameworks/"
cp Player/sync.lua "$app/Resources/"
codesign --force -s - "$app/Frameworks/libmpv.dylib"
object=".build/$binary-surface.o"
clang -fobjc-arc -DGL_SILENCE_DEPRECATION ${SHELF_TEST:+-DSHELF_TEST} -I.build/media -target arm64-apple-macos15.0 -O2 -c Player/ShelfSurface.m -o "$object"
swiftc -target arm64-apple-macos15.0 -Xcc -DGL_SILENCE_DEPRECATION -import-objc-header Player/ShelfSurface.h \
    "$@" "$object" -framework AVFoundation -framework CoreMedia -framework CoreVideo -framework QuartzCore -framework OpenGL -L.build/media -lmpv -Xlinker -rpath -Xlinker @executable_path/../Frameworks -o "$app/MacOS/$binary"
