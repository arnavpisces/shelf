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
  [[ -x Shelf.app/Contents/MacOS/shelf-engine ]] || ./build.sh
  player="$(Shelf.app/Contents/MacOS/shelf-engine --setup)"

  ffmpeg -v error -f lavfi -i "testsrc2=size=1920x1080:rate=24:duration=14" -c:v libx264 -preset veryfast -crf 22 -pix_fmt yuv420p -movflags +faststart -y .build/check.mp4
  export SHELF_PLAYER="$player" SHELF_SAMPLE="$PWD/.build/check.mp4"
  (cd Engine && go test -c -o ../.build/stream-test .)
  mkdir -p .build/test-client
  cp Tests/local-playback.sh .build/test-client/shelf-engine
  chmod +x .build/test-client/shelf-engine
  swiftc Sources/Network.swift Sources/Playback.swift Tests/PlaybackCheck.swift -o .build/test-client/check
  .build/test-client/check
fi
if [[ "${1:-}" == "--network" ]]; then
  swiftc Sources/Network.swift Tests/APIcheck.swift -o .build/network
  .build/network
  swiftc -O Sources/Network.swift Sources/Discovery.swift Tests/DiscoveryCheck.swift -o .build/discovery
  .build/discovery
fi
