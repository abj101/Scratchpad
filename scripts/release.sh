#!/bin/bash
# Build the Release app, ad hoc sign it, and zip it to build/release/Scratchpad.zip.
set -euo pipefail

cd "$(dirname "$0")/.."
xcodegen generate -q
xcodebuild -project Scratchpad.xcodeproj -scheme Scratchpad -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build -quiet build
app="build/Build/Products/Release/Scratchpad.app"
codesign --force --deep --sign - "$app"
codesign --verify --deep --strict "$app"
mkdir -p build/release
rm -f build/release/Scratchpad.zip
ditto -c -k --sequesterRsrc --keepParent "$app" build/release/Scratchpad.zip
echo "Created build/release/Scratchpad.zip ($(lipo -archs "$app/Contents/MacOS/Scratchpad"))"
