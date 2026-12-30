# PadFlow Technical Reference

Back to [README.md](../README.md).

This document covers PadFlow's coordinate system, exact routing thresholds, state machine, hardware actuators, repository layout, local code-signing and build pipeline, live logging, and `UserDefaults` schema. Every constant and behavior below is verified against `Sources/`, `Tests/`, `scripts/`, and `Package.swift` for `v1.0.2`.

---

## 1. Coordinate System & Threshold Reference

Trackpad touch frames arrive from `MultitouchSupport.framework` (`CMultitouch.h`, `MultitouchBridge.swift`) in normalized `[0, 1] × [0, 1]` coordinates with `(0, 0)` at the bottom-left corner and `(1, 1)` at the top-right corner.

### Zone Geometry & Corner Precedence

`Router.zone(_:_:)` (`Sources/PadFlowCore/Router.swift`) evaluates zones in strict precedence order:

1. **Top** (`y >= 1 - top`)
2. **Bottom** (`y <= bottom`)
3. **Left** (`x <= side`)
4. **Right** (`x >= 1 - side`)
5. **Center** (`nil` -> ignored and left to macOS)

Because `top` and `bottom` are checked first, **top and bottom rows own all four corners**.

### Complete Parameter & Threshold Table

| Parameter / Rule | Default | Configurable Range | Runtime Behavior & Source |
|---|---|---|---|
| **Left Edge (Brightness)** | `0.07` (`7%`, `x <= 0.07`) | `0.04–0.16` (`4%–16%`) | Vertical slide adjusts brightness of the display under the pointer (`PadSettings.sideEdgeWidth`, `Router.side`). |
| **Right Edge (Volume)** | `0.07` (`7%`, `x >= 0.93`) | `0.04–0.16` (`4%–16%`) | Vertical slide adjusts default CoreAudio output volume (`PadSettings.sideEdgeWidth`, `Router.side`). |
| **Top Edge (5 Buttons)** | `0.14` (`14%`, `y >= 0.86`) | `0.08–0.24` (`8%–24%`) | `5` equal-width slots (`Router.topButtonCount = 5`); `topButtonIndex(for:)` clamps `x` to `[0.0, 0.9999]`. |
| **Bottom Edge (Media Bar)** | `0.13` (`13%`, `y <= 0.13`) | `0.08–0.22` (`8%–22%`) | Tap left (`x < 0.5`) or right (`x >= 0.5`) half to seek; swipe horizontally for Previous/Next (`Router.bottom`). |
| **Directional Claim (Sliders)** | `abs(dy) >= 0.03` and `abs(dy) > 1.5 * abs(dx)` | Fixed | Claims vertical slider; moving `abs(dx) >= 0.03` before claim sets `phase = .ignored` and yields to macOS. |
| **Directional Claim (Bottom)** | `abs(dx) >= 0.03` and `abs(dx) > 1.5 * abs(dy)` | Fixed | Claims bottom swipe; moving `abs(dy) >= 0.03` before claim sets `phase = .ignored` and yields to macOS. |
| **Top Button Tap Rules** | `travel < 0.02`, same slot, `clicked \|\| (now - t0) < 0.25` | Fixed | Moving `travel >= 0.02` or crossing into a different `topButtonIndex` immediately emits `.cancel`. |
| **Bottom Tap Rules** | `!claimed`, `travel < 0.02`, `clicked \|\| (now - t0) < 0.25` | Fixed | Emits `.tap(.bottom, x: t.x0)` on finger lift (`Router.swift`). |
| **Bottom Swipe Arm** | `abs(dx) >= 0.12` (`swipeThreshold`) | Fixed | Emits `.swipeArmed(forward:)` (`"Release for Next ⏭"` / `"Release for Prev ⏮"`). |
| **Bottom Corridor Exit Guard** | `(f.y > bottom + 0.06) \|\| ((f.y - t.y0) >= 0.05)` | Fixed | Cancels claimed bottom swipe immediately if the finger drifts upward out of the bottom corridor. |
| **Bottom Off-Axis Veer Guard** | `(abs(dx) >= 0.05) && (abs(dy) > 0.65 * abs(dx))` | Fixed | Cancels claimed bottom swipe immediately on diagonal veer. |
| **Bottom Reversal Guard** | `(t.peakSwipeDX - currentAlong) >= 0.04 \|\| currentAlong < 0.06` | Fixed | Cancels armed swipe if pulled back `>= 0.04` from peak or inside `0.06` of `x0`. |
| **Slider Trackpad Travel Step** | `step = 0.06 / sliderSensitivity` (`sliderSensitivity` default `1.0`) | `0.5–2.5` (`UserDefaults` only) | Trackpad vertical travel required per emitted `.step(zone, n)` (`PadSettings.sliderSensitivity`, `RouterOwner.configure`). |
| **Slider Output Delta** | `5.0%` (`0.050`) per step; `1.25%` (`0.0125`) with `⇧⌥` | Fixed | `ZoneRouter.verticalDeltaPerStep = 0.050`, multiplied by `0.25` when `⇧⌥` (`.maskShift` + `.maskAlternate`) are held. |
| **Seek Chain Window** | `0.45s` (`450 ms`) | Fixed (`SeekChain.chainWindowSeconds`) | `doubleTapToSeek = true` (default): `0, ±5, ±10, ±15…`; `false`: `±5, ±10, ±15…` from tap 1. Resets on side flip, `> 0.45s`, or `end()`. |
| **Typing Suppression** | `2.5s` (`2500 ms`) | Fixed (`TypingSuppression.thresholdSeconds`) | Ignores new edge touches within `2.5 s` of real HID `keyDown` while leaving normal cursor/click/scroll active; excludes PadFlow synthetic keys via `SyntheticKeyPostHistory` (`2.7s` match window, `3.0s` retention, `+0.015s` lag / `-0.012s` lead tolerance). |
| **Palm Rejection (`majorAxis`)** | `<= 18.0` accepted; `> 18.0` dropped | `5.0–40.0` (UI, step `0.5`); `1.0–60.0` (`UserDefaults` clamp) | `RouterOwner` passes contacts with `majorAxis <= palmMajorAxisThreshold` into `Router.update`. UI label reads `"Palm ≥ %.1f"`. |

---

## 2. Gesture Rulebook & Architecture

### Pure State Machine (`PadFlowCore.Router`)

`Router.Phase` transitions cleanly on every multitouch frame (including empty frames):

- `.idle`: Waiting for the first non-palm contact (`state == 3` hover-in-range or `state == 4` touching). If `sinceKey < 2.5` or `zone(f.x, f.y) == nil`, transitions to `.ignored` until all contacts lift.
- `.tracking(Track)`: Single contact began in an edge zone.
  - **Live sliders (`.left`, `.right`):** Exempt from commit-on-lift and post-claim veer cancel. Once claimed vertically, horizontal inward drift continues stepping until lift or multi-finger passthrough.
  - **Commit-on-lift (`.top`, `.bottom`):** Top buttons show `"Release: <Label>"` (the button's label, defaulting to its action name) while held, flash on lift for `0.30s`, and commit `.tap(.top, x:)` on lift. Bottom swipes emit `.swipeArmed(forward:)` past `0.12` and `.swipeCommit(forward:)` only on clean lift.
- `.cancelled`: Triggered by contact ID replacement, top travel/slot-boundary exit, or bottom corridor/veer/reversal guards; stays cancelled until all contacts lift.
- `.ignored`: Center touch, typing-suppressed touch, or pre-claim cross-axis drag; stays ignored until all contacts lift (sliding from center into an edge never claims).
- `.passthrough`: Strictly entered whenever `contacts.count >= 2`, immediately emitting `[.cancel]` and remaining passthrough until `contacts.isEmpty`.

### Input & Pointer Anchoring (`MultitouchBridge`, `RouterOwner`, `EventTapInterceptor`)

1. **`MultitouchBridge`** (`Sources/PadFlow/Input/MultitouchBridge.swift`): Dynamically loads `/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport` via `dlopen`/`dlsym`, registers `MTRegisterContactFrameCallback` across all connected built-in and Magic Trackpad devices, and maps `MTTouch` (96-byte C struct in `Sources/CMultitouch/include/CMultitouch.h`) to `TouchSample`.
2. **`RouterOwner`** (`Sources/PadFlow/Engine/RouterOwner.swift`): Single `NSLock`-guarded owner that merges non-palm state `3`/`4` contacts across connected devices, filters `majorAxis <= palmMajorAxisThreshold`, queries `SyntheticEvents.secondsSinceRealKeyDown()`, captures the touch-start pointer anchor outside the lock, and dispatches `RouterDispatch` snapshots onto `@MainActor` `ZoneRouter` with generation checks.
3. **`EventTapInterceptor`** (`Sources/PadFlow/Input/EventTapInterceptor.swift`): Creates a `.cghidEventTap` subscribing only to `.mouseMoved`, `.leftMouseDown`, `.leftMouseUp`, and `.leftMouseDragged` (never tapping scroll wheel or gesture events).
   - Events tagged with `SyntheticEvents.userDataMarker` (`0x5041_4446_4C4F_5701`) pass through untouched.
   - When `owner.pointerClaimed` is true, `.mouseMoved` and `.leftMouseDragged` warp to the touch-start anchor (`CGWarpMouseCursorPosition` + `CGAssociateMouseAndMouseCursorPosition(1)`) and return `nil` to freeze the cursor.
   - `shouldSwallowLeftMouseDown` swallows physical clicks inside an active edge track (recording `pendingClick` for `.top`/`.bottom` so lifting fires once) and for `< 0.3s` after an edge tap.

### Media Control (`SeekMath`, `MediaRemoteController`)

- **`MediaRemoteController`** (`Sources/PadFlow/Actuators/MediaRemoteController.swift`) is a Swift `actor` wrapping the vendored `ungive/mediaremote-adapter` (`Contents/Resources/mediaremote-adapter.pl` + `Contents/Frameworks/MediaRemoteAdapter.framework`).
- Invokes `/usr/bin/perl` directly via `Process` (never a shell) with a `3.0s` timeout (`SIGTERM`, followed by `SIGKILL` after `0.25s`), epoch/generation cancellation, and request sequence deduplication.
- **Non-PII decoding:** `AdapterPayload` decodes only `bundleIdentifier`, `parentApplicationBundleIdentifier`, `playing`, `playbackRate`, `durationMicros`, `elapsedTimeMicros`, `elapsedTimeNowMicros`, `timestampEpochMicros`, and `supportedCommands`. Track titles, artists, albums, and artwork are omitted, and `stderr` is drained and discarded.
- **Seek math (`SeekMath` in `Router.swift`):**
  - `effectiveRate` defaults to `1.0` when `playing == true` and `playbackRate` is nil or `<= 0` (handling Spotify's omitted `playbackRate`).
  - `captureBaseMicros` computes `elapsed + max(0, captureEpoch - tsEpoch) * rate * 1e6` when `timestampEpochMicros` is finite and `> 0`, avoiding bogus epoch-`0` jumps, and clamps to `durationMicros` / `9e18`.
  - `computeTargetMicros` advances from `baseMicros` by `elapsedSinceCapture * rate * 1e6 + signedTotalSeconds * 1e6`, clamped to `[1, max(durationMicros - 1e6, 1)]` when duration is known.
- **Skip support (`commandNextTrack = 4`, `commandPreviousTrack = 5`):** Runs `send`, falls back to `send --force`, then `NX_KEYTYPE_NEXT`/`NX_KEYTYPE_PREVIOUS` media keys when supported or unknown; respects `disabled` or `missing` in `supportedCommands` (such as standalone Chrome YouTube videos) and reports `"Next unavailable"` / `"Prev unavailable"`.

### System Actuators & UI

- **`DisplayBrightness`** (`Sources/PadFlow/Actuators/DisplayBrightness.swift`): Built-in panels use dynamically loaded `DisplayServices.framework` (`DisplayServicesGetBrightness` / `DisplayServicesSetBrightness`). External displays are matched via `CoreDisplay_DisplayCreateInfoDictionary` and `DCPAVServiceProxy` (`Location == "External"`) and driven off the main thread (`local.padflow.ddc` queue) via `IOAVServiceCreateWithService` / `IOAVServiceWriteI2C` / `IOAVServiceReadI2C` (chip `0x37`, data `0x51`, VCP `0x10`) with `45 ms` (`0.045s`) write coalescing.
- **`AudioController`** (`Sources/PadFlow/Actuators/AudioController.swift`): Tracks `kAudioHardwarePropertyDefaultOutputDevice` via CoreAudio listener, reads/writes scalar volume (`kAudioDevicePropertyVolumeScalar` on main or channels `1, 2`) and mute (`kAudioDevicePropertyMute`), unmutes automatically when stepping volume upward from muted, and falls back to `NX_KEYTYPE_SOUND_UP` / `NX_KEYTYPE_SOUND_DOWN` / `NX_KEYTYPE_MUTE`.
- **`HapticEngine`** (`Sources/PadFlow/Actuators/HapticEngine.swift`) & **`HapticFeedbackPolicy`** (`Sources/PadFlowCore/Haptics.swift`): Dynamically loads `MTActuatorCreateFromDeviceID`, `MTActuatorOpen`, `MTActuatorClose`, and `MTActuatorActuate` from `MultitouchSupport.framework` (actuation IDs `3...6`), with pattern-matched `NSHapticFeedbackManager` fallback (`.levelChange` / `.alignment` / `.generic`). Top buttons fire a fixed strong click (`6`); sliders fire only when `didChange` is true and scale monotonically with level (`3` `< 0.34`, `4` `< 0.67`, `6` `>= 0.67`), falling back to direction (`4` up, `3` down) when scalar level is unavailable; bottom swipe-arm fires an instant 4-pulse high-frequency burst (`3@0ms`, `4@15ms`, `6@30ms`, `4@45ms`) and commit fires `6`; seek chains escalate symmetrically with cumulative seconds (`±5s`: `3`, `±10s`: `4`, `±15s`: `6`, `±20s`: `6, 4@28ms`, `±25s+`: `6, 6@28ms`). Follow-up pulses are cancelled on new patterns, `.cancel`, `stop()`, and `shutdown()`.
- **`SyntheticEvents`** (`Sources/PadFlow/Actuators/SyntheticEvents.swift`): Posts keyboard shortcuts from an isolated `CGEventSource(stateID: .privateState)` onto `.cgSessionEventTap`, and posts `.systemDefined` (subtype `8`) media keys via `NSEvent.otherEvent` with `cgEvent.flags = []`, so physically held modifiers do not leak into synthesized events.
- **`FloatingHUDPanel` & `PadFlowApp`**: Uses `#available(macOS 26.0, *)` SwiftUI `GlassEffectContainer` / `.glassEffect` (verified on `macOS 27.2.1`) with an `NSVisualEffectView` fallback compiled for earlier deployment targets (`14.0–25.x`, untested on hardware). `WindowVisibilityObserver` attaches to the popover `NSWindow` occlusion/key state so the 30 Hz Diagnostics `TimelineView` runs strictly while expanded and visible.

---

## 3. Project Structure

```text
PadFlow/
├── Package.swift                           # SwiftPM manifest (tools 5.9, macOS 14+, StrictConcurrency)
├── PadFlow.entitlements                    # Unsandboxed entitlement (com.apple.security.app-sandbox = false)
├── LICENSE                                 # MIT License
├── THIRD_PARTY_NOTICES.md                  # mediaremote-adapter BSD-3-Clause notice
├── SECURITY.md                             # Private vulnerability reporting & local-only audit
├── CHANGELOG.md                            # Release history (Keep a Changelog + SemVer)
├── .github/
│   ├── ISSUE_TEMPLATE/
│   │   └── bug_report.md                   # GitHub bug report template
│   └── workflows/
│       ├── ci.yml                          # macOS arm64 swift build & swift test CI
│       └── release-tap.yml                 # SHA256SUMS.txt upload & Homebrew cask sync
├── Assets/                                 # Bundled PadFlow.icns, MenuBarIconTemplate.pdf, PadFlowLogo.png
├── docs/
│   ├── TECHNICAL.md                        # This technical & developer reference
│   ├── social-preview.png                  # 1280x640 repository social preview image
│   └── images/                             # Visual assets linked from README.md (.jpg)
├── scripts/
│   ├── build-app.sh                        # Builds release binary, bundles adapter, signs & installs
│   ├── build-dmg.sh                        # Packages, verifies & mount-tests compressed .dmg
│   ├── build-mediaremote-adapter.sh        # Builds arm64 MediaRemoteAdapter.framework & test client
│   ├── generate-assets.swift               # Dev-only legacy asset & diagram generator (do not run for UI previews)
│   └── generate-social-preview.py          # Offline local generator for docs/social-preview.png
├── Sources/
│   ├── CMultitouch/                        # C ABI layout for MTTouch (96-byte struct)
│   ├── PadFlowCore/
│   │   ├── Haptics.swift                   # Pure HapticPulse, HapticPattern, HapticFeedbackPolicy
│   │   └── Router.swift                    # Pure Router, TypingSuppression, SeekChain, SeekMath
│   └── PadFlow/
│       ├── App/PadFlowApp.swift            # MenuBarExtra, AppDelegate, hot-plug/wake recovery, PopoverView
│       ├── Input/
│       │   ├── EventTapInterceptor.swift   # CGEventTap click swallow & cursor anchor
│       │   └── MultitouchBridge.swift      # dlopen MultitouchSupport bridge
│       ├── Engine/
│       │   ├── PadSettings.swift           # UserDefaults persistence, SMAppService, OS permission label
│       │   ├── RouterOwner.swift           # Lock-guarded MT frame merger & dispatch owner
│       │   ├── UnistrokeRecognizer.swift   # $1 Unistroke Recognizer (compiled in v1.0.0, not wired into edge router)
│       │   └── ZoneRouter.swift            # MainActor actuator coordinator, HUD state, 3s menu bar icon
│       ├── Actuators/
│       │   ├── AudioController.swift
│       │   ├── DisplayBrightness.swift
│       │   ├── HapticEngine.swift
│       │   ├── MediaRemoteController.swift
│       │   └── SyntheticEvents.swift
│       └── UI/FloatingHUDPanel.swift       # Full (548x278) & Minimal contextual edge HUDs
├── Tests/PadFlowTests/
│   ├── HapticsTests.swift                  # 8 unit tests for HapticFeedbackPolicy
│   ├── RouterTests.swift                   # 39 unit tests for Router & TypingSuppression
│   └── SeekChainTests.swift                # 14 unit tests for SeekChain & SeekMath
└── Vendor/mediaremote-adapter/             # Pinned upstream mediaremote-adapter (BSD-3-Clause)
```

---

## 4. Developer Build, Self-Signed Certificate & DMG Packaging

### Prerequisites & Targets

- **Verified hardware/OS:** Apple Silicon (`arm64`), tested on **macOS 27.2.1** with Swift `6.4.4`, `arm64-apple-macosx27.2.0`, Clang, and `iconutil`.
- **Build deployment target:** `Package.swift` (`swift-tools-version: 5.9`, `StrictConcurrency`), `scripts/build-mediaremote-adapter.sh` (`-arch arm64 -mmacosx-version-min=14.0`), and `scripts/build-app.sh` (`LSMinimumSystemVersion = 14.0`) set a macOS 14.0 minimum deployment target. Runtime behavior on macOS versions below `27.2.1` or `27.3+` is untested on hardware.

### Create a Self-Signed `"PadFlow Local"` Certificate (Once)

Signing local builds with a consistent `"PadFlow Local"` certificate keeps macOS permission grants valid across rebuilds:

1. Open **Keychain Access -> Certificate Assistant -> Create a Certificate...**.
2. Set **Name:** `PadFlow Local`, **Identity Type:** `Self Signed Root`, **Certificate Type:** `Code Signing`.
3. Open the certificate in your `login` keychain, expand **Trust**, and set **Code Signing** to **Always Trust**.

### Build, Test, Install & Package Commands

```bash
git clone https://github.com/rajadityaaa23/PadFlow.git
cd PadFlow

swift build                       # Debug build (CMultitouch, PadFlowCore, PadFlow)
swift test                        # Runs 53 unit tests (39 RouterTests + 14 SeekChainTests)
./scripts/build-app.sh            # Builds adapter + release binary, signs & verifies ./build/PadFlow.app
./scripts/build-app.sh --install  # Quits running app, installs to /Applications/PadFlow.app, verifies & launches
./scripts/build-dmg.sh            # Stages, compresses, verifies & mount-tests ./build/PadFlow-1.0.2-arm64.dmg
./scripts/build-dmg.sh --rebuild  # Runs ./scripts/build-app.sh first, then builds the DMG
```

Verify the installed bundle signature:

```bash
codesign --verify --deep --strict /Applications/PadFlow.app
```

### Permission Pane Branching (`PadSettings.accessibilitySettingLabel`)

`Sources/PadFlow/Engine/PadSettings.swift` chooses the displayed permission pane name by OS version:

- `majorVersion < 27`: `"Accessibility"` (unverified on hardware).
- `majorVersion == 27 && minorVersion < 3`: `"Device Control and Data Access"` (**verified** on `macOS 27.2.1`).
- `majorVersion >= 28 || (majorVersion == 27 && minorVersion >= 3)`: `"System & App Protection Override"` (unverified on hardware).

On all macOS versions, `PopoverView.openAccessibilitySettings()` (`Sources/PadFlow/App/PadFlowApp.swift`) opens `x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility`. Note that `scripts/build-dmg.sh` generates `INSTALL.txt` inside the DMG with all three pane names listed.

---

## 5. Live Diagnostics (`log stream`) & `UserDefaults` Keys

### Streaming Logs

Stream categorical routing and actuator logs (`subsystem == "local.padflow"`, category `"MediaBar"`):

```bash
log stream --predicate 'subsystem == "local.padflow"' --level info
```

Log prefixes: `[a]` / `[a-router]` (bottom-zone entry and drop reasons such as `typingSuppression`, `palmThreshold`, `passthrough`), `[b]` (bottom gesture classification and pre-fire cancellation), `[c]` (seek-chain arming and actuator calls), `[d]` (synthetic key/media-key posts), `[mr]` (`MediaRemoteController` outcomes and command IDs), `[mc]` (Mission Control launch failures). Logs contain **zero** raw touch coordinates and **zero** track titles, artists, or albums.

### `UserDefaults` Domain (`local.padflow`)

| Key | Type | Default | Range / Values & Notes |
|---|---|---|---|
| `isEnabled` | `Bool` | `true` | Master edge-router enable toggle. |
| `hudMode` | `String` | `"full"` | `"full"`, `"minimal"`, or `"hidden"`. |
| `doubleTapToSeek` | `Bool` | `true` | `true`: `0, ±5, ±10, ±15…`; `false`: `±5, ±10, ±15…` from tap 1. |
| `sideEdgeWidth` | `Float` | `0.07` | Clamped `0.04...0.16` (left & right width fraction). |
| `topEdgeHeight` | `Float` | `0.14` | Clamped `0.08...0.24` (top row height fraction). |
| `bottomEdgeHeight` | `Float` | `0.13` | Clamped `0.08...0.22` (bottom bar height fraction). |
| `sliderSensitivity` | `Float` | `1.0` | `UserDefaults`-only (no UI slider); clamped `0.5...2.5`; sets `Router.step = 0.06 / sliderSensitivity`. Example: `defaults write local.padflow sliderSensitivity -float 1.5`. |
| `palmMajorAxisThreshold` | `Float` | `18.0` | UI slider `5.0...40.0` (step `0.5`); `UserDefaults` clamped `1.0...60.0`. Contacts `<= threshold` are accepted. |
| `topButtonsConfig` | `Data` (JSON) | 5 defaults | JSON array of `[TopButtonConfig]` (`Notes`, `Screenshot`, `Mission Control`, `Play/Pause`, `Mute`). Legacy `"showDesktop"` entries migrate automatically to `.missionControl`. |

---

## 6. Update Policy (Zero-Network Guardrail)

To uphold PadFlow's offline, zero-network privacy guarantee:

- **Never bundle Sparkle or any background updater** (nor any telemetry, analytics, crash-reporting, or networking library) into `PadFlow.app`.
- **Supported update channels only:** `brew upgrade --cask padflow` or manual download from [GitHub Releases](https://github.com/rajadityaaa23/PadFlow/releases).
- **Future UI constraint:** If a **"Check for Updates"** button is ever added, it may only open the GitHub Releases URL in the user's default browser (`NSWorkspace.shared.open`); the app itself must never make network requests.
