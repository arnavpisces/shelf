#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
if [[ ! -s app/build/decoder/libs/armeabi-v7a/libffmpegJNI.so ]]; then
    tools/audio.sh
fi
exec ./gradlew --console=plain "${1:-assembleDebug}"
