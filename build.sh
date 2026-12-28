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
  destination=/Applications/SoundCloud.app
  if [ -e "$destination" ] || [ -L "$destination" ]; then
    bundle_id="$(/usr/libexec/PlistBuddy -c 'Print CFBundleIdentifier' "$destination/Contents/Info.plist" 2>/dev/null || true)"
    if [ -L "$destination" ] || [ "$bundle_id" != "local.soundcloud.desktop" ]; then
      echo "Another app already occupies $destination" >&2
      exit 1
    fi
  fi
  # Install a complete signed bundle. Merging into 1.0 would leave obsolete
  # resources in Contents/Resources and break signature verification.
  stage="$(mktemp -d /Applications/.scd-install.XXXXXXXX)"
  restore() {
    if [ -d "$stage/previous.app" ] && [ ! -e "$destination" ]; then
      mv "$stage/previous.app" "$destination"
    fi
    if [ ! -e "$stage/previous.app" ]; then rm -rf "$stage"; fi
  }
  trap restore EXIT
  ditto "$APP" "$stage/new.app"
  codesign --verify --deep --strict "$stage/new.app"
  if [ -d "$destination" ]; then mv "$destination" "$stage/previous.app"; fi
  mv "$stage/new.app" "$destination"
  rm -rf "$stage/previous.app"
  /System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister -f "$destination"
  echo "Installed $destination"
fi
