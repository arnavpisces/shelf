#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/../../Engine"
ndk="${ANDROID_NDK_HOME:-${ANDROID_HOME:?}/ndk/27.2.12479018}"
case "$(uname)" in Darwin) host=darwin-x86_64 ;; Linux) host=linux-x86_64 ;; esac
export GOOS=android GOARCH=arm GOARM=7 CGO_ENABLED=1
export CC="$ndk/toolchains/llvm/prebuilt/$host/bin/armv7a-linux-androideabi26-clang"
export CXX="${CC}++"
out=../AndroidTV/app/build/engine/armeabi-v7a
mkdir -p "$out"
go build -tags nowebtorrent -mod=readonly -buildmode=c-shared -trimpath -buildvcs=false \
    -ldflags="-s -w -extldflags=-static-libstdc++" -o "$out/libshelf.so" .
