#!/bin/bash
set -eu
cd "$(dirname "$0")"
bundle="ReelFrame.app/Contents"
mkdir -p .build/ReelFrame.iconset
plutil -lint Info.plist
bash Tools/swiftc.sh -O -whole-module-optimization -parse-as-library Sources/*.swift -o .build/ReelFrame
if [[ ! -s .build/ReelFrame.icns || Tools/Icon.swift -nt .build/ReelFrame.icns ]]; then
    bash Tools/swiftc.sh Tools/Icon.swift -o .build/icon
    .build/icon .build/ReelFrame.iconset
    iconutil -c icns -o .build/ReelFrame.icns .build/ReelFrame.iconset
fi
mkdir -p "$bundle/MacOS" "$bundle/Resources"
cp Info.plist "$bundle/Info.plist"
cp LICENSE .build/ReelFrame.icns "$bundle/Resources/"
install -m 755 .build/ReelFrame "$bundle/MacOS/ReelFrame"
codesign --force --sign - --timestamp=none ReelFrame.app
codesign --verify --strict --verbose=2 ReelFrame.app
printf 'Ready at %s/ReelFrame.app\n' "$PWD"
