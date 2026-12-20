#!/bin/bash
# Capture the native controls over a local clip. See Tools/brand.sh.
set -euo pipefail
cd "$(dirname "$0")/.."
Tests/player.sh
SHELF_SHOT="$PWD/.build/player.png" .build/Check.app/Contents/MacOS/Check "$1"
cwebp -quiet -q 90 .build/player.png -o web/assets/player.webp
