#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p .build
swiftc Sources/Network.swift Sources/Addons.swift Tests/AddonCheck.swift -o .build/addon-check
.build/addon-check
swiftc Sources/Network.swift Tests/TitleCheck.swift -o .build/title-check
.build/title-check
(cd Engine && go vet ./... && go test -count=1 -timeout 45s ./...)
if [[ "${1:-}" == "--play" ]]; then
  ffmpeg -v error -f lavfi -i "testsrc2=size=1920x1080:rate=24:duration=14" -c:v libx264 -preset veryfast -crf 22 -pix_fmt yuv420p -movflags +faststart -y .build/check.mp4
  printf '1\n00:00:01,000 --> 00:00:13,000\nShelf subtitles\n' > .build/check.srt
  Tests/player.sh
  .build/Check.app/Contents/MacOS/Check
fi
if [[ "${1:-}" == "--network" ]]; then
  swiftc Sources/Network.swift Tests/APIcheck.swift -o .build/network
  .build/network
  swiftc -O Sources/Network.swift Sources/Discovery.swift Tests/DiscoveryCheck.swift -o .build/discovery
  .build/discovery
fi
