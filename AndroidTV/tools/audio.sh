#!/bin/bash
# Build only the Media3 audio extension. Video stays on MediaCodec.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
ndk="${ANDROID_NDK_HOME:-${ANDROID_HOME:?}/ndk/27.2.12479018}"
case "$(uname)" in Darwin) host=darwin-x86_64 ;; Linux) host=linux-x86_64 ;; esac
bin="$ndk/toolchains/llvm/prebuilt/$host/bin"
test -x "$bin/clang" || { echo 'Install Android NDK 27.2.12479018 first.' >&2; exit 1; }
out="$root/app/build/decoder"
mkdir -p "$out"/{notices,libs/armeabi-v7a}
cd "$out"
sourceUrl=https://raw.githubusercontent.com/androidx/media/1.11.1/libraries/decoder_ffmpeg/src/main
while read -r sha src; do
    mkdir -p "$(dirname "$src")"
    if [[ ! -f "$src" ]]; then curl -fsSL --retry 3 "$sourceUrl/$src" -o "$src"; fi
done < "$root/tools/media3.sha256"
shasum -a 256 -c "$root/tools/media3.sha256"
read -r _ digest url < <(grep '^ffmpeg ' "$root/../Tools/media.lock")
tarball="$root/../.build/media/ffmpeg.tar"
if [[ ! -f "$tarball" ]]; then
    tarball="$out/ffmpeg.tar"
    [[ -f "$tarball" ]] || curl -fsSL --retry 3 "$url" -o "$tarball"
fi
echo "$digest  $tarball" | shasum -a 256 -c -
mkdir -p src
tar xf "$tarball" --strip-components=1 -C src
cp src/COPYING.LGPLv2.1 notices/FFmpeg-LGPL.txt
curl -fsSL --retry 3 https://raw.githubusercontent.com/androidx/media/1.11.1/LICENSE -o notices/Media3-LICENSE.txt
cd src
target=armv7a-linux-androideabi26
./configure --target-os=android --arch=arm --cpu=armv7-a --enable-cross-compile \
  --cc="$bin/$target-clang" --cxx="$bin/$target-clang++" --ar="$bin/llvm-ar" \
  --ranlib="$bin/llvm-ranlib" --strip="$bin/llvm-strip" --nm="$bin/llvm-nm" \
  --enable-static --disable-shared --disable-doc --disable-programs --disable-debug \
  --disable-avdevice --disable-avformat --disable-avfilter --disable-swscale \
  --disable-autodetect --disable-network --disable-everything --enable-small --enable-pic \
  --enable-decoder=aac,ac3,eac3,dca,truehd,mlp,mp3,flac,alac,opus,vorbis,mp2 \
  --extra-cflags="-Os -fPIC -ffunction-sections -fdata-sections"
make -j6 > ../make.log
"$bin/$target-clang++" -std=c++17 -shared -fPIC -Os -idirafter . -Wl,--gc-sections -Wl,-z,defs \
  -Wl,-soname,libffmpegJNI.so -static-libstdc++ ../jni/ffmpeg_jni.cc \
  libavcodec/libavcodec.a libswresample/libswresample.a libavutil/libavutil.a \
  -llog -lm -o ../libs/armeabi-v7a/libffmpegJNI.so
"$bin/llvm-strip" --strip-unneeded ../libs/armeabi-v7a/libffmpegJNI.so
ls -lh ../libs/armeabi-v7a
