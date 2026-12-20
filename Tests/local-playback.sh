#!/bin/bash
set -e
read -r line
[[ "$line" = *"infoHash"* ]] || exit 2
cd "$(dirname "$0")/../../.."
export SHELF_SAMPLE="$PWD/check.mp4"
exec ./stream-test -test.run TestStream -test.v
