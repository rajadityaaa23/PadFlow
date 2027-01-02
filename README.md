<img src="docs/images/padflow-logo.png" alt="PadFlow logo" width="76" />

# PadFlow

[![CI](https://github.com/rajadityaaa23/PadFlow/actions/workflows/ci.yml/badge.svg)](https://github.com/rajadityaaa23/PadFlow/actions/workflows/ci.yml)

PadFlow turns the four outer edges of a built-in MacBook trackpad or external Magic Trackpad into responsive brightness and volume sliders, five customizable quick-action buttons, and a bottom media bar. The center of the trackpad and all standard multi-finger macOS gestures remain untouched.

![MacBook Air on a sunlit wooden desk showing PadFlow's four touch-sensitive trackpad edge zones mirrored by live Liquid Glass HUD capsules on the screen edges](docs/images/padflow-hero.jpg)

https://github.com/user-attachments/assets/1b8e4943-4287-4534-9518-b73ec4229f56

<sub>59-second demo with original ambient music — unmute in the player controls.</sub>

---

## Download & Quick Setup

### Homebrew (Recommended)

```bash
brew install --cask rajadityaaa23/tap/padflow
```

### Quick Install (Terminal)

```bash
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/rajadityaaa23/PadFlow/main/install.sh)"
```

To pin a specific release version, set `PADFLOW_VERSION`:

```bash
PADFLOW_VERSION=1.0.2 /bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/rajadityaaa23/PadFlow/main/install.sh)"
```

The installer automatically verifies the SHA-256 checksum (when published as a `.dmg.sha256` release asset), installs `PadFlow.app` to `/Applications`, and clears the download quarantine attribute.

### Direct Download

| Release Asset | Verified System | Size |
|---|---|---|
| [PadFlow-1.0.2-arm64.dmg](https://github.com/rajadityaaa23/PadFlow/releases/download/v1.0.2/PadFlow-1.0.2-arm64.dmg) | Apple Silicon (`arm64`), macOS 14+ (tested on 27.2.1) | `2,573,737 bytes` (`2.5 MB`) |

<details>
<summary>Verify SHA-256 checksum</summary>

```bash
shasum -a 256 ~/Downloads/PadFlow-1.0.2-arm64.dmg
# Expected:
# 71f61d5c83a8808fa9cc49d6d413240e41eecf9bbadaa1bf83f3914b96fba353
```

</details>

Building from source? See [Developer Build, Self-Signed Certificate & DMG Packaging](docs/TECHNICAL.md#4-developer-build-self-signed-certificate--dmg-packaging).

Browse all versions on the [GitHub Releases page](https://github.com/rajadityaaa23/PadFlow/releases) or see [CHANGELOG.md](CHANGELOG.md). Intel (`x86_64`) Macs and macOS versions other than 27.2.1 are untested on hardware.

### Quick Setup

1. **Install:** Run `brew install --cask rajadityaaa23/tap/padflow`, use the terminal installer command above, or open `PadFlow-1.0.2-arm64.dmg` and drag **PadFlow.app** into **Applications** (use the collapsible checksum block above if you want to verify the DMG in Terminal first).

2. **Approve first launch:** Because this release is signed with a local self-signed certificate rather than a paid Apple Developer ID, Gatekeeper blocks the first launch.
   If you installed via Homebrew or Direct Download, open **PadFlow** from `/Applications`, click **Done**, then open **System Settings -> Privacy & Security** and click **Open Anyway** next to **PadFlow** (see Troubleshooting below for the Terminal command). The `install.sh` terminal installer clears the download quarantine attribute automatically.

3. **Grant input permission:** On **macOS 27.0–27.2** (tested on 27.2.1), open **System Settings -> Privacy & Security -> Device Control and Data Access** and turn on **PadFlow** (called **Accessibility** on macOS 14–26, and **System & App Protection Override** on macOS 27.3+ per `PadSettings.swift`; only macOS 27.2.1 is tested on hardware).
   PadFlow requests only this permission so it can swallow accidental edge clicks and keep your pointer anchored while sliding.
   The menu bar popover displays the exact setting label for your system under **Allow ...** and inside **Palm Calibration & Diagnostics**.

---

## Core Features

![PadFlow trackpad edge zones: top 14% quick-action buttons, left 7% brightness slider, right 7% volume slider, bottom 13% media bar, and native center area](docs/images/padflow-trackpad-zones.png)

### Left & Right Edge Sliders

- **Left edge (Brightness):** Slide up or down to adjust brightness on your built-in display or whichever external monitor your pointer is currently on.
- **Right edge (Volume):** Slide up or down to adjust system output volume; raising volume from muted unmutes automatically.
- **Precision & feedback:** Both sliders anchor the cursor while sliding, support `4x` fine adjustments when holding `⇧⌥`, and deliver level-scaled trackpad haptic ticks only when brightness or volume actually changes (stepping up as levels rise and down as levels drop).

### Top Edge Action Bar

- Five customizable quick-action buttons span the top edge (defaults: **Notes**, **Screenshot**, **Mission Control**, **Play/Pause**, **Mute**), with fixed high-intensity crisp haptic feedback.
- Actions trigger on finger lift rather than touch-down, so you can cancel an accidental brush simply by sliding away before lifting.

### Bottom Media Bar

- **Seek backward or forward:** Tap the left or right half of the bottom edge to jump in `5`-second steps across Apple Music, Spotify, browsers, and other Now Playing apps.
- **Double-tap or single-tap:** By default, **Double-tap to seek** arms on tap 1 and compounds steps (`±5s`, `±10s`, `±15s`, and so on) on rapid taps with escalating haptic feedback (minimal at `±5s`, stronger as skipped seconds increase); you can switch to single-tap seeking in the popover.
- **Track skipping:** Swipe left or right along the bottom edge (with an instant high-frequency swipe vibration burst) and lift to skip to the previous or next track.

### Menu Bar Feedback & Floating HUD

- After each adjustment or action, the menu bar icon temporarily switches to the matching symbol for 3 seconds before returning to the PadFlow icon.
- A translucent floating HUD appears only during active edge interactions, with **Full** (live trackpad map), **Minimal** (compact edge pills), and **Hidden** modes.

### Native Trackpad Priority & Palm Rejection

- **Palm rejection:** Filters out broad wrist and palm contacts based on touch contact size (adjustable with **Record Fingertip** and **Record Palm** under **Palm Calibration & Diagnostics**, default threshold `18.0`).
- **2.5-second typing suppression (with palm rejection):** Whenever any real keyboard key is pressed, PadFlow automatically ignores new touches on all four special edge zones (brightness, volume, top buttons, and media bar) for **2.5 seconds** after your last keystroke so accidental edge brushes cannot interrupt typing. Normal cursor movement, clicks, scrolling, and pinch remain active throughout the 2.5-second window, and PadFlow's own shortcut actions (such as **Copy**, **Paste**, **Undo**, **Screenshot**, or **Spotlight**) do not trigger the pause. No extra **Input Monitoring** permission is required.
- Touching the trackpad with two or more fingers anywhere immediately hands control back to standard macOS scrolling, zooming, and desktop gestures, and top and bottom rows take priority at all four corners.
- Supports both built-in MacBook trackpads and connected external Magic Trackpads, recovering automatically after sleep or trackpad reconnects.

---

## Customization

Click the **PadFlow** icon in the menu bar to pause or resume edge controls using the top switch, or adjust every setting live:

![PadFlow macOS menu bar icon and open popover showing live brightness and volume controls, HUD Mode, Double-tap to seek, Launch at Login, and collapsed configuration sections](docs/images/padflow-menubar-popover.jpg)

| Setting / Section | Options & Defaults |
|---|---|
| **Live Controls** | Drag **Brightness** and **Volume** bars, click the speaker icon to **Mute** / **Unmute**, and view the active external monitor name badge when pointing at an external display |
| **HUD Mode** | Switch between **Full** (default), **Minimal**, and **Hidden** |
| **Double-tap to seek** | Toggle between `0, 5, 10, 15s (tap 1 arms)` (default) and `5, 10, 15, 20s from tap 1` |
| **Launch at Login** | Start PadFlow automatically when you log in to macOS |
| **Customize Top Buttons** | Rename any of the 5 slots and choose from 12 actions (**Notes**, **Screenshot**, **Mission Control**, **Play/Pause**, **Mute**, **Lock**, **Copy**, **Paste**, **Undo**, **Spotlight**, **Next**, **Previous**), plus **Reset Defaults** |
| **Edge Sizes** | Tune **Sides** (`4%–16%`), **Top** (`8%–24%`), and **Bottom** (`8%–22%`), plus **Reset** |
| **Palm Calibration & Diagnostics** | Capture samples with **Record Fingertip** and **Record Palm**, **Clear** readings, check permission status with **Open Settings**, and adjust the **Palm** threshold slider (`5.0–40.0`, default `18.0`) or **Reset** (pairs automatically with fixed `2.5 s` post-keystroke typing suppression) |

For architecture, exact coordinate thresholds, gesture state machine rules, developer builds, and diagnostic logs, see [docs/TECHNICAL.md](docs/TECHNICAL.md).

---

## Troubleshooting

### Gatekeeper blocks first launch (macOS 15+)

Because `PadFlow.app` uses a local self-signed certificate instead of an Apple Developer ID, right-click -> Open no longer bypasses Gatekeeper on macOS 15 Sequoia and later (including tested macOS 27.2.1).
Open **PadFlow**, click **Done**, then open **System Settings -> Privacy & Security** and click **Open Anyway**.
Alternatively, remove only the download quarantine attribute in Terminal and launch:

```bash
xattr -dr com.apple.quarantine /Applications/PadFlow.app && open /Applications/PadFlow.app
```

### Edge controls stopped working after an update

Replacing a self-signed app bundle can invalidate its existing macOS permission grant.
Open **System Settings -> Privacy & Security -> Device Control and Data Access** (macOS 27.0–27.2, tested on 27.2.1), **Accessibility** (macOS 14–26), or **System & App Protection Override** (macOS 27.3+), matching the label shown in PadFlow's menu bar popover, toggle **PadFlow** off and back on, then relaunch the app.

### `"Next unavailable"` or `"Prev unavailable"` on standalone Chrome YouTube videos

Background seeking (`±5s`, `±10s`, `±15s`, ...) works across Chrome, Safari, Apple Music, and Spotify.
However, Chrome only exposes Next and Previous track commands when playing inside a playlist, so standalone single videos return `"Next unavailable"` or `"Prev unavailable"`. Use a playlist, Spotify, Apple Music, or Safari for track skips.

### External monitor brightness does not respond

Enable **DDC/CI** in your monitor's on-screen display menu and connect over **USB-C** or **DisplayPort** when possible, since many HDMI adapters and docks block DDC/CI commands.

### Uninstall

First, open the **PadFlow** menu bar popover, turn off **Launch at Login**, and click **Quit PadFlow**.

- **Homebrew:**

  ```bash
  brew uninstall --cask --zap padflow
  ```

- **Direct Download (DMG) or Terminal Installer (`install.sh`):**

  Move `/Applications/PadFlow.app` to the Trash and optionally clear saved preferences:

  ```bash
  defaults delete local.padflow
  ```

Then remove **PadFlow** from **System Settings -> Privacy & Security** under the permission list for your macOS version:

- **Accessibility** (macOS 14–26)
- **Device Control and Data Access** (macOS 27.0–27.2; tested on 27.2.1)
- **System & App Protection Override** (macOS 27.3+, per `PadSettings.swift`; untested on hardware)

---

## Privacy

PadFlow runs completely offline with no telemetry, analytics, crash-reporting SDKs, or network access.
Touch coordinates are evaluated transiently in memory and are never saved to disk or written to logs, and media queries ignore track titles, artists, albums, and artwork.
PadFlow requests only the single input-control permission needed to anchor the pointer while sliding and suppress accidental edge clicks.

---

## Support, License & Credits

- **Bug Reports (Primary):** [github.com/rajadityaaa23/PadFlow/issues](https://github.com/rajadityaaa23/PadFlow/issues) (include your macOS version, Mac or trackpad model, and external monitor connection if relevant; see also the [bug report template](.github/ISSUE_TEMPLATE/bug_report.md))
- **Security:** See [SECURITY.md](SECURITY.md) or [report a vulnerability privately](https://github.com/rajadityaaa23/PadFlow/security/advisories/new)
- **Changelog:** [CHANGELOG.md](CHANGELOG.md)
- **License:** PadFlow is original software licensed under the [MIT License](LICENSE) (`Copyright (c) 2026 Aditya Raj`).
- **Third-Party Credit:** PadFlow bundles [ungive/mediaremote-adapter](https://github.com/ungive/mediaremote-adapter) under the BSD 3-Clause License (`Copyright (c) 2025, Jonas van den Berg and contributors`); see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md) for full attribution.
