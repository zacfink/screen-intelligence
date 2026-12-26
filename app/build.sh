#!/bin/sh
set -e
cd "$(dirname "$0")"

swift build -c release

APP_DIR="$HOME/Applications/Screen Intelligence.app"
mkdir -p "$APP_DIR/Contents/MacOS" "$APP_DIR/Contents/Resources"

cp .build/release/ScreenIntelligence "$APP_DIR/Contents/MacOS/ScreenIntelligence"

cat > "$APP_DIR/Contents/Info.plist" << 'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>
    <string>Screen Intelligence</string>
    <key>CFBundleDisplayName</key>
    <string>Screen Intelligence</string>
    <key>CFBundleIdentifier</key>
    <string>ca.zacfinkelstein.screen-intelligence</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1.0</string>
    <key>CFBundleExecutable</key>
    <string>ScreenIntelligence</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSScreenCaptureUsageDescription</key>
    <string>Screen Intelligence captures your screen so your chosen AI model can plan and carry out steps.</string>
    <key>NSAppleEventsUsageDescription</key>
    <string>Screen Intelligence opens web pages in Safari for steps that need one.</string>
    <key>NSAccessibilityUsageDescription</key>
    <string>Screen Intelligence uses Accessibility to find UI elements, avoid password fields, and perform clicks and typing.</string>
</dict>
</plist>
PLIST

IDENTITY=$(security find-identity -v -p codesigning | awk -F'"' '/Apple Development/ {print $2; exit}')
if [ -n "$IDENTITY" ]; then
    codesign --force --deep --sign "$IDENTITY" "$APP_DIR"
else
    codesign --force --deep --sign - "$APP_DIR"
fi
echo "Built: $APP_DIR (signed with: ${IDENTITY:-ad-hoc})"
