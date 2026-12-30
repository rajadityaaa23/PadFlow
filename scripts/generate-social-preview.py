#!/usr/bin/env python3
"""Generate docs/social-preview.png (1280x640, <1 MB) using local assets and headless Chrome.

Uses only Python stdlib, local repository images (Assets/PadFlowLogo.png and
docs/images/padflow-hero.jpg), system fonts, and a local Google Chrome binary.
No remote fonts, CDNs, or network requests are used.
"""

from __future__ import annotations

import base64
import pathlib
import struct
import subprocess
import sys
import tempfile

ROOT = pathlib.Path(__file__).resolve().parent.parent
LOGO_PATH = ROOT / "Assets" / "PadFlowLogo.png"
HERO_PATH = ROOT / "docs" / "images" / "padflow-hero.jpg"
OUTPUT_PATH = ROOT / "docs" / "social-preview.png"
CHROME_CANDIDATES = [
    pathlib.Path("/Applications/Google Chrome.app/Contents/MacOS/Google Chrome"),
    pathlib.Path("/Applications/Chromium.app/Contents/MacOS/Chromium"),
]


def data_uri(path: pathlib.Path, mime: str) -> str:
    encoded = base64.b64encode(path.read_bytes()).decode("ascii")
    return f"data:{mime};base64,{encoded}"


def find_chrome() -> pathlib.Path:
    for candidate in CHROME_CANDIDATES:
        if candidate.is_file():
            return candidate
    raise FileNotFoundError(
        "Google Chrome / Chromium not found at expected macOS application paths."
    )


def build_html(logo_uri: str, hero_uri: str) -> str:
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8" />
<style>
  * {{
    box-sizing: border-box;
    margin: 0;
    padding: 0;
  }}
  html, body {{
    width: 1280px;
    height: 640px;
    overflow: hidden;
    font-family: -apple-system, BlinkMacSystemFont, "SF Pro Display", "Helvetica Neue", Helvetica, Arial, sans-serif;
    background: #0d1117;
    color: #f5f7fa;
    -webkit-font-smoothing: antialiased;
  }}
  .canvas {{
    position: relative;
    width: 1280px;
    height: 640px;
    padding: 84px 84px;
    display: flex;
    align-items: center;
    justify-content: space-between;
    gap: 44px;
    background:
      radial-gradient(520px 360px at 14% 22%, rgba(251, 146, 60, 0.14), transparent 70%),
      radial-gradient(480px 340px at 18% 82%, rgba(52, 211, 153, 0.10), transparent 70%),
      radial-gradient(540px 420px at 84% 38%, rgba(56, 189, 248, 0.16), transparent 72%),
      linear-gradient(135deg, #0b0f16 0%, #111827 52%, #0d1320 100%);
  }}
  .border-frame {{
    position: absolute;
    inset: 0;
    border: 1px solid rgba(255, 255, 255, 0.08);
    pointer-events: none;
  }}
  .left {{
    flex: 0 0 500px;
    display: flex;
    flex-direction: column;
    justify-content: center;
    gap: 24px;
  }}
  .brand {{
    display: flex;
    align-items: center;
    gap: 18px;
  }}
  .logo {{
    width: 80px;
    height: 80px;
    display: block;
    filter: drop-shadow(0 10px 24px rgba(0, 0, 0, 0.45));
  }}
  .wordmark {{
    font-size: 58px;
    font-weight: 700;
    letter-spacing: -0.035em;
    line-height: 1.02;
    color: #f8fafc;
  }}
  .tagline {{
    font-size: 30px;
    font-weight: 500;
    line-height: 1.32;
    letter-spacing: -0.015em;
    color: #dbe4f0;
  }}
  .tagline .accent {{
    color: #6ee7b7;
    font-weight: 600;
  }}
  .zones {{
    display: flex;
    flex-wrap: wrap;
    gap: 10px;
    margin-top: 2px;
  }}
  .pill {{
    display: inline-flex;
    align-items: center;
    gap: 7px;
    padding: 7px 12px;
    border-radius: 999px;
    background: rgba(255, 255, 255, 0.06);
    border: 1px solid rgba(255, 255, 255, 0.12);
    font-size: 14px;
    font-weight: 500;
    color: #cbd5e1;
  }}
  .dot {{
    width: 8px;
    height: 8px;
    border-radius: 999px;
    display: inline-block;
  }}
  .meta {{
    font-size: 15px;
    font-weight: 450;
    color: #94a3b8;
    letter-spacing: 0.01em;
    margin-top: 2px;
  }}
  .right {{
    flex: 0 0 568px;
    display: flex;
    align-items: center;
    justify-content: center;
  }}
  .hero-card {{
    position: relative;
    width: 568px;
    height: 368px;
    border-radius: 22px;
    overflow: hidden;
    border: 1px solid rgba(255, 255, 255, 0.16);
    box-shadow:
      0 26px 64px rgba(0, 0, 0, 0.58),
      0 0 0 1px rgba(255, 255, 255, 0.04) inset;
    background: #141923;
  }}
  .hero-card img {{
    width: 100%;
    height: 100%;
    object-fit: cover;
    object-position: 56% 58%;
    display: block;
  }}
</style>
</head>
<body>
  <div class="canvas">
    <div class="border-frame"></div>
    <div class="left">
      <div class="brand">
        <img class="logo" src="{logo_uri}" alt="PadFlow logo" />
        <h1 class="wordmark">PadFlow</h1>
      </div>
      <p class="tagline">
        Turn your MacBook trackpad edges into controls — <span class="accent">100% local</span>
      </p>
      <div class="zones">
        <span class="pill"><span class="dot" style="background:#fb923c;"></span>Top Actions</span>
        <span class="pill"><span class="dot" style="background:#fde047;"></span>Brightness</span>
        <span class="pill"><span class="dot" style="background:#38bdf8;"></span>Volume</span>
        <span class="pill"><span class="dot" style="background:#34d399;"></span>Media</span>
      </div>
      <div class="meta">macOS 14+ &middot; Apple Silicon &middot; Zero Telemetry &middot; MIT License</div>
    </div>
    <div class="right">
      <div class="hero-card">
        <img src="{hero_uri}" alt="MacBook showing PadFlow trackpad edge zones and Liquid Glass HUD capsules" />
      </div>
    </div>
  </div>
</body>
</html>
"""


def png_dimensions(path: pathlib.Path) -> tuple[int, int]:
    header = path.read_bytes()[:24]
    if header[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError(f"{path} is not a valid PNG file")
    return struct.unpack(">II", header[16:24])


def main() -> int:
    chrome = find_chrome()
    for asset in (LOGO_PATH, HERO_PATH):
        if not asset.is_file():
            raise FileNotFoundError(f"Missing required local asset: {asset}")

    logo_uri = data_uri(LOGO_PATH, "image/png")
    hero_uri = data_uri(HERO_PATH, "image/jpeg")
    html = build_html(logo_uri, hero_uri)

    with tempfile.TemporaryDirectory() as tmpdir:
        tmp = pathlib.Path(tmpdir)
        html_path = tmp / "social-preview.html"
        profile_dir = tmp / "chrome-profile"
        html_path.write_text(html, encoding="utf-8")

        raw_png = tmp / "raw.png"
        cmd = [
            str(chrome),
            "--headless=new",
            "--disable-gpu",
            "--no-first-run",
            "--no-default-browser-check",
            "--disable-background-networking",
            "--disable-component-update",
            "--disable-sync",
            "--hide-scrollbars",
            f"--user-data-dir={profile_dir}",
            "--window-size=1280,640",
            "--force-device-scale-factor=1",
            "--default-background-color=000000ff",
            "--virtual-time-budget=2000",
            f"--screenshot={raw_png}",
            html_path.as_uri(),
        ]
        result = subprocess.run(cmd, capture_output=True, text=True)
        if result.returncode != 0 or not raw_png.is_file():
            sys.stderr.write(result.stdout + result.stderr)
            raise RuntimeError(f"Chrome screenshot failed with code {result.returncode}")

        OUTPUT_PATH.write_bytes(raw_png.read_bytes())

    width, height = png_dimensions(OUTPUT_PATH)
    size_bytes = OUTPUT_PATH.stat().st_size

    # Optimize lossless PNG via Pillow if available and close to/over 1 MB.
    if size_bytes >= 950_000:
        from PIL import Image

        with Image.open(OUTPUT_PATH) as img:
            img = img.convert("RGB")
            img.save(OUTPUT_PATH, format="PNG", optimize=True)
        size_bytes = OUTPUT_PATH.stat().st_size

    # If still >= 1 MB, fall back to adaptive 256-color PNG.
    if size_bytes >= 1_000_000:
        from PIL import Image

        with Image.open(OUTPUT_PATH) as img:
            quantized = img.convert("RGB").quantize(colors=256, method=Image.Quantize.MEDIANCUT)
            quantized.save(OUTPUT_PATH, format="PNG", optimize=True)
        size_bytes = OUTPUT_PATH.stat().st_size

    width, height = png_dimensions(OUTPUT_PATH)
    print(f"Generated {OUTPUT_PATH.relative_to(ROOT)}: {width}x{height}, {size_bytes:,} bytes")
    if (width, height) != (1280, 640):
        raise RuntimeError(f"Expected 1280x640, got {width}x{height}")
    if size_bytes >= 1_000_000:
        raise RuntimeError(f"Expected < 1,000,000 bytes, got {size_bytes}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
