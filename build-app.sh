#!/bin/zsh
# Builds Keepers.app into /Applications (override with: APP_DIR=~/Desktop ./build-app.sh).
set -e
cd "$(dirname "$0")"
swift build -c release --product Keepers
APP="${APP_DIR:-/Applications}/Keepers.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/Keepers "$APP/Contents/MacOS/Keepers"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Keepers</string>
  <key>CFBundleDisplayName</key><string>Keepers</string>
  <key>CFBundleIdentifier</key><string>io.github.kshitishsorte.keepers</string>
  <key>CFBundleExecutable</key><string>Keepers</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
codesign --force --sign - "$APP"
touch "$APP"
echo "Built $APP"
