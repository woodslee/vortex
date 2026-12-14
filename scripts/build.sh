#!/bin/zsh
set -euo pipefail
PROJECT_DIR="${0:A:h:h}"
APP_DIR="$PROJECT_DIR/build/Vortex.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources" "$PROJECT_DIR/build/ModuleCache"
cp "$PROJECT_DIR/Resources/Info.plist" "$APP_DIR/Contents/Info.plist"
cp "$PROJECT_DIR/Resources/Vortex.metal" "$APP_DIR/Contents/Resources/Vortex.metal"
xcrun swiftc -O -swift-version 5 -target "$(uname -m)-apple-macos14.0" \
  -module-cache-path "$PROJECT_DIR/build/ModuleCache" \
  -framework AppKit -framework MetalKit -framework ScreenCaptureKit -framework CoreMedia \
  -framework CoreVideo -framework Carbon -framework ImageIO -framework UniformTypeIdentifiers \
  "$PROJECT_DIR"/Sources/*.swift -o "$APP_DIR/Contents/MacOS/Vortex"
if [[ ! -f "$APP_DIR/Contents/Resources/AppIcon.icns" ]]; then
  xcrun swift -module-cache-path "$PROJECT_DIR/build/ModuleCache" "$PROJECT_DIR/scripts/make-icon.swift" "$PROJECT_DIR/build"
  iconutil -c icns "$PROJECT_DIR/build/AppIcon.iconset" -o "$APP_DIR/Contents/Resources/AppIcon.icns"
fi
codesign --force --sign - --identifier studio.vortex.desktop "$APP_DIR"
print "Built: $APP_DIR"
