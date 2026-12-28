#!/bin/bash
# Builds everything that `mic-bridge setup` installs into dist/. Arguments are passed on to swift build.
set -euo pipefail
cd "$(dirname "$0")"

release() {
    swift build -c release "$@"
}

rm -rf dist
app="dist/Mic Bridge.app"
driver=dist/remote/MicBridge.driver
mkdir -p "$app/Contents/MacOS" "$driver/Contents/MacOS"

release "$@" --product MicBridgeApp
cp app/Info.plist "$app/Contents/"
cp "$(release "$@" --show-bin-path)/MicBridgeApp" "$app/Contents/MacOS/"

# The other Mac can have another kind of processor, so its parts are built for both.
for arch in arm64 x86_64; do
    release "$@" --arch "$arch" --product micbridge
done
lipo -create -output dist/remote/micbridge \
    "$(release "$@" --arch arm64 --show-bin-path)/micbridge" \
    "$(release "$@" --arch x86_64 --show-bin-path)/micbridge"
clang -bundle -O2 -Wall -arch arm64 -arch x86_64 -mmacosx-version-min=13.0 \
    -I Sources/MicBridgeDriver/include Sources/MicBridgeDriver/*.c \
    -framework CoreFoundation -framework CoreAudio -o "$driver/Contents/MacOS/MicBridge"
cp driver/Info.plist "$driver/Contents/"
cp driver/install-driver dist/remote/

codesign --force --sign - "$app" "$driver" dist/remote/micbridge
