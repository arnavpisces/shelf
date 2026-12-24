#!/bin/bash
# Build one replaceable LGPL media library with native Apple silicon decoding.
set -euo pipefail
cd "$(dirname "$0")/.."
cache="$PWD/.build/media"
version=$(cat Tools/build-media.sh Tools/media.lock Tools/direct-render.py Tools/shelf-frame.h Tools/shelf-render.h | shasum -a256)
if [[ -s "$cache/libmpv.dylib" && -f "$cache/mpv/client.h" && -d "$cache/licenses" && "$(cat "$cache/version" 2>/dev/null)" == "$version" ]]; then exit 0; fi
work=$(mktemp -d /tmp/shelf-media.XXXXXXXX)
trap 'rm -rf "$work"' EXIT
mkdir -p "$cache"
while read -r key digest url; do
    file="$cache/$key.tar"
    if [[ ! -s "$file" ]]; then curl -fsSL --retry 3 "$url" -o "$file.tmp"; mv "$file.tmp" "$file"; fi
    echo "$digest  $file" | shasum -a256 -c -
    mkdir "$work/$key"
    tar -xf "$file" -C "$work/$key" --strip-components=1
done < Tools/media.lock
[[ -x "$cache/venv/bin/python" ]] || python3 -m venv "$cache/venv"
export PATH="$cache/venv/bin:$PATH"
python -m pip install meson==1.12.1 ninja==1.13.2 Mako==1.4.3 Jinja2==3.1.6 packaging==26.4
cd "$work"
export prefix="$PWD/prefix" PKG_CONFIG_LIBDIR="$PWD/prefix/lib/pkgconfig" MACOSX_DEPLOYMENT_TARGET=15.0
export CFLAGS="-Os -fPIC -ffunction-sections -fdata-sections" CXXFLAGS="-Os -fPIC" OBJCFLAGS="-Os -fPIC"
export PKG_CONFIG_PATH="$PKG_CONFIG_LIBDIR"
staticlib() {
  name=$1; shift
  meson setup "obj-$name" "$name" --prefix="$prefix" --libdir=lib --buildtype=minsize -Ddefault_library=static -Dauto_features=disabled -Db_ndebug=true --wrap-mode=nofallback "$@"
  meson compile -C "obj-$name" -j4
  meson install -C "obj-$name"
}
(
cp -R vulkan/. placebo/3rdparty/Vulkan-Headers/
cp -R glad/. placebo/3rdparty/glad/
cp -R fast_float/. placebo/3rdparty/fast_float/
staticlib placebo -Ddemos=false -Dopengl=enabled
)
(
staticlib freetype
staticlib fribidi -Dtests=false -Ddocs=false
staticlib harfbuzz -Dfreetype=enabled -Dcoretext=enabled
staticlib libass -Dcoretext=enabled
)
(
make -C lua/src -j3 liblua.a MYCFLAGS="-DLUA_USE_MACOSX -fPIC"
mkdir -p "$prefix/lib/pkgconfig" "$prefix/include/lua"
cp lua/src/liblua.a "$prefix/lib"
cp lua/src/*.h "$prefix/include/lua/"
cat > "$prefix/lib/pkgconfig/lua52.pc" <<EOF
Name: Lua
Description: Lua
Version: 5.2.4
Libs: -L$prefix/lib -llua
Cflags: -I$prefix/include/lua
EOF
)
(
staticlib dav1d -Denable_tests=false -Denable_tools=false
cd ffmpeg
./configure --prefix="$prefix" --enable-static --disable-shared --disable-autodetect --disable-programs --disable-doc --disable-debug --enable-pic --enable-small --enable-optimizations --enable-zlib --enable-bzlib --enable-iconv --enable-videotoolbox --enable-audiotoolbox --enable-securetransport --enable-libdav1d --pkg-config-flags=--static --disable-avdevice --disable-encoders --enable-encoder=png,mjpeg,rawvideo,pcm_s16le --disable-muxers --enable-muxer=matroska,mp4,image2,mjpeg,spdif,adts --disable-indevs --disable-outdevs --disable-decoders --enable-decoder='h264,hevc,mpeg1video,mpeg2video,mpeg4,mjpeg,vp8,vp9,libdav1d,av1,prores,vc1,wmv*,rawvideo,ffv1,png,webp,gif,bmp,tiff,msmpeg4*,h263*,flv,aac*,ac3*,eac3,dca,truehd,mlp,mp1*,mp2*,mp3*,alac,opus,vorbis,flac,pcm*,wmav*,wmap*,wavpack,ape,ass,ssa,srt,subrip,text,webvtt,movtext,pgssub,dvdsub,dvbsub,xsub,microdvd,sami,subviewer*,cc_dec' --disable-hwaccels --enable-hwaccel='*_videotoolbox' --disable-filters --enable-filter='aresample,format,aformat,split,asplit,abuffer,abuffersink,buffer,buffersink,asetnsamples,astats,ametadata,anull,anullsink,null,nullsink,volume,scale,pan,atempo,transpose,hflip,vflip,rotate,lowpass,highpass,trim,atrim,fps,yadif,bwdif,setsar,setpts,asetpts,crop,pad,adelay,afade,rubberband,equalizer' --disable-protocols --enable-protocol=file,pipe,http,https,tls,tcp,crypto,data,httpproxy --extra-cflags="-mmacosx-version-min=15.0 -Os"
make -j5
make install
)
(
python3 "$cache/../../Tools/direct-render.py"
# Swift clipboard integration is part of the standalone macOS player.
sed -i '' 's|#if HAVE_COCOA|#if 0|' mpv/player/clipboard/clipboard.c
sed -i '' 's|.*player/clipboard/clipboard-mac.m.*|                     )|' mpv/meson.build
sed -i '' 's|#if HAVE_COCOA|#if HAVE_COCOA \&\& HAVE_SWIFT|' mpv/input/input.c mpv/player/main.c
)
(
staticlib mpv -Dcplayer=false -Dlibmpv=true -Dgpl=false -Dbuild-date=false -Diconv=enabled -Dzlib=enabled -Dcoreaudio=enabled -Dlua=lua52 -Dcocoa=enabled -Dgl-cocoa=enabled -Dvideotoolbox-gl=enabled -Dplain-gl=enabled
)
(
cd "$prefix/lib"
clang++ -dynamiclib -o libmpv.dylib -install_name @rpath/libmpv.dylib -Wl,-dead_strip -Wl,-exported_symbol,'_mpv_*' -Wl,-force_load,libmpv.a libass.a libharfbuzz.a libfribidi.a libfreetype.a libavformat.a libavcodec.a libavfilter.a libavutil.a libswresample.a libswscale.a libplacebo.a libdav1d.a liblua.a -framework CoreAudio -framework AudioUnit -framework AudioToolbox -framework CoreMedia -framework CoreVideo -framework CoreGraphics -framework CoreFoundation -framework ApplicationServices -framework CoreText -framework OpenGL -framework VideoToolbox -framework AVFoundation -framework Cocoa -framework Security -framework IOSurface -framework IOKit -framework QuartzCore -lz -lbz2 -liconv -lresolv
strip -x libmpv.dylib
otool -L libmpv.dylib
)
mkdir -p "$cache/licenses"
cp prefix/lib/libmpv.dylib "$cache/"
cp -R prefix/include/mpv "$cache/"
for file in mpv/{Copyright,LICENSE.LGPL} ffmpeg/{COPYING.LGPLv2.1,LICENSE.md} dav1d/COPYING \
    freetype/{LICENSE.TXT,docs/FTL.TXT} fribidi/COPYING harfbuzz/COPYING libass/COPYING \
    lua/doc/readme.html placebo/LICENSE glad/LICENSE fast_float/LICENSE-MIT vulkan/LICENSES/*.txt; do
    cp "$file" "$cache/licenses/${file//\//-}"
done
echo "$version" > "$cache/version"
