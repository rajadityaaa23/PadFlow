<p align="center">
  <img src="docs/images/padflow-banner.png" alt="PadFlow — Every Edge of Your Trackpad, Alive" width="100%">
</p>

<h1 align="center">PadFlow — Every Edge of Your Trackpad, Alive.</h1>

<p align="center">
  <em>Slide the edges. Tap the bar. Keep your hands on the glass.</em>
</p>

<p align="center">
  Turn the unused edges of your MacBook trackpad or Magic Trackpad into responsive brightness and volume sliders, five customizable quick-action buttons, and a universal media scrub bar — without touching a single native macOS multi-finger gesture.
</p>

<p align="center">
  <a href="https://github.com/rajadityaaa23/PadFlow/releases/download/v1.0.0/PadFlow-1.0.0-arm64.dmg">
    <img src="https://img.shields.io/badge/Download_DMG-v1.0.0_(macOS_arm64)-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="Download PadFlow v1.0.0 DMG for macOS Apple Silicon">
  </a>
  <img src="https://img.shields.io/badge/macOS_14%2B-Apple_Silicon-1D1D1F?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14+ · Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/100%25_Local-Zero_Telemetry-30D158?style=for-the-badge" alt="100% Local · Zero Telemetry">
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-MIT-A2845E?style=for-the-badge" alt="MIT License">
  </a>
</p>

---

## Download & Install

| Release Asset | Platform | Size | SHA-256 |
|---|---|---|---|
| **[PadFlow-1.0.0-arm64.dmg](https://github.com/rajadityaaa23/PadFlow/releases/download/v1.0.0/PadFlow-1.0.0-arm64.dmg)** | macOS 14.0+ · Apple Silicon (`arm64`) | `2.4 MB` | `3d8584899b2b1d97a22376e5cb9c1cd31ca1620d5d15296cde1397153676af7c` |

> **Direct Download:** Click **[PadFlow-1.0.0-arm64.dmg](https://github.com/rajadityaaa23/PadFlow/releases/download/v1.0.0/PadFlow-1.0.0-arm64.dmg)** to download immediately, or browse all versions on the [Releases page](https://github.com/rajadityaaa23/PadFlow/releases).  
> Intel (`x86_64`) builds are untested.

### Quick Setup (4 Steps)

1. **Download** [`PadFlow-1.0.0-arm64.dmg`](https://github.com/rajadityaaa23/PadFlow/releases/download/v1.0.0/PadFlow-1.0.0-arm64.dmg) *(optional: verify integrity with `shasum -a 256 ~/Downloads/PadFlow-1.0.0-arm64.dmg`)*.
2. **Install** — Open the `.dmg` and drag **`PadFlow.app`** into **`Applications`**.
3. **First Launch (Gatekeeper on macOS 15+)** — This build is signed with a local self-signed certificate (`"PadFlow Local"`) rather than a paid Apple Developer ID, so macOS Gatekeeper will block it on first launch *(note: right-click → Open no longer bypasses Gatekeeper on macOS 15 Sequoia and later)*:
   - Open **PadFlow** from `/Applications`, click **Done** on the warning, then open **System Settings → Privacy & Security** and click **Open Anyway** next to **PadFlow**.
   - *Or* strip only the download quarantine flag in Terminal and launch:
     ```bash
     xattr -dr com.apple.quarantine /Applications/PadFlow.app
     open /Applications/PadFlow.app
     ```
4. **Grant One Permission** — PadFlow only needs a single macOS permission to swallow accidental edge clicks and anchor the pointer while sliding:

   | macOS Version | System Settings Path | Action |
   |---|---|---|
   | **macOS 14 – 26** (Sonoma / Sequoia / Tahoe) | **Privacy & Security → Accessibility** | Toggle **PadFlow** ON |
   | **macOS 27.0 – 27.2** | **Privacy & Security → Device Control and Data Access** | Toggle **PadFlow** ON |
   | **macOS 27.3+** | **Privacy & Security → System & App Protection Override** | Click **`+`** and add `/Applications/PadFlow.app` |

---

## Highlights

- **Edge Sliders (Left & Right):** Slide vertically on the left edge for **Display Brightness** and the right edge for **System Volume** — with trackpad haptic ticks (`MTActuator*`), pointer anchoring during drags, automatic unmute when raising volume, and **4× fine control** (`⇧⌥`).
- **Built-in + External Monitor Brightness:** Controls whichever display is under your pointer — built-in Retina panels via `DisplayServices` and external USB-C / DisplayPort displays via off-main-thread `IOAVService` DDC/CI (`VCP 0x10`) with `45 ms` write coalescing.
- **5-Button Top Bar:** Five customizable quick-action slots across the top edge (defaults: **Notes**, **Screenshot `⇧⌘4`**, **Mission Control**, **Play/Pause**, **Mute**) with live hover previews and commit-on-lift safety.
- **Universal Bottom Media Bar + Seek Chain:** Tap the left or right half of the bottom edge to seek backward/forward in compounding `±5s` steps (`0 → ±5s → ±10s → ±15s → ±20s…` within `450 ms`), or swipe left/right for **Previous / Next Track** across Apple Music, Spotify, browsers, and any Now Playing app.
- **Dynamic 3-Second Menu Bar Icon:** The menu bar icon temporarily switches to an action-specific SF Symbol for **3 seconds** (brightness sun, volume waves/mute, seek `±5s / ±10s / ±15s`, track skip, or quick-action icon) before fading back to the monochrome PadFlow template icon.
- **Liquid Glass Menu Bar UI & Contextual Edge HUD:** Native macOS 26+ Liquid Glass (`GlassEffectContainer` / `.glassEffect`) with a frosted `NSVisualEffectView` fallback on macOS 14–25. Switch between **Full** (default live trackpad map), **Minimal** (per-side contextual edge pills), or **Hidden**.
- **Zero Interference with Native Gestures:** Two or more fingers anywhere on the trackpad instantly enter native macOS passthrough. Palm rejection based on touch contact diameter (`majorAxis`) and `300 ms` typing suppression prevent accidental triggers.

---

## Trackpad Zones & Gestures

<p align="center">
  <img src="docs/images/trackpad-zones.png" alt="PadFlow Trackpad Zone Map and Default Sensitivity Dimensions" width="100%">
</p>

Coordinates are normalized `[0, 1] × [0, 1]` with `(0, 0)` at bottom-left and `(1, 1)` at top-right. **Top and Bottom rows own all four corners** (`top` → `bottom` → `left` → `right`). The entire center stays 100% native macOS.

<details>
<summary><strong>Full Sensitivity & Threshold Reference Table</strong></summary>

<br>

| Parameter / Zone | Default Value | Configurable Range | Behavior |
|---|---|---|---|
| **Left Edge (Brightness)** | `7%` (`x ≤ 0.07`) | `4% – 16%` | Vertical slide controls brightness of the display under the pointer |
| **Right Edge (Volume)** | `7%` (`x ≥ 0.93`) | `4% – 16%` | Vertical slide controls default CoreAudio output volume |
| **Top Edge (5 Buttons)** | `14%` (`y ≥ 0.86`) | `8% – 24%` | 5 equal-width action slots; commit-on-lift |
| **Bottom Edge (Media Bar)** | `13%` (`y ≤ 0.13`) | `8% – 22%` | Tap halves to seek (`−` / `+`); swipe left/right for Prev/Next |
| **Center Area** | `100% Native` | — | Unmodified macOS cursor movement, clicks, and gestures |
| **Corner Precedence** | `Top & Bottom own corners` | Fixed | Evaluated in order: `top` → `bottom` → `left` → `right` |
| **Top Button Tap Travel** | `< 0.02` (`2%`) | Fixed | Moving `≥ 0.02` or crossing button boundaries cancels the tap |
| **Directional Claim** | `≥ 0.03` & `> 1.5×` cross axis | Fixed | Sliders claim vertical (`dy`); bottom bar claims horizontal (`dx`); `≥ 0.03` cross-axis yields to native |
| **Bottom Swipe Arm** | `≥ 0.12` (`12%`) | Fixed | Horizontal travel arms `Release for Next / Prev` |
| **Bottom Veer / Reversal Cancel** | `≥ 0.05` up / `≥ 0.04` reversal | Fixed | Leaving corridor (`f.y > bottom + 0.06` or `dy ≥ 0.05`), `> 0.65×` off-axis veer, reversing `≥ 0.04`, or pulling back `< 0.06` cancels |
| **Tap Duration Cap** | `< 250 ms` | Fixed | Clean lift within `250 ms` (or physical click-in-zone) triggers tap |
| **Seek Chain Window** | `450 ms` | Fixed | Same-side rapid taps compound `±5s` per tap; side flip or `> 450 ms` resets |
| **Typing Suppression** | `300 ms` | Fixed | Ignores new edge touches for `300 ms` after real keyboard `keyDown` |
| **Palm Rejection (`majorAxis`, touch contact diameter)** | `> 18.0` *(UI label: `Palm ≥ 18.0`)* | `5.0 – 40.0` (UI) | Contacts with touch contact diameter `> threshold` are dropped before routing |
| **Slider Step & Fine Control** | `5.0%` (`1.25%` with `⇧⌥`) | `0.5× – 2.5×` *(`UserDefaults` only, no UI slider)* | Step distance `0.06 / sensitivity`; holding `⇧⌥` applies `0.25×` (`4×` finer). Set via `defaults write local.padflow sliderSensitivity -float <val>`, then relaunch PadFlow |

</details>

*Note: `trackpad-zones.png` and `gesture-rulebook.png` abbreviate the palm filter as `majorAxis ≥ 18.0`; the runtime filter rejects contacts strictly **greater than** the threshold (`majorAxis > 18.0` dropped, `18.0` accepted).*

---

## Gesture Rulebook & Visual Previews

<p align="center">
  <img src="docs/images/gesture-rulebook.png" alt="PadFlow Gesture Rulebook Flowchart" width="100%">
</p>

- **Live Sliders (Left & Right):** Claim vertically (`≥ 0.03`, `> 1.5×` cross axis). Updates live in `5%` steps (`1.25%` with `⇧⌥`) with pointer anchoring and haptic ticks.
- **Commit-on-Lift (Top Bar & Bottom Swipes):** Top slots preview `"Release: <Action>"` and cancel if you drift `≥ 0.02` or cross slots. Bottom horizontal swipes arm past `0.12` and cancel on upward veer (`≥ 0.05`) or reversal (`≥ 0.04`).
- **Double-Tap Seek Chain:** With double-tap seek **ON** (default), `Tap 1` silently arms the `450 ms` window (`0s`), then `±5s → ±10s → ±15s → ±20s…`. Turn it **OFF** to seek from `Tap 1`.
- **Instant 2-Finger Passthrough:** Touching with 2+ non-palm fingers cancels any pending edge state immediately.

<p align="center">
  <img src="docs/images/hud-and-popover-preview.png" alt="PadFlow Liquid Glass Menu Bar Popover and Contextual Edge HUD" width="100%">
</p>

<p align="center">
  <sub><em>Illustrative preview — the shipped <code>v1.0.0</code> popover defaults to <strong>Full</strong> HUD mode and labels the second expandable row <strong>Edge Sizes</strong> (no UI sensitivity slider; <code>sliderSensitivity</code> is <code>UserDefaults</code>-only).</em></sub>
</p>

### Customization

Click the **PadFlow** menu bar icon to adjust everything live:
- **Live Controls:** Drag **Brightness** and **Volume** sliders, toggle **Mute**, and view active external monitor names.
- **HUD Mode:** **Full** *(default)*, **Minimal** (per-side contextual edge pills), or **Hidden**.
- **Media & Startup:** Toggle **Double-Tap to Seek** and **Launch at Login** (`SMAppService.mainApp`).
- **Top Bar Actions (12 choices):** Rename any slot and assign `Notes`, `Screenshot (⇧⌘4)`, `Mission Control`, `Play/Pause`, `Mute`, `Lock (⌃⌘Q)`, `Copy (⌘C)`, `Paste (⌘V)`, `Undo (⌘Z)`, `Spotlight (⌘Space)`, `Next`, or `Previous`.
- **Edge Sizes & Palm Calibration:** Tune **Sides** (`4%–16%`), **Top** (`8%–24%`), and **Bottom** (`8%–22%`) under **Edge Sizes**, and calibrate palm rejection with live touch contact diameter (`majorAxis`) readings (`~0.0%` CPU when Diagnostics is closed). *(Note: slider sensitivity `0.5×–2.5×` is available via `UserDefaults` key `sliderSensitivity` only — not exposed as a UI slider.)*

---

## Project Structure

```text
PadFlow/
├── Package.swift                 # SwiftPM manifest (tools 5.9, strict concurrency, zero external deps)
├── PadFlow.entitlements          # App entitlements (unsandboxed for hardware/CGEvent access)
├── LICENSE                       # MIT License
├── THIRD_PARTY_NOTICES.md        # mediaremote-adapter BSD-3-Clause attribution
├── Assets/                       # Bundled app icon (.icns), menu bar template PDF, logo PNG
├── docs/images/                  # README banner, zone map, rulebook, UI previews
├── scripts/
│   ├── build-app.sh              # Builds, bundles, signs, and optionally installs PadFlow.app
│   ├── build-dmg.sh              # Packages & verifies compressed PadFlow-<ver>-<arch>.dmg
│   ├── build-mediaremote-adapter.sh
│   └── generate-assets.swift     # Fallback generator for brand icons & diagram assets
├── Sources/
│   ├── CMultitouch/              # C shim for Apple's MultitouchSupport framework
│   ├── PadFlowCore/              # Pure Swift 6 gesture router, SeekChain, and SeekMath
│   └── PadFlow/
│       ├── App/                  # Menu bar app, popover UI, settings panels, diagnostics
│       ├── Input/                # MultitouchBridge & CGEventTap interceptor
│       ├── Engine/               # ZoneRouter, RouterOwner, PadSettings, UnistrokeRecognizer
│       ├── Actuators/            # DisplayBrightness (built-in + DDC/CI), Audio, Media, Haptics
│       └── UI/                   # Liquid Glass / VisualEffect floating edge HUD panel
├── Tests/PadFlowTests/           # Unit tests for Router, SeekChain, and SeekMath (49 tests)
└── Vendor/mediaremote-adapter/   # Pinned upstream mediaremote-adapter (BSD-3-Clause)
```

---

## Build from Source & Local Code-Signing

<details>
<summary><strong>Developer build, signing & DMG packaging instructions</strong></summary>

### 1. Prerequisites

Apple Silicon Mac (`arm64`), macOS 14.0+, and Xcode (or Command Line Tools with Swift 6 / Swift 5.9+ toolchain supporting strict concurrency, Clang, and `iconutil`).

### 2. Create a Self-Signed Certificate (Once)

Keeps your macOS permission grant valid across rebuilds:
- Open **Keychain Access** → **Certificate Assistant → Create a Certificate…**
- **Name:** `PadFlow Local` · **Identity Type:** `Self Signed Root` · **Certificate Type:** `Code Signing`
- Open it in your `login` keychain → **Trust** → set **Code Signing** to **Always Trust**.

### 3. Build, Test, Install & Package a DMG

```bash
git clone https://github.com/rajadityaaa23/PadFlow.git
cd PadFlow

swift build                       # Debug build (strict concurrency)
swift test                        # Run 49 unit tests
./scripts/build-app.sh            # Build & sign ./build/PadFlow.app
./scripts/build-app.sh --install  # Install to /Applications/PadFlow.app and launch
./scripts/build-dmg.sh            # Build, verify & mount-test ./build/PadFlow-1.0.0-arm64.dmg
```

*(Pass `--rebuild` to `./scripts/build-dmg.sh` to rebuild `build/PadFlow.app` before packaging.)*

### 4. Verify Signature & Live Diagnostics

No raw touch coordinates or media titles are logged:

```bash
codesign --verify --deep --strict /Applications/PadFlow.app
log stream --predicate 'subsystem == "local.padflow"' --level info
```

</details>

---

## Troubleshooting

### Edge Controls Stopped After an Update
macOS can invalidate an existing permission entry when a self-signed app bundle is replaced. Toggle **PadFlow** **OFF**, then back **ON** in **System Settings → Privacy & Security → Accessibility** (or **Device Control and Data Access** on macOS 27.0–27.2 / **System & App Protection Override** on macOS 27.3+), and relaunch PadFlow.

### `"Next unavailable"` / `"Prev unavailable"` on Standalone Chrome YouTube Videos
Background double-tap seeking (`±5s / ±10s / ±15s…`) works in Chrome, Safari, Apple Music, Spotify, and other Now Playing apps. However, Chrome only advertises Next/Previous track commands to macOS when playing a **playlist** — standalone YouTube videos return `"Next unavailable"` / `"Prev unavailable"`. Use playlists, **Spotify**, **Apple Music**, or **Safari** for edge-swipe Next/Previous.

### External Monitor Brightness (DDC/CI) Isn't Responding
- Enable **DDC/CI** inside your monitor's on-screen display (OSD) menu.
- Connect via **USB-C** or **DisplayPort** when possible — some HDMI adapters and docks block DDC/CI I2C commands.

---

## Uninstall

1. Open the **PadFlow** menu bar popover and turn off **Launch at Login**.
2. Click **Quit PadFlow**.
3. Move **`/Applications/PadFlow.app`** to the **Trash**.
4. Remove **PadFlow** from **System Settings → Privacy & Security** (**Accessibility**, **Device Control and Data Access**, or **System & App Protection Override**).
5. *(Optional)* Delete saved preferences:
   ```bash
   defaults delete local.padflow
   ```

---

## Privacy & Security Guarantee

- **Zero Telemetry & Zero Network Access:** No network requests, no sockets, no analytics, and no crash-reporting SDKs.
- **Zero Raw Touch Logging or Persistence:** Normalized `(x, y)` coordinates exist only transiently in memory during frame classification and are never saved to disk or logged.
- **Zero Media PII Logging:** `MediaRemoteController` omits track titles, artist names, album names, and artwork from its decoded payload.
- **Zero Unnecessary Permissions:** PadFlow never requests Screen Recording, Camera, Microphone, Location, or Contacts access.

---

## Bug Reports & Contact

Found a bug, hit a macOS compatibility quirk, or have a feature idea?

- **GitHub Issues (Primary):** [github.com/rajadityaaa23/PadFlow/issues](https://github.com/rajadityaaa23/PadFlow/issues)
- **Direct / Security Contact:** [23rajaditya@gmail.com](mailto:23rajaditya@gmail.com)

When reporting a bug, it helps to include your **macOS version**, **Mac/trackpad model**, and (if relevant) output from:

```bash
log stream --predicate 'subsystem == "local.padflow"' --level info
```

*(Logs contain only categorical routing states — never raw touch coordinates or media titles.)*

---

## Credits & License

<p align="left">
  <img src="Assets/PadFlowLogo.png" alt="PadFlow Logo" width="48" align="left" hspace="12">
</p>

**PadFlow** is original software licensed under the **[MIT License](LICENSE)** (`Copyright (c) 2026 Aditya Raj`).

<br clear="left"/>

PadFlow bundles **[ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)** (pinned at commit `ca788dc4375c50433e64c7891a8002eda2018a3d` in `Vendor/mediaremote-adapter/VENDORED_VERSION`), licensed under the **BSD 3-Clause License** (`Copyright (c) 2025, Jonas van den Berg and contributors`). See **[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)** and `Vendor/mediaremote-adapter/LICENSE` for full attribution.
