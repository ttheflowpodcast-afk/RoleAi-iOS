#!/bin/bash
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
bridge="$root/MediaBridge"
if [[ -d "$bridge/LocalAV.xcframework" ]]; then exit 0; fi
source "$root/Scripts/av-options.sh"
work="$(mktemp -d "$RUNNER_TEMP/containers.XXXXXXXX")"
cd "$work"
curl --proto '=https' --fail -sSL --retry 3 https://ffmpeg.org/releases/ffmpeg-8.1.4.tar.xz -o source.tar.xz
echo '8155bdaf6640bfcec206d543a152832d1737a225eb64edf7d9e4f912f0f04bac  source.tar.xz' | shasum -a 256 -c -
tar -xf source.tar.xz
cd ffmpeg-8.1.4
sdk="$(xcrun --sdk iphoneos --show-sdk-path)"
arch="-target arm64-apple-ios26.0 -isysroot $sdk"
./configure "${av_options[@]}" --enable-videotoolbox --enable-encoder=h264_videotoolbox --enable-cross-compile --arch=arm64 --target-os=darwin \
  --sysroot="$sdk" --cc="$(xcrun --sdk iphoneos -f clang)" --disable-asm --disable-symver \
  --extra-cflags="$arch -fvisibility=hidden" --extra-ldflags="$arch" --enable-pic || { tail -60 ffbuild/config.log; exit 1; }
grep -q "CONFIG_H264_VIDEOTOOLBOX_ENCODER 1" config_components.h
make -s -j"$(sysctl -n hw.ncpu)"
xcrun --sdk iphoneos clang $arch -O2 -I. -c "$bridge/Container.c" -o Container.o
xcrun libtool -static -o "$work/libLocalAV.a" Container.o libavformat/libavformat.a libavcodec/libavcodec.a \
  libswresample/libswresample.a libavutil/libavutil.a
xcodebuild -create-xcframework -library "$work/libLocalAV.a" -headers "$bridge/include" -output "$bridge/LocalAV.xcframework"
