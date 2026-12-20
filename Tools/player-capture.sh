#!/bin/bash
# Pass a local 720p Big Buck Bunny movie. The added subtitle is a demonstration.
set -euo pipefail
cd "$(dirname "$0")/.."
player="$(Shelf.app/Contents/MacOS/shelf-engine --setup)"
tmp=$(mktemp -d /tmp/shelf-XXXXXXXX)
trap 'rm -r "$tmp"' EXIT
export SHELF_SYNC_LEVELS="$tmp/levels"
printf "1\n00:00:00,000 --> 00:00:04,000\n[Birds singing]\n" > "$tmp/example.eng.srt"
"$player" --no-config --no-osc --no-osd-bar --vo=gpu --force-window=yes --log-file=".build/mpv.log" --no-terminal --sid=1 --hwdec=videotoolbox --geometry=1900x1068 --ao=null --start="$2" --sub-file="$tmp/example.eng.srt" --script="$PWD/Player/controls.lua" --script="$PWD/Player/sync.lua" --script="$PWD/Tools/PlayerCapture.lua" "$1"
cwebp -quiet -q 90 .build/player.png -o web/assets/player.webp
