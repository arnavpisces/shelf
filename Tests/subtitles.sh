#!/bin/bash
# Entirely synthetic. No microphones, peers or external subtitle files.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
Tests/player.sh
player="$root/.build/Check.app/Contents/MacOS/Check"
work=$(mktemp -d /tmp/shelf-XXXXXXXX)
trap 'rm -rf "$work"' EXIT
cd "$work"
python3 "$root/Tests/cues.py"
ffmpeg -loglevel error -y -f lavfi -i 'color=c=0x314655:s=1280x720:d=48' -i pattern.wav \
  -i 1.2.srt -i 0.srt -i ./-0.8.srt -map 0:v -map 1:a -map 2:s -map 3:s -map 4:s \
  -c:v libx264 -preset ultrafast -g 25 -c:a aac -c:s srt -metadata:s:s:0 language=eng \
  -metadata:s:s:1 language=eng -metadata:s:s:2 language=hin cues.mkv
for sid in 1 2 3; do
    SHELF_TRACK=$sid "$player" "$work/cues.mkv"
done
