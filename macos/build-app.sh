#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
APP_NAME="AgentMITM"
APP_DIR="$ROOT/macos/${APP_NAME}.app"
MACOS_DIR="$APP_DIR/Contents/MacOS"
RES_DIR="$APP_DIR/Contents/Resources"

mkdir -p "$MACOS_DIR" "$RES_DIR"

echo "Compiling ${APP_NAME}.app ..."
mkdir -p /tmp/mitm-swift-cache
swiftc \
  -O \
  -module-cache-path /tmp/mitm-swift-cache \
  -framework Cocoa \
  -framework WebKit \
  "$ROOT/macos/MenuBarApp.swift" \
  -o "$MACOS_DIR/$APP_NAME"

cat > "$APP_DIR/Contents/Info.plist" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key>
  <string>Agent MITM</string>
  <key>CFBundleDisplayName</key>
  <string>Agent MITM</string>
  <key>CFBundleIdentifier</key>
  <string>io.agent-mitm.app</string>
  <key>CFBundleVersion</key>
  <string>1.0.0</string>
  <key>CFBundleShortVersionString</key>
  <string>1.0.0</string>
  <key>CFBundleExecutable</key>
  <string>${APP_NAME}</string>
  <key>CFBundlePackageType</key>
  <string>APPL</string>
  <key>LSMinimumSystemVersion</key>
  <string>12.0</string>
  <key>LSUIElement</key>
  <true/>
  <key>NSAppTransportSecurity</key>
  <dict>
    <key>NSAllowsLocalNetworking</key>
    <true/>
  </dict>
  <key>MITMProjectRoot</key>
  <string>${ROOT}</string>
</dict>
</plist>
EOF

echo "Built: $APP_DIR"
echo "Run with: open \"$APP_DIR\""
