#!/bin/bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "$0")/.." && pwd)"
VENDOR_DIR="$ROOT_DIR/Vendor/mediaremote-adapter"
OUT_DIR="$VENDOR_DIR/build"
FW_NAME="MediaRemoteAdapter"
FW_DIR="$OUT_DIR/${FW_NAME}.framework"
TEST_CLIENT="$OUT_DIR/MediaRemoteAdapterTestClient"

rm -rf "$OUT_DIR"
mkdir -p "$FW_DIR/Versions/A/Headers" "$FW_DIR/Versions/A/Resources"

ADAPTER_SOURCES=(
    "$VENDOR_DIR/src/adapter/env.m"
    "$VENDOR_DIR/src/adapter/get.m"
    "$VENDOR_DIR/src/adapter/globals.m"
    "$VENDOR_DIR/src/adapter/keys.m"
    "$VENDOR_DIR/src/adapter/now_playing.m"
    "$VENDOR_DIR/src/adapter/repeat.m"
    "$VENDOR_DIR/src/adapter/seek.m"
    "$VENDOR_DIR/src/adapter/send.m"
    "$VENDOR_DIR/src/adapter/shuffle.m"
    "$VENDOR_DIR/src/adapter/speed.m"
    "$VENDOR_DIR/src/adapter/stream.m"
    "$VENDOR_DIR/src/adapter/commands.m"
    "$VENDOR_DIR/src/adapter/test.m"
    "$VENDOR_DIR/src/private/MediaRemote.m"
    "$VENDOR_DIR/src/utility/Debounce.m"
    "$VENDOR_DIR/src/utility/helpers.m"
)

xcrun clang \
    -arch arm64 \
    -mmacosx-version-min=14.0 \
    -dynamiclib \
    -fobjc-arc \
    -fvisibility=default \
    -O2 \
    -I"$VENDOR_DIR/include" \
    -I"$VENDOR_DIR/src" \
    -install_name "@rpath/${FW_NAME}.framework/Versions/A/${FW_NAME}" \
    -framework Foundation \
    -framework AppKit \
    -framework ImageIO \
    -framework UniformTypeIdentifiers \
    "${ADAPTER_SOURCES[@]}" \
    -o "$FW_DIR/Versions/A/${FW_NAME}"

cp "$VENDOR_DIR/include/MediaRemoteAdapter.h" "$FW_DIR/Versions/A/Headers/"

cat > "$FW_DIR/Versions/A/Resources/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleExecutable</key>
    <string>MediaRemoteAdapter</string>
    <key>CFBundleIdentifier</key>
    <string>com.vandenbe.MediaRemoteAdapter</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>MediaRemoteAdapter</string>
    <key>CFBundlePackageType</key>
    <string>FMWK</string>
    <key>CFBundleShortVersionString</key>
    <string>0.1</string>
    <key>CFBundleVersion</key>
    <string>0.1.0</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
</dict>
</plist>
PLIST

ln -sfn A "$FW_DIR/Versions/Current"
ln -sfn "Versions/Current/${FW_NAME}" "$FW_DIR/${FW_NAME}"
ln -sfn "Versions/Current/Headers" "$FW_DIR/Headers"
ln -sfn "Versions/Current/Resources" "$FW_DIR/Resources"

codesign --force --sign - "$FW_DIR"

xcrun clang \
    -arch arm64 \
    -mmacosx-version-min=14.0 \
    -fobjc-arc \
    -O2 \
    -I"$VENDOR_DIR/src/test" \
    -framework Foundation \
    -framework MediaPlayer \
    "$VENDOR_DIR/src/test/main.m" \
    "$VENDOR_DIR/src/test/NowPlayingTest.m" \
    -o "$TEST_CLIENT"

codesign --force --sign - "$TEST_CLIENT"

echo "Built $FW_DIR and $TEST_CLIENT"
