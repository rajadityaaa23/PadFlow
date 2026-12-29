#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

./scripts/build-mediaremote-adapter.sh

swift build -c release
APP=build/PadFlow.app
VENDOR_DIR=Vendor/mediaremote-adapter
FW_SRC="$VENDOR_DIR/build/MediaRemoteAdapter.framework"
HELPER_SRC="$VENDOR_DIR/build/MediaRemoteAdapterTestClient"
SCRIPT_SRC="$VENDOR_DIR/bin/mediaremote-adapter.pl"

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Frameworks" "$APP/Contents/Helpers" "$APP/Contents/Resources"

cp "$(swift build -c release --show-bin-path)/PadFlow" "$APP/Contents/MacOS/"
# Bundle MediaRemoteAdapter.framework without linking PadFlow against it.
ditto "$FW_SRC" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
cp "$HELPER_SRC" "$APP/Contents/Helpers/MediaRemoteAdapterTestClient"
chmod +x "$APP/Contents/Helpers/MediaRemoteAdapterTestClient"
cp "$SCRIPT_SRC" "$APP/Contents/Resources/mediaremote-adapter.pl"
cp "$VENDOR_DIR/LICENSE" "$APP/Contents/Resources/mediaremote-adapter-LICENSE"

cat > "$APP/Contents/Info.plist" <<P
<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>local.padflow</string>
<key>CFBundleName</key><string>PadFlow</string>
<key>CFBundleExecutable</key><string>PadFlow</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
P

# Sign nested framework and test client with PadFlow Local BEFORE signing the app bundle.
codesign --force --sign "PadFlow Local" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign --force --sign "PadFlow Local" "$APP/Contents/Helpers/MediaRemoteAdapterTestClient"
codesign --force --sign "PadFlow Local" --entitlements PadFlow.entitlements "$APP"
echo "Built $APP"
