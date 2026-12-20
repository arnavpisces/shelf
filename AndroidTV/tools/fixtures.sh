#!/bin/bash
# Synthetic sources for a private ADB tunnel. No files from the user's library.
set -euo pipefail
cd "$(dirname "$0")/.."
mkdir -p build/fixtures
cd build/fixtures
printf '1\n00:00:00,250 --> 00:00:06,000\nShelf subtitle test\n\n2\n00:00:14,000 --> 00:00:23,000\nAfter seeking\n' > en.srt
ffmpeg -v error -y -f lavfi -i testsrc2=size=1920x1080:rate=24:duration=45 \
  -f lavfi -i sine=frequency=400:sample_rate=48000:duration=45 -map 0:v -map 1:a \
  -c:v libx264 -threads 4 -preset veryfast -g 48 -crf 22 -pix_fmt yuv420p -c:a aac -ac 2 -movflags faststart avc.mp4
ffmpeg -v error -y -i avc.mp4 -i en.srt -map 0 -map 1 -c copy -metadata:s:s:0 language=eng avc.mkv
for codec in ac3 eac3 truehd; do
    ffmpeg -v error -y -i avc.mkv -map 0 -c copy -c:a "$codec" -strict -2 "$codec.mkv"
done
ffmpeg -v error -y -i avc.mkv -i truehd.mkv -map 0:v -map 0:a -map 1:a -map 0:s -c copy \
  -metadata:s:a:0 language=eng -metadata:s:a:1 language=hin dual.mkv
ffmpeg -v error -y -i avc.mkv -map 0 -c copy -c:v libx265 -preset ultrafast -pix_fmt yuv420p10le -x265-params 'log-level=error:pools=4:keyint=48' hevc.mkv
ffmpeg -v error -y -i avc.mp4 -codec copy -hls_time 4 -hls_playlist_type vod hls.m3u8
ffmpeg -v error -y -i avc.mp4 -codec copy -f dash -seg_duration 4 dash.mpd
