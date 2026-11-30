#!/bin/bash
# Builds Firefly and wraps it in build/Firefly.app (ad-hoc signed; no Apple developer account needed).
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release
APP=build/Firefly.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp "$(swift build -c release --show-bin-path)/Firefly" "$APP/Contents/MacOS/Firefly"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleIdentifier</key><string>edu.purdue.firefly.mac</string>
  <key>CFBundleName</key><string>Firefly</string>
  <key>CFBundleExecutable</key><string>Firefly</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.1.0</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSUIElement</key><true/>
  <key>NSScreenCaptureUsageDescription</key><string>Firefly takes a one-time screenshot to find what to highlight. It is kept in memory only and never saved.</string>
</dict></plist>
PLIST
# Ad-hoc, but with a fixed designated requirement (bundle id only) so the Screen Recording permission you
# grant survives rebuilds. A plain ad-hoc signature changes every build and macOS forgets the grant.
codesign --force --sign - --requirements '=designated => identifier "edu.purdue.firefly.mac"' "$APP"
echo "Built $APP  ->  open $APP"
