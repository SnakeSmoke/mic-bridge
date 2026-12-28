#!/bin/bash
# Installs Mic Bridge.app on this Mac, and its receiver and virtual microphone on the other one.
# Usage: ./install.sh <host>
set -euo pipefail
cd "$(dirname "$0")"
host=${1:?Usage: ./install.sh <host>}
remote=.local/share/mic-bridge

arch=$(ssh -- "$host" "mkdir -p ~/.local/bin ~/$remote && uname -m")
swift build -c release --product micbridge --arch "$arch"
swift build -c release --product MicBridgeApp

bundle=.build/driver/MicBridge.driver
rm -rf "$bundle"
mkdir -p "$bundle/Contents/MacOS"
cp driver/Info.plist "$bundle/Contents/"
clang -bundle -O2 -Wall -arch "$arch" -mmacosx-version-min=13.0 -I Sources/MicBridgeDriver/include \
    Sources/MicBridgeDriver/*.c -framework CoreFoundation -framework CoreAudio -o "$bundle/Contents/MacOS/MicBridge"
codesign --force --sign - "$bundle"

app=".build/app/Mic Bridge.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS"
cp app/Info.plist "$app/Contents/"
cp "$(swift build -c release --show-bin-path)/MicBridgeApp" "$app/Contents/MacOS/"
codesign --force --sign - "$app"

# The receiver is replaced by renaming, so a running one is left alone.
scp -q -- "$(swift build -c release --arch "$arch" --show-bin-path)/micbridge" "$host:.local/bin/micbridge.new"
ssh -- "$host" "mv ~/.local/bin/micbridge.new ~/.local/bin/micbridge; rm -rf ~/$remote/MicBridge.driver"
scp -qr -- "$bundle" driver/install-driver "$host:$remote/"
if ! ssh -- "$host" "diff -rq ~/$remote/MicBridge.driver /Library/Audio/Plug-Ins/HAL/MicBridge.driver" >/dev/null 2>&1; then
    if [ ! -t 0 ]; then
        echo "Run this first, in a terminal: ssh -t $host sudo $remote/install-driver" >&2
        exit 1
    fi
    echo "Installing the virtual microphone on $host. Enter your password for that Mac."
    ssh -t -- "$host" "sudo $remote/install-driver"
fi

pkill -x MicBridgeApp || true
mkdir -p ~/Applications
rm -rf ~/Applications/"Mic Bridge.app"
cp -R "$app" ~/Applications/
defaults write local.mic-bridge host -string "$host"
open ~/Applications/"Mic Bridge.app"
echo "Done. Mic Bridge is in the menu bar."
