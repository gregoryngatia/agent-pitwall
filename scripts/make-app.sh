#!/bin/bash
# Wrap the release AgentHuddle executable in a minimal ad-hoc-signed .app bundle.
set -euo pipefail

cd "$(dirname "$0")/.."

swift build -c release

BIN_DIR="$(swift build -c release --show-bin-path)"
APP="dist/AgentHuddle.app"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN_DIR/AgentHuddle" "$APP/Contents/MacOS/AgentHuddle"
# SwiftPM resource bundle (the lobby page); main.swift looks for it in Contents/Resources.
if [ -d "$BIN_DIR/AgentHuddle_AgentHuddle.bundle" ]; then
  mkdir -p "$APP/Contents/Resources"
  cp -R "$BIN_DIR/AgentHuddle_AgentHuddle.bundle" "$APP/Contents/Resources/"
fi

ICONSET="$(mktemp -d)/AppIcon.iconset"
swift scripts/make-icon.swift "$ICONSET" >/dev/null
mkdir -p "$APP/Contents/Resources"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Agent Huddle</string>
    <key>CFBundleDisplayName</key>
    <string>Agent Huddle</string>
    <key>CFBundleIdentifier</key>
    <string>dev.agenthuddle.app</string>
    <key>CFBundleExecutable</key>
    <string>AgentHuddle</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
</dict>
</plist>
PLIST

codesign --force --sign - "$APP"

echo "Built $APP — launch with: open $APP"
