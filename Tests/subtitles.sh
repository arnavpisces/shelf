#!/bin/bash
# Entirely synthetic. No microphones, peers or external subtitle files.
set -euo pipefail
cd "$(dirname "$0")/.."
root=$PWD
player="$("$root/Shelf.app/Contents/MacOS/shelf-engine" --setup)"
work=$(mktemp -d /tmp/shelf-XXXXXXXX)
trap 'rm -rf "$work"' EXIT
cd "$work"
python3 "$root/Tests/cues.py"
ffmpeg -loglevel error -y -f lavfi -i 'color=c=0x314655:s=1280x720:d=48' -i pattern.wav \
  -i 1.2.srt -i 0.srt -i ./-0.8.srt -map 0:v -map 1:a -map 2:s -map 3:s -map 4:s \
  -c:v libx264 -preset ultrafast -g 25 -c:a aac -c:s srt -metadata:s:s:0 language=eng \
  -metadata:s:s:1 language=eng -metadata:s:s:2 language=hin cues.mkv
cat > verify.lua <<'LUA'
mp.register_event("end-file",function()
    print("Final offset "..tostring(mp.get_property_number("sub-delay")))
end)
LUA
timing() {
    export SHELF_SYNC_LEVELS="$work-$1/levels"
    mkdir "$work-$1"
    "$player" --no-config --no-osc --vo=null --ao=null --speed=2 --sid="$1" \
        --script="$root/Player/sync.lua" --script="$work/verify.lua" cues.mkv > "$1.log" 2>&1
    rm -f "$work-$1/levels"
    rmdir "$work-$1"
    tr '\r' '\n' < "$1.log" | grep -F "Final offset $2"
}
timing 1 -1.2 & one=$!
timing 2 0 & two=$!
timing 3 0.8 & three=$!
wait "$one"; wait "$two"; wait "$three"
