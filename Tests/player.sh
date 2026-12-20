#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
app=.build/Check.app/Contents
mkdir -p "$app/MacOS"
(cd Engine && go test -c -o ../.build/stream-test .)
cp Tests/local-playback.sh "$app/MacOS/shelf-engine"
chmod +x "$app/MacOS/shelf-engine"
SHELF_TEST=1 Tools/compile.sh "$app" Check -D SHELF_TEST -Osize -whole-module-optimization Sources/{Network,Addons,OnlineSubtitles,Playback,EpisodeDrawer,PlayerView,Design}.swift Tests/PlaybackCheck.swift
