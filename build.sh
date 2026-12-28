#!/bin/bash
# Build the Rust player for Apple Silicon and Intel.
set -euo pipefail
cd "$(dirname "$0")"
export MACOSX_DEPLOYMENT_TARGET=12.0
export CARGO_TARGET_DIR="$PWD/target"
APP="build/SoundCloud.app"

for arch in aarch64 x86_64; do
  cargo build --locked --release --target "$arch-apple-darwin"
done

if [ ! -f build/AppIcon.icns ] || [ Tools/MakeIcon.swift -nt build/AppIcon.icns ]; then
  mkdir -p build
  rm -rf build/AppIcon.iconset
  swift Tools/MakeIcon.swift build/AppIcon.iconset
  iconutil -c icns build/AppIcon.iconset -o build/AppIcon.icns
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
lipo -create target/{aarch64,x86_64}-apple-darwin/release/SoundCloud -output "$APP/Contents/MacOS/SoundCloud"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp build/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"
codesign --verify --deep --strict "$APP"
echo "Built $APP"

if [ "${1:-}" = "install" ]; then
  ditto "$APP" /Applications/SoundCloud.app
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f /Applications/SoundCloud.app
  echo "Installed /Applications/SoundCloud.app"
fi
