#!/bin/zsh
# Builds Keepers.app into /Applications.
#   APP_DIR=~/Desktop ./build-app.sh   build somewhere else
#   UNIVERSAL=1 ./build-app.sh         one app for both Apple silicon and Intel Macs
set -e
cd "$(dirname "$0")"
ARCHS=()
[[ "$UNIVERSAL" == 1 ]] && ARCHS=(--arch arm64 --arch x86_64)
swift build -c release --product Keepers "${ARCHS[@]}"
BIN="$(swift build -c release --product Keepers "${ARCHS[@]}" --show-bin-path)"
APP="${APP_DIR:-/Applications}/Keepers.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN/Keepers" "$APP/Contents/MacOS/Keepers"
cp Resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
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
  <key>CFBundleShortVersionString</key><string>${VERSION:-1.0.0}</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>LSApplicationCategoryType</key><string>public.app-category.photography</string>
  <key>NSHighResolutionCapable</key><true/>
  <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
# Hardened runtime: stops other programs from injecting code into Keepers.
codesign --force --options runtime --sign - "$APP"
touch "$APP"
echo "Built $APP"
