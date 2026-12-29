#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

OUT_PATH="${1:-docs/images/hud-and-popover-preview.png}"
mkdir -p "$(dirname "$OUT_PATH")"

echo "Interactive macOS screenshot capture (PadFlow never requests Screen Recording permission)."
echo "Select the PadFlow menu bar popover or HUD region to save into: $OUT_PATH"
screencapture -i -o "$OUT_PATH"

if [ -f "$OUT_PATH" ]; then
    echo "Saved screenshot to $OUT_PATH"
    sips -g pixelWidth -g pixelHeight "$OUT_PATH" >/dev/null 2>&1 && sips -g pixelWidth -g pixelHeight "$OUT_PATH" || true
else
    echo "Capture cancelled; no file written."
fi
