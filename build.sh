#!/bin/bash
# Builds build/SoundCloud.app (universal: Apple Silicon + Intel).
#   ./build.sh           — build
#   ./build.sh install   — build and copy to /Applications
set -euo pipefail
cd "$(dirname "$0")"

APP="build/SoundCloud.app"
SDK="$(xcrun --show-sdk-path --sdk macosx)"
MIN_OS="12.0"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" build/obj

for arch in arm64 x86_64; do
  echo "→ Compiling for $arch"
  swiftc -O -swift-version 5 -sdk "$SDK" -target "$arch-apple-macos$MIN_OS" \
    Sources/*.swift -o "build/obj/SoundCloud-$arch"
done
lipo -create build/obj/SoundCloud-arm64 build/obj/SoundCloud-x86_64 -output "$APP/Contents/MacOS/SoundCloud"

if [ ! -f build/AppIcon.icns ] || [ Tools/MakeIcon.swift -nt build/AppIcon.icns ]; then
  echo "→ Rendering icon"
  rm -rf build/AppIcon.iconset
  swift Tools/MakeIcon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Resources/bridge.js Resources/theme.css build/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
echo "✓ Built $APP"

if [ "${1:-}" = "install" ]; then
  rm -rf /Applications/SoundCloud.app
  cp -R "$APP" /Applications/
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/SoundCloud.app
  echo "✓ Installed to /Applications/SoundCloud.app"
fi
