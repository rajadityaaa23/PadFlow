<p align="center">
  <img src="docs/images/padflow-banner.png" alt="PadFlow — Edge Controls & Media Bar for MacBook & Magic Trackpad" width="100%">
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS_14%2B-Apple_Silicon-0A84FF?style=for-the-badge&logo=apple&logoColor=white" alt="macOS 14+ · Apple Silicon">
  <img src="https://img.shields.io/badge/Swift-6-F05138?style=for-the-badge&logo=swift&logoColor=white" alt="Swift 6">
  <img src="https://img.shields.io/badge/100%25_Local-Zero_Telemetry-30D158?style=for-the-badge" alt="100% Local · Zero Telemetry">
  <img src="https://img.shields.io/badge/License-MIT-A2845E?style=for-the-badge" alt="MIT License">
</p>

<p align="center">
  <strong>Turn the unused edges of your MacBook trackpad or Magic Trackpad into responsive sliders, customizable quick actions, and a universal media scrub bar — without touching native macOS multi-finger gestures.</strong>
</p>

> [!NOTE]
> **Platform Support:** PadFlow targets **macOS 14+ on Apple Silicon (`arm64`)**. Apple Silicon (`arm64`) builds and runtime behavior are verified; Intel (`x86_64`) builds are untested.

---

## Highlights

- **Edge Sliders (Left & Right):** Slide vertically along the left edge for **Display Brightness** and the right edge for **System Volume**, with crisp trackpad haptic ticks (`MTActuator*`), pointer anchoring while dragging, automatic unmute on volume raise, and **4× fine control** (`⇧⌥`).
- **Built-in + External DDC/CI Display Brightness:** Adjusts the display currently under your pointer — built-in Retina panels via `DisplayServices` and external USB-C / DisplayPort monitors via off-main-thread `IOAVService` DDC/CI (`VCP 0x10`) with `45 ms` write coalescing.
- **5-Button Top Bar:** Five equal-width customizable action slots across the top edge (defaults: **Notes**, **Screenshot `⇧⌘4`**, **Mission Control**, **Play/Pause**, **Mute**), with live hover previews and commit-on-lift safety.
- **Universal Bottom Media Bar + Double-Tap Seek Chain:** Tap the left or right half of the bottom edge to seek backward/forward in compounding `±5s` steps (`0 → ±5s → ±10s → ±15s → ±20s…` within `450 ms`), or swipe left/right for **Previous / Next Track** across Apple Music, Spotify, browsers, and any Now Playing app.
- **Liquid Glass Menu Bar Popover & Per-Side Contextual HUD:** Native macOS 26+ Liquid Glass (`GlassEffectContainer` / `.glassEffect`) with a crisp frosted `NSVisualEffectView` fallback on macOS 14–25. Choose **Minimal** (per-side contextual edge pills), **Full** (complete live trackpad map), or **Hidden** HUD modes.
- **Instant 2-Finger Passthrough & Palm Rejection:** Placing two or more fingers on the trackpad immediately hands control back to macOS (`passthrough`). Resting palms are filtered by contact `majorAxis` before entering the gesture router, alongside `300 ms` typing suppression.

---

## Trackpad Zones & Default Thresholds

<p align="center">
  <img src="docs/images/trackpad-zones.png" alt="PadFlow Trackpad Zone Map and Default Sensitivity Dimensions" width="100%">
</p>

Coordinates are normalized `[0, 1] × [0, 1]` with origin `(0, 0)` at bottom-left and `(1, 1)` at top-right. **Top and Bottom rows own all four corners** (`top` → `bottom` → `left` → `right`).

### Sensitivity & Threshold Reference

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
| **Bottom Veer / Reversal Cancel** | `≥ 0.05` up / `≥ 0.04` reversal | Fixed | Leaving corridor (`f.y > bottom + 0.06` or `dy ≥ 0.05`), `> 0.65×` off-axis veer, or reversing `≥ 0.04` cancels |
| **Tap Duration Cap** | `< 250 ms` | Fixed | Clean lift within `250 ms` (or physical click-in-zone) triggers tap |
| **Seek Chain Window** | `450 ms` | Fixed | Same-side rapid taps compound `±5s` per tap; side flip or `> 450 ms` resets |
| **Typing Suppression** | `300 ms` | Fixed | Ignores new edge touches for `300 ms` after real keyboard `keyDown` |
| **Palm Rejection (`majorAxis`)** | `≥ 18.0` | `5.0 – 40.0` (UI) | Contacts with `majorAxis > threshold` are dropped before routing |
| **Slider Step & Fine Control** | `5.0%` (`1.25%` with `⇧⌥`) | `0.5× – 2.5×` sensitivity | Step distance `0.06 / sensitivity`; holding `⇧⌥` applies `0.25×` (`4×` finer) |

---

## Gesture Rulebook & Visual Previews

<p align="center">
  <img src="docs/images/gesture-rulebook.png" alt="PadFlow Gesture Rulebook Flowchart" width="100%">
</p>

### How Each Gesture Behaves

1. **Live Sliders (Left & Right Edges)**
   - Touch the left or right strip and slide vertically (`≥ 0.03` vertical, `> 1.5×` horizontal) to claim the slider.
   - PadFlow anchors the cursor at its touch-start position while you drag and emits live `5%` steps (or `1.25%` steps while holding `⇧⌥`) with haptic feedback.
   - Sliders are **live on drag** — they are exempt from commit-on-lift and veer-to-cancel. Sliding horizontally toward the center (`≥ 0.03` before claiming) yields seamlessly to normal cursor movement.
2. **Commit-on-Lift & Veer-to-Cancel (Top Buttons & Bottom Swipes)**
   - **Top Bar:** Resting a finger on a top slot previews `"Release: <Action>"` on the HUD. Lifting cleanly within `< 250 ms` (or clicking) triggers the action. Sliding `≥ 0.02` or moving into an adjacent slot cancels without firing.
   - **Bottom Swipe:** Swiping horizontally across the bottom strip past `0.12` arms **Previous** (left) or **Next** (right) with a haptic tick. Lift cleanly to skip; veer upward (`≥ 0.05`) or reverse (`≥ 0.04`) to abort cleanly (`Cancelled`).
3. **Double-Tap Seek Chain (Bottom Left / Right Halves)**
   - **Double-tap to seek ON (default):** `Tap 1` silently arms the `450 ms` window (`0s`, zero helper subprocess spawned), `Tap 2` seeks `±5s`, `Tap 3` seeks `±10s`, `Tap 4` seeks `±15s`, `Tap 5` seeks `±20s`, and so on.
   - **Double-tap to seek OFF:** Immediate seek starting from `Tap 1` (`±5s`, `±10s`, `±15s`…).
   - Pausing longer than `450 ms` or tapping the opposite half resets the chain.
4. **Instant 2-Finger Passthrough**
   - The moment `2` or more non-palm fingers touch the glass anywhere on the trackpad, PadFlow immediately cancels any pending edge state and enters `.passthrough` so scrolling, pinch-to-zoom, and system gestures never hitch.

<p align="center">
  <img src="docs/images/hud-and-popover-preview.png" alt="PadFlow Liquid Glass Menu Bar Popover and Contextual Edge HUD" width="100%">
</p>

---

## Customization & Extra Features

Open the **PadFlow** menu bar icon to configure everything live:

- **Live Control Card:** Drag **Brightness** and **Volume** sliders directly with the pointer, click the speaker icon to **Mute / Unmute**, see external monitor names when controlling DDC/CI displays, and monitor the **Live Activity Pill**.
- **HUD Mode:** Switch between **Full** (interactive 4-zone trackpad map), **Minimal** (compact per-side contextual pills docked to the active edge), and **Hidden**.
- **Double-Tap to Seek:** Toggle between safe accidental-tap protection (`0, 5, 10, 15s…`) and instant single-tap seek (`5, 10, 15, 20s…`).
- **Launch at Login:** Registers PadFlow via `SMAppService.mainApp` (install to `/Applications/PadFlow.app` for reliable login launch).
- **Customize Top Buttons (12 Assignable Actions):** Rename any of the 5 top slots and assign any action:
  - `Notes` · `Screenshot (⇧⌘4)` · `Mission Control` · `Play/Pause` · `Mute` · `Lock (⌃⌘Q)` · `Copy (⌘C)` · `Paste (⌘V)` · `Undo (⌘Z)` · `Spotlight (⌘Space)` · `Next` · `Previous`
- **Edge Sizes:** Independently tune **Sides** (`4%–16%`), **Top** (`8%–24%`), and **Bottom** (`8%–22%`), or reset to defaults.
- **Palm Calibration & Diagnostics:** View live phase, connected trackpad count, finger count, and real-time `majorAxis` measurements (`Live`, `Min`, `Max`). Use **Record Fingertip** and **Record Palm** to dial in your threshold (`5.0–40.0`). Diagnostics runs a 30 Hz `TimelineView` **only** while expanded and visible on screen (`~0.0%` CPU when closed).

---

## Build, Local Code-Signing & Installation

### 1. Prerequisites

- Mac with **Apple Silicon** (`arm64`) running **macOS 14.0+**
- **Xcode** (or Xcode Command Line Tools with Swift 6, Clang, and `iconutil`)

### 2. Create the `"PadFlow Local"` Code-Signing Certificate (Once)

Signing with a stable local certificate preserves PadFlow's bundle designated requirement (`identifier "local.padflow"`) so macOS keeps your permission grant valid across rebuilds instead of re-prompting on every compile.

1. Open **Keychain Access** (`/System/Applications/Utilities/Keychain Access.app`).
2. From the menu bar, choose **Keychain Access → Certificate Assistant → Create a Certificate…**.
3. Set:
   - **Name:** `PadFlow Local`
   - **Identity Type:** `Self Signed Root`
   - **Certificate Type:** `Code Signing`
4. Click **Create**, then open the certificate in your `login` keychain, expand **Trust**, and set **Code Signing** to **Always Trust**.

### 3. Build, Test & Install

```bash
git clone <your-fork-or-repo-url> PadFlow
cd PadFlow

# 1. Debug build (Swift 6 strict concurrency, zero external SwiftPM deps)
swift build

# 2. Run unit test suite
swift test

# 3. Build Release app bundle into ./build/PadFlow.app
./scripts/build-app.sh

# 4. Or build, sign, install to /Applications/PadFlow.app, verify, and launch
./scripts/build-app.sh --install
```

Verify the installed bundle signature and designated requirement:

```bash
codesign --verify --deep --strict /Applications/PadFlow.app
codesign -d -r- /Applications/PadFlow.app
```

### 4. Live Diagnostics & Console Logs

Inspect categorical routing, bottom media bar decisions, and MediaRemote status in real time (zero raw touch coordinates or media titles are ever logged):

```bash
log stream --predicate 'subsystem == "local.padflow"' --level info
```

---

## macOS 14–27.3+ Single Permission Setup

PadFlow requires **only one** macOS permission so `CGEvent` can swallow accidental edge clicks and anchor the pointer while sliding brightness or volume. It never requests Screen Recording, Camera, Microphone, Location, or Network access.

Depending on your macOS version, grant the permission to `/Applications/PadFlow.app`:

| macOS Version | System Settings Location | Action |
|---|---|---|
| **macOS 14 – 26** (Sonoma / Sequoia / Tahoe) | **System Settings → Privacy & Security → Accessibility** | Toggle **PadFlow** ON |
| **macOS 27.0 – 27.2** | **System Settings → Privacy & Security → Device Control and Data Access** | Toggle **PadFlow** ON |
| **macOS 27.3+** | **System Settings → Privacy & Security → System & App Protection Override** | Click **`+`** (or **Override System Protections**) and add `/Applications/PadFlow.app` |

> [!TIP]
> If you rebuild and overwrite `/Applications/PadFlow.app` without changing the `PadFlow Local` certificate, your existing permission grant stays intact. If macOS ever caches a stale signature, toggle the entry off and back on (or remove and re-add `/Applications/PadFlow.app`).

---

## Architecture Overview & Privacy Guarantee

```text
  Apple Multitouch Hardware (Built-in + Magic Trackpad)
         │
         ▼
  CMultitouch (C shim) ──► MultitouchBridge (dlopen MultitouchSupport.framework)
                                 │
                                 ▼
                           RouterOwner (NSLock, palm filter, typing suppression, click/anchor sync)
                                 │
                                 ▼
                     PadFlowCore.Router (Pure Swift 6 state machine, SeekChain, SeekMath)
                                 │
                                 ▼
                           ZoneRouter (@MainActor)
             ┌───────────────────┼───────────────────┐
             ▼                   ▼                   ▼
     EventTapInterceptor     Actuators         FloatingHUDPanel
    (CGEvent anchor/swallow)  ├─ DisplayBrightness   (Liquid Glass / VisualEffect NSPanel)
                              ├─ AudioController
                              ├─ MediaRemoteController (/usr/bin/perl + MediaRemoteAdapter)
                              ├─ SyntheticEvents (isolated .privateState CGEventSource)
                              └─ HapticEngine (MTActuator* ticks)
```

### Privacy & Security Guarantee

- **Zero Telemetry & Zero Network Access:** PadFlow makes zero network calls, opens zero sockets, and includes no analytics or crash-reporting SDKs.
- **Zero Raw Coordinate Persistence or Logging:** Normalized `(x, y)` touch coordinates exist only transiently in memory during frame classification and are never saved to disk or written to logs.
- **Zero Media PII Logging:** `MediaRemoteController` intentionally omits track titles, artist names, album names, and artwork from its decoded payload and drains stderr silently.
- **Zero Unnecessary Permissions:** External screenshot helpers (`scripts/capture-screenshots.sh`) invoke macOS's built-in `screencapture -i` from the shell so PadFlow itself never requests Screen Recording permission.

---

## Third-Party Credits & Licenses

<p align="left">
  <img src="docs/images/padflow-logo.png" alt="PadFlow Logo" width="48" align="left" hspace="12">
</p>

**PadFlow** is original software licensed under the **[MIT License](LICENSE)** (`Copyright (c) 2026 Aditya Raj`).

<br clear="left"/>

PadFlow bundles **[ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter)** (pinned at commit `ca788dc4375c50433e64c7891a8002eda2018a3d` in `Vendor/mediaremote-adapter/VENDORED_VERSION`), licensed under the **BSD 3-Clause License** (`Copyright (c) 2025, Jonas van den Berg and contributors`). See **[THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)** and `Vendor/mediaremote-adapter/LICENSE` for full attribution and license text.
