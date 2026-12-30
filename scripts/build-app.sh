#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

INSTALL=false
for arg in "$@"; do
    case "$arg" in
        --install)
            INSTALL=true
            ;;
        -h|--help)
            echo "Usage: $0 [--install]"
            echo "  --install  Quit running PadFlow, install to /Applications/PadFlow.app, verify signature, and launch."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--install]" >&2
            exit 1
            ;;
    esac
done

ASSETS_DIR=Assets
if [ ! -f "$ASSETS_DIR/PadFlow.icns" ] || [ ! -f "$ASSETS_DIR/MenuBarIconTemplate.pdf" ] || [ ! -f "$ASSETS_DIR/PadFlowLogo.png" ]; then
    echo "Generating missing brand assets..."
    swift scripts/generate-assets.swift
fi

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
cp LICENSE "$APP/Contents/Resources/LICENSE"
cp THIRD_PARTY_NOTICES.md "$APP/Contents/Resources/THIRD_PARTY_NOTICES.md"
cp "$ASSETS_DIR/PadFlow.icns" "$APP/Contents/Resources/PadFlow.icns"
cp "$ASSETS_DIR/MenuBarIconTemplate.pdf" "$APP/Contents/Resources/MenuBarIconTemplate.pdf"
cp "$ASSETS_DIR/PadFlowLogo.png" "$APP/Contents/Resources/PadFlowLogo.png"

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleIdentifier</key>
    <string>local.padflow</string>
    <key>CFBundleName</key>
    <string>PadFlow</string>
    <key>CFBundleExecutable</key>
    <string>PadFlow</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleIconFile</key>
    <string>PadFlow</string>
    <key>CFBundleShortVersionString</key>
    <string>1.0.1</string>
    <key>CFBundleVersion</key>
    <string>2</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>LSUIElement</key>
    <true/>
</dict>
</plist>
PLIST

# Sign nested framework and test client with PadFlow Local BEFORE signing the app bundle.
codesign --force --sign "PadFlow Local" "$APP/Contents/Frameworks/MediaRemoteAdapter.framework"
codesign --force --sign "PadFlow Local" "$APP/Contents/Helpers/MediaRemoteAdapterTestClient"
codesign --force --sign "PadFlow Local" --entitlements PadFlow.entitlements "$APP"
codesign --verify --deep --strict "$APP"
echo "Built and verified $APP"

if [ "$INSTALL" = true ]; then
    DEST=/Applications/PadFlow.app
    echo "Stopping any running PadFlow instance..."
    osascript -e 'tell application id "local.padflow" to quit' >/dev/null 2>&1 || true
    pkill -x PadFlow >/dev/null 2>&1 || true
    for _ in $(seq 1 25); do
        if ! pgrep -x PadFlow >/dev/null 2>&1; then
            break
        fi
        sleep 0.2
    done
    if pgrep -x PadFlow >/dev/null 2>&1; then
        pkill -9 -x PadFlow >/dev/null 2>&1 || true
        sleep 0.3
    fi

    rm -rf "$DEST"
    ditto "$APP" "$DEST"
    codesign --verify --deep --strict "$DEST"
    echo "Installed and verified $DEST"
    open "$DEST"
    echo "Launched $DEST"
fi
