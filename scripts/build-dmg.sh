#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

REBUILD=false
for arg in "$@"; do
    case "$arg" in
        --rebuild)
            REBUILD=true
            ;;
        -h|--help)
            echo "Usage: $0 [--rebuild]"
            echo "  --rebuild  Rebuild build/PadFlow.app via scripts/build-app.sh before creating the DMG."
            exit 0
            ;;
        *)
            echo "Unknown option: $arg" >&2
            echo "Usage: $0 [--rebuild]" >&2
            exit 1
            ;;
    esac
done

APP="build/PadFlow.app"
if [ "$REBUILD" = true ] || [ ! -d "$APP" ]; then
    echo "Building $APP..."
    ./scripts/build-app.sh
fi

if [ ! -d "$APP" ]; then
    echo "Error: $APP not found." >&2
    exit 1
fi

echo "Verifying $APP signature..."
codesign --verify --deep --strict "$APP"

VERSION="$(/usr/libexec/PlistBuddy -c "Print :CFBundleShortVersionString" "$APP/Contents/Info.plist")"
ARCH="$(lipo -archs "$APP/Contents/MacOS/PadFlow")"
if [[ "$ARCH" == *" "* ]]; then
    ARCH_LABEL="universal"
else
    ARCH_LABEL="$ARCH"
fi

DMG_NAME="PadFlow-${VERSION}-${ARCH_LABEL}.dmg"
DMG_PATH="build/${DMG_NAME}"
STAGE_DIR="$(mktemp -d "${TMPDIR:-/tmp}/padflow-dmg.XXXXXX")"
MOUNT_DIR="$(mktemp -d "${TMPDIR:-/tmp}/padflow-mnt.XXXXXX")"

cleanup() {
    if mount | grep -q " on ${MOUNT_DIR} "; then
        hdiutil detach "$MOUNT_DIR" -quiet || hdiutil detach "$MOUNT_DIR" -force -quiet || true
    fi
    rm -rf "$STAGE_DIR" "$MOUNT_DIR"
}
trap cleanup EXIT

echo "Staging DMG contents for $DMG_NAME..."
ditto "$APP" "$STAGE_DIR/PadFlow.app"
ln -s /Applications "$STAGE_DIR/Applications"
cp LICENSE "$STAGE_DIR/LICENSE"
cp THIRD_PARTY_NOTICES.md "$STAGE_DIR/THIRD_PARTY_NOTICES.md"

cat > "$STAGE_DIR/INSTALL.txt" <<'TXT'
PadFlow — Installation Guide
============================

1. Drag PadFlow.app into the Applications folder.
2. Open PadFlow from /Applications.

First Launch (Self-Signed Build on macOS 15+)
---------------------------------------------
This release is signed with a self-signed certificate ("PadFlow Local")
rather than a paid Apple Developer ID. On first launch, macOS Gatekeeper
will block it (right-click -> Open no longer bypasses Gatekeeper on
macOS 15 Sequoia and later):
  - Click Done, then open System Settings -> Privacy & Security and click
    "Open Anyway" next to PadFlow.
  - Or strip only the download quarantine flag in Terminal and launch:
      xattr -dr com.apple.quarantine /Applications/PadFlow.app
      open /Applications/PadFlow.app

Required Permission (Only One)
------------------------------
Grant permission to /Applications/PadFlow.app in:
  - macOS 14 - 26:     System Settings -> Privacy & Security -> Accessibility
  - macOS 27.0 - 27.2: System Settings -> Privacy & Security -> Device Control and Data Access
  - macOS 27.3+:       System Settings -> Privacy & Security -> System & App Protection Override

Support & Bug Reports
---------------------
Issues (Primary):         https://github.com/rajadityaaa23/PadFlow/issues
Security Policy:          https://github.com/rajadityaaa23/PadFlow/blob/main/SECURITY.md
Report Vulnerability:     https://github.com/rajadityaaa23/PadFlow/security/advisories/new
TXT

rm -f "$DMG_PATH"
echo "Creating compressed DMG at $DMG_PATH..."
hdiutil create \
    -volname "PadFlow" \
    -srcfolder "$STAGE_DIR" \
    -ov \
    -format UDZO \
    "$DMG_PATH"

echo "Verifying DMG integrity..."
hdiutil verify "$DMG_PATH"

echo "Smoke-testing DMG mount and contents..."
hdiutil attach "$DMG_PATH" -nobrowse -readonly -mountpoint "$MOUNT_DIR" -quiet
test -d "$MOUNT_DIR/PadFlow.app"
test -L "$MOUNT_DIR/Applications"
test "$(readlink "$MOUNT_DIR/Applications")" = "/Applications"
test -f "$MOUNT_DIR/INSTALL.txt"
test -f "$MOUNT_DIR/LICENSE"
test -f "$MOUNT_DIR/THIRD_PARTY_NOTICES.md"
codesign --verify --deep --strict "$MOUNT_DIR/PadFlow.app"
hdiutil detach "$MOUNT_DIR" -quiet

SIZE_BYTES="$(stat -f%z "$DMG_PATH")"
SIZE_HUMAN="$(du -h "$DMG_PATH" | cut -f1 | tr -d ' ')"
SHA256="$(shasum -a 256 "$DMG_PATH" | awk '{print $1}')"

echo "DMG ready: $DMG_PATH"
echo "Size:      $SIZE_HUMAN ($SIZE_BYTES bytes)"
echo "SHA-256:   $SHA256"
