#!/bin/bash
# Render Shelf's own social card and a local sample clip for the player screenshot.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p .build
chrome="${CHROME:-/Applications/Google Chrome.app/Contents/MacOS/Google Chrome}"
render_card() {
  "$chrome" --headless --no-first-run --disable-background-networking --disable-extensions \
    --user-data-dir="$PWD/.build/brand-profile" --hide-scrollbars --force-device-scale-factor=1 \
    --window-size="$1" --virtual-time-budget=2000 --screenshot="$PWD/$2" "file://$PWD/Tools/TitleCard.html"
}
render_card 1200,630 web/assets/share.png
render_card 1920,1080 .build/card.png
ffmpeg -v error -y -loop 1 -framerate 1 -i .build/card.png -t 180 -pix_fmt yuv420p -c:v libx264 -preset veryfast -tune stillimage .build/card.mp4
Tools/player-capture.sh "$PWD/.build/card.mp4" 67
