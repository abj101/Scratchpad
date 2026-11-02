#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")/.."
xcodegen generate
xcodebuild -project Scratchpad.xcodeproj -scheme Scratchpad -configuration Release -derivedDataPath build build
app="build/Build/Products/Release/Scratchpad.app"
codesign --force --deep --sign - "$app"
mkdir -p build/release
ditto -c -k --sequesterRsrc --keepParent "$app" build/release/Scratchpad.zip
echo "Created build/release/Scratchpad.zip"
