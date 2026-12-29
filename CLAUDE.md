# CLAUDE.md — PadFlow (Local-First macOS Trackpad Control Pad)

> **Project goal:** Build **PadFlow**, a native, zero-telemetry, local-first macOS menu bar utility (macOS 14 Sonoma through macOS 26 Tahoe / macOS 27.3+) that turns a MacBook built-in trackpad or Magic Trackpad into a programmable control surface whenever you hold a modifier key (default: Right `⌘`). Release the key, and the trackpad behaves 100% normally.

---

## 1. Research Context, Competitive Landscape & Key Findings

### Reference Product Analysis: ZincWolf Trackpad
- **Product:** [ZincWolf Trackpad](https://zincwolf.app/trackpad) ([Launch Demo Video](https://www.youtube.com/watch?v=6cSkyeH_jl4))
- **Pricing & Licensing:** $19.99 one-time (~₹2,300 w/ GST in India via UPI/card), 2.x updates included, no subscription, no account, single-Mac license, no free trial (refund within 3 days if unactivated or unfixable bug). New Year promo bundles all 10 apps for $119 (or buy 2, get 1 free; 2-Mac license $169).
- **Company:** Solo/indie operation by Vivek Gowda S out of Bengaluru, India; also appears under parallel domain `https://glasswave.app`. Site hosted on Vercel; license DB/anonymous analytics on OVHcloud (Canada).
- **Backend reality:** There is **no server backend** for gesture processing. All touch capture, gesture matching, OS actuation, and HUD rendering run strictly on-device. Network calls in the commercial app exist only for license checks, updates, and optional crash reports. PadFlow omits licensing/telemetry altogether (100% offline).
- **Important Demo vs. Hardware Caveats:**
  - Physical MacBook trackpads have **no LEDs**—glowing trackpad edges in the viral demo (1.3M+ views, 25.4K likes, posted Dec 23, 2026) are overlaid video graphics. Real feedback is shown on screen via a non-activating floating HUD.
  - Commenters on the demo reported compatibility issues on **MacBook Air M5** and older Intel hardware (e.g., MacBook Air 2019), reinforcing the need to **never hardcode multitouch device IDs** and to re-enumerate devices dynamically.
  - Cannot be distributed on the **Mac App Store** because raw multitouch reading and global HID interception require App Sandbox disabled and private macOS frameworks.

### Free Alternatives Benchmark (Why Build PadFlow?)
No single free tool currently bundles all three core features (edge sliders + top button bar + custom drawn shapes) plus external DDC/CI monitor brightness under one modifier key:

| Tool | Price / License | Signing & OS | Strengths | Gaps vs. PadFlow |
| :--- | :--- | :--- | :--- | :--- |
| **Brink** (`https://zerowing.in/brink/`) | Freeware | Apple-notarized (Rust/Tauri), macOS 13+ | Optional `Fn`/`⌥` modifier, 4 edges, 4 double-tap corners, haptics, Magic Mouse | No drawn shapes, no top button bar |
| **Padrail** (`https://padrail.com/`) | Freeware | Apple-notarized, macOS 13+ | External monitor brightness, per-app adaptive edges, clipboard strip, headphone cap | No drawn shapes, built-in trackpad focus |
| **Ledge** (`https://github.com/CTAGRAM/ledge`) | Free (MIT OSS) | **Not** notarized, macOS 14+ | Top-edge Touch Bar layout, palm rejection, 6 double-tap zones, zero network code | Built-in display brightness only; Accessibility resets on unsigned updates |
| **Tactile** (`https://github.com/jorchford/tactile`) | Free core ($9.90 Pro) | macOS 14+ (<60 MB RAM, 0% idle CPU) | 12 drawn letters (`B,F,T,W,Q,O,S,C,V,Z,L,N`), 8 directional strokes, window snapping | Per-app profiles & Magic Mouse Pro locked behind $9.90 |
| **Hammerspoon / Jitouch** | Free (OSS) | Legacy / scripting | Lua-scriptable automation (Hammerspoon); legacy draw gestures (Jitouch, last updated Jan 2023) | Complex setup or outdated on modern macOS |

**PadFlow goal:** Combine all of the best ideas above into one clean, signed, local-first Swift app—including external monitor DDC/CI brightness and M-series compatibility.

---

## 2. Complete Product & Functional Specification

### Core Activation & Passthrough Rules
- **Dormant by default:** Zero interference when the trigger key is released.
- **Configurable trigger key(s):** Left or Right `⌘`, `⌥`, `⌃`, `⇧`, `fn`, "either side" variants, or multi-modifier combos. Default: **Right `⌘` (`kVK_RightCommand = 0x36`)**.
- **Two-finger passthrough:** If 2 or more fingers touch the trackpad while the modifier is held, immediately release cursor/scroll suppression so native macOS scrolling, pinch-to-zoom, and desktop swipes continue uninterrupted.
- **Stationary tap/click passthrough:** A tap or Force Click in the center zone (total movement below deadzone threshold) passes straight through as a normal macOS click—works with Tap to Click **on or off**.
- **Release-to-dismiss:** Lifting the trigger key immediately resets state to `IDLE`, hides the HUD, and restores normal trackpad behavior.
- **Disable any zone independently:** Turning off any zone (e.g., bottom slider, top bar, or draw pad) hands that region back to macOS.
- **Multi-trackpad support:** MacBook built-in trackpad, external Magic Trackpad, or both simultaneously.

### Four Trackpad Zones (Single Finger While Trigger Held)
1. **Edge Sliders (Left, Right, optional Bottom):** Continuous 1D drag mapped to continuous system controls or discrete Up/Down actions, with Force Touch haptic ticks on every step.
2. **Top Button Row:** 1 to 8 configurable tap/click targets along the top strip. Supports both light tap and physical press. When 3 or fewer buttons exist, user can customize each button's relative width weight.
3. **Center Draw Pad:** Single-stroke freehand shape recognizer. User enrolls each custom shape (circle, tick, Z, swipe up, etc.) by drawing it **3 times** (can add more samples later). Recognizer rejects low-confidence strokes ("do nothing rather than guess") and warns during training if a new shape collides too closely with an existing one.
4. **Floating On-Screen HUD:** Non-activating overlay (`ignoresMouseEvents = true`, never steals focus). Three modes:
   - **Minimal (default):** Shows only active interaction (slider value/icon, hovered button label, or live drawn stroke + recognized action name).
   - **Full Pad:** Displays the entire miniature trackpad map (sliders, buttons, draw area).
   - **Hidden:** No overlay at all.
   - **Position:** Bottom center of active screen, or beside the pointer.

### Complete Action Catalog

**Button & Drawn Shape Actions:**
- **Music & Sound:** Play/Pause, Next Track, Previous Track, Volume, Mute
- **Screen:** Brightness, Sleep Display, Lock Screen, Screenshots
- **Your Mac:** Mission Control, App Windows, Show Desktop, Spotlight
- **Editing:** Copy, Paste, Cut, Undo, Redo, Select All
- **Tabs & Windows:** New Tab, Close Tab, Next Tab, Back, Forward, Reload, Minimize, Full Screen, Switch to Last App
- **Open Something:** Open an App, Open a File, Open a Folder, Open a URL/Link
- **Anything Else:** Any custom keyboard shortcut, Automated text typing, Run an Apple Shortcut from the Shortcuts app

**Slider Actions (Left, Right, Bottom edges):**
- Volume
- Screen Brightness (built-in display + external DDC/CI monitor)
- Keyboard Backlight Brightness
- Scroll
- Zoom
- Switch Apps
- Switch Tabs
- Switch Desktops / Spaces
- Undo and Redo
- Track / Media Position Scrubbing ("Your place in a track")
- Two custom actions of your own (one for `+` direction, one for `-` direction)

### Per-App Layouts & Persistence
- One global **Default ("Everything")** layout plus optional per-app overrides keyed by macOS `bundleIdentifier`.
- When the frontmost app changes (`NSWorkspace.didActivateApplicationNotification`), immediately hot-swap active sliders, top buttons, widths, and shape templates.
- Full JSON export/import so a layout (including trained shapes) can be moved to another Mac.
- Stored 100% locally under `~/Library/Application Support/PadFlow/`.

### All 42 Ready-Made Preset Templates

**31 App-Specific Templates** (each ships with sensible app shortcuts; users can edit anything):
1. Claude (`com.anthropic.claudefordesktop`)
2. ChatGPT (`com.openai.chat`)
3. Codex (verify bundle ID at runtime / user-selectable)
4. Safari (`com.apple.Safari`)
5. Chrome (`com.google.Chrome`)
6. Xcode (`com.apple.dt.Xcode`)
7. VS Code (`com.microsoft.VSCode`)
8. Grok Build / Cursor (`com.todesktop.230313mzl4w4u92` for Cursor; verify Grok Build ID)
9. Terminal (`com.apple.Terminal`)
10. Finder (`com.apple.finder`)
11. Mail (`com.apple.mail`)
12. Notes (`com.apple.Notes`)
13. Messages (`com.apple.MobileSMS`)
14. Music (`com.apple.Music`)
15. Spotify (`com.spotify.client`)
16. Photos (`com.apple.Photos`)
17. Pages (`com.apple.iWork.Pages`)
18. Keynote (`com.apple.iWork.Keynote`)
19. Numbers (`com.apple.iWork.Numbers`)
20. Final Cut Pro (`com.apple.FinalCut`)
21. Logic Pro (`com.apple.logic10`)
22. Figma (`com.figma.Desktop`)
23. Photoshop (`com.adobe.Photoshop`)
24. Premiere Pro (`com.adobe.PremierePro.24` — prefix match `com.adobe.PremierePro`)
25. After Effects (`com.adobe.AfterEffects` — prefix match)
26. Slack (`com.tinyspeck.slackmacgap`)
27. Zoom (`us.zoom.xos`)
28. Notion (`notion.id`)
29. Word (`com.microsoft.Word`)
30. Excel (`com.microsoft.Excel`)
31. PowerPoint (`com.microsoft.Powerpoint`)

**11 Everyday / Task-Specific Templates:**
1. Media
2. Everyday
3. Windows and Spaces
4. Browsing
5. Writing
6. Reading
7. Screenshots
8. Presenter
9. Video
10. Mac Controls
11. Minimal

### Privacy & Non-Goals
- **One permission only:** Accessibility (`AXIsProcessTrusted`).
- **Zero accounts, zero licensing server, zero analytics, zero crash reporting.**
- **No touch logging:** Raw `(x, y)` coordinates are processed transiently in memory and never persisted; only user-trained normalized shape vectors are saved locally.

---

## 3. Technical Architecture, API Matrix & Critical Edge Cases

### 4-Layer Local Daemon Pipeline
Runs as an `LSUIElement = 1` menu-bar-only Swift/AppKit + SwiftUI daemon (`com.apple.security.app-sandbox = false`).

```text
┌──────────────────────────────────────────────────────────┐
│                  1. Hardware Input Layer                 │
│  MultitouchSupport.framework (raw x/y/size/state/id)     │
│  + CGEventTap (flagsChanged, mouseMoved, scroll, clicks) │
└───────────────────────────┬──────────────────────────────┘
                            ▼
┌──────────────────────────────────────────────────────────┐
│                2. Session State Machine                  │
│  IDLE ──(Right ⌘ down)──▶ ARMED ──(1 finger)──▶ ACTIVE   │
│    ▲                         │ (2+ fingers)              │
│    └────(Right ⌘ up)─────────┴────▶ PASSTHROUGH          │
└───────────────────────────┬──────────────────────────────┘
                            ▼
┌──────────────────────────────────────────────────────────┐
│               3. Zone & Gesture Router                   │
│  • Left/Right/Bottom strips ──▶ SliderAccumulator        │
│  • Top strip (y >= 0.84)    ──▶ ButtonBarHitTester       │
│  • Center region            ──▶ $1 Unistroke Recognizer  │
└───────────────────────────┬──────────────────────────────┘
                            ▼
┌──────────────────────────────────────────────────────────┐
│             4. System Actuators & Haptics                │
│  CoreAudio | DisplayServices | DDC/CI | CoreBrightness   │
│  CGEvent shortcut/media injection | MTActuator haptics   │
└───────────────────────────┬──────────────────────────────┘
                            ▼
┌──────────────────────────────────────────────────────────┐
│            5. Floating HUD & Settings UI                 │
│  Borderless NSPanel (SwiftUI) + MenuBarExtra Settings    │
└──────────────────────────────────────────────────────────┘
```

### Exact macOS APIs & Frameworks Matrix

| Subsystem | Framework / API | Implementation Details |
| :--- | :--- | :--- |
| Raw multitouch | `MultitouchSupport.framework` (private) | Dynamic `dlopen` loader (see `MultitouchBridge.swift` below). Attach to all devices via `MTDeviceCreateList()`; re-attach on `NSWorkspace.didWakeNotification`. |
| Modifier & cursor freeze | `CoreGraphics` (`CGEvent.tapCreate`) | Watch `flagsChanged` with raw hardware keycodes (Right `⌘` = `0x36`, Left `⌘` = `0x37`, Left/Right `⌥`/`⌃`/`⇧`, `fn`). Intercept `mouseMoved`, `leftMouseDragged`, `scrollWheel`, clicks. Return `nil` during `ACTIVE` single-finger control; pass through on `PASSTHROUGH` (2+ fingers) or stationary center click. |
| Volume & mute | `CoreAudio` | Query `kAudioHardwarePropertyDefaultOutputDevice`; set `kAudioDevicePropertyVolumeScalar` / `kAudioDevicePropertyMute`, with fallback to `NX_KEYTYPE_SOUND_UP`/`DOWN`/`MUTE` media key events. |
| Built-in brightness | `DisplayServices.framework` (private) | `dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)` and resolve `DisplayServicesGetBrightness` / `DisplayServicesSetBrightness`. |
| External monitor brightness | `IOAVService` / DDC/CI | Integrate `AppleSiliconDDC` (VCP code `0x10` luminance) to adjust USB-C / DisplayPort external displays smoothly on Apple Silicon. |
| Keyboard backlight | `CoreBrightness.framework` (private) | Dynamically resolve `KeyboardBrightnessClient` via `NSClassFromString` and invoke `brightnessForKeyboard:` / `setBrightness:forKeyboard:` (`keyboardID = 1`). |
| Force Touch haptics | `MultitouchSupport` (`MTActuator*`) | Resolve `MTActuatorCreateFromDeviceID`, `MTActuatorOpen`, `MTActuatorActuate(ref, id, 0, 0, 0)` (IDs `3`–`6` = crisp ticks). Fallback: `NSHapticFeedbackManager.defaultPerformer.perform(.generic, ...)`. |
| Per-app switching | `AppKit` (`NSWorkspace`) | Observe `didActivateApplicationNotification`, read `frontmostApplication?.bundleIdentifier`, hot-swap `PadLayout`. |
| Shape recognition | `$1 Unistroke Recognizer` (pure Swift) | Resample to `N = 64`, rotate to indicative angle `0`, scale to `250×250` (with 1D line guard), translate centroid to origin, Golden Section Search. Cutoff `minimumScore = 0.80`; collision warning `collisionThreshold = 0.85`. |
| Shortcuts, media & automation | `CGEvent` + `NSEvent` + `Process` | Virtual keystrokes via `CGEvent(keyboardEventSource:virtualKey:keyDown:)`; Play/Next/Prev via `NSEvent.otherEvent(with: .systemDefined, subtype: 8, ...)`; Apple Shortcuts via `/usr/bin/shortcuts run "<Name>"` (or `shortcuts://run-shortcut?name=...`); open files/apps/URLs via `NSWorkspace.shared.open`. |
| Floating HUD | `NSPanel` + `SwiftUI` | `.nonactivatingPanel`, `.borderless`, `level = .floating` (or `.statusBar`), `collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]`, `ignoresMouseEvents = true`, `NSVisualEffectView(material: .hudWindow)`. |

### Suggested `Codable` Schema Fields (`LayoutStore.swift`)
Define clean, versioned JSON structs containing at minimum:
- **`PadConfig` (global settings):** `schemaVersion: Int`, `triggerKeyCodes: [UInt16]`, `allowEitherSideModifier: Bool`, `edgeWidth: Float` (default `0.08`), `bottomSliderEnabled: Bool`, `bottomEdgeHeight: Float` (default `0.10`), `topRowEnabled: Bool`, `topRowHeight: Float` (default `0.16`), `drawPadEnabled: Bool`, `tapDeadzone: Float` (default `0.015`), `palmMajorAxisThreshold: Float` (default `18.0`), `sliderSensitivity: Float`, `hapticEnabled: Bool`, `hapticActuationID: Int32` (default `3`), `hudMode: HUDMode` (`.minimal` / `.full` / `.hidden`), `hudPosition: HUDPosition` (`.bottomCenter` / `.nearCursor`), `launchAtLogin: Bool`.
- **`PadLayout` (per-app or default):** `id: UUID`, `name: String`, `bundleIdentifier: String?` (`nil` = global default), `leftSlider: SliderBinding?`, `rightSlider: SliderBinding?`, `bottomSlider: SliderBinding?`, `topButtons: [ButtonBinding]` (1–8 items), `buttonWidthWeights: [Double]` (used when `count <= 3`), `shapes: [ShapeTemplate]`.
- **`ActionSpec` (enum, `Codable`, `Sendable`):** Cases for every built-in action above plus `.shortcut(keyCode: UInt16, modifiers: UInt64)`, `.typeText(String)`, `.appleShortcut(name: String)`, `.openPath(String)`, `.openURL(URL)`, `.sliderPair(positive: Box<ActionSpec>, negative: Box<ActionSpec>)`.

### Critical macOS Edge Cases & Gotchas (Hard Rules)
1. **App Sandbox MUST be OFF:** `com.apple.security.app-sandbox = false` or `MultitouchSupport` and `CGEventTap` silently fail.
2. **Menu-bar-only app:** Set `LSUIElement` = `true` in `Info.plist`.
3. **Never hardcode MT device IDs:** Always enumerate `MTDeviceCreateList()` and read `MTDeviceGetDeviceID()`. Hardcoded IDs (like `0x200000001000000`) break on newer Apple Silicon hardware (including M5 MacBook Air) and external Magic Trackpads.
4. **Sleep/wake & Bluetooth recovery:** Re-enumerate and re-attach devices 0.5 s after `NSWorkspace.didWakeNotification` (and handle Magic Trackpad connect/disconnect).
5. **Tap timeout auto-recovery:** Listen for `.tapDisabledByTimeout` and `.tapDisabledByUserInput` inside the `CGEventTap` callback and immediately call `CGEvent.tapEnable(tap: tap, enable: true)`.
6. **Palm rejection & deadzone:** Ignore contacts whose `majorAxis > palmMajorAxisThreshold`; require normalized delta `>= 0.015` (~1 mm) before locking a drag vs. treating it as a stationary center click.
7. **Zero idle CPU:** Suspend gesture math and HUD rendering whenever trigger key is up (or `touches.isEmpty`); target `~0.0%` idle CPU and `<40 MB` RAM.
8. **Swift/C struct alignment:** Keep `MTTouch` in C (`CMultitouch.h`)—never redefine it in pure Swift—to guarantee the exact 96-byte ABI layout on arm64 & x86_64.
9. **Persistent local signing:** Ad-hoc builds change the binary CDHash and wipe Accessibility grants every rebuild. Sign every build with a persistent local Keychain certificate (`PadFlow Local`).

---

## 4. Recommended Project Layout (SwiftPM / Xcode App)

```text
PadFlow/
├── Package.swift                      # macOS 14+, targets: CMultitouch + PadFlow
├── scripts/
│   └── build-app.sh                   # Builds .app bundle + signs with persistent local cert
├── Sources/
│   ├── CMultitouch/
│   │   ├── include/CMultitouch.h      # Exact C ABI structs for MTTouch
│   │   └── CMultitouch.c              # Empty stub for SwiftPM C target
│   └── PadFlow/
│       ├── App/
│       │   ├── PadFlowApp.swift       # MenuBarExtra + Settings window
│       │   └── PermissionManager.swift# AXIsProcessTrusted + macOS 14–27.3 guide
│       ├── Input/
│       │   ├── MultitouchBridge.swift # Dynamic dlopen wrapper for all MT devices
│       │   ├── ModifierMonitor.swift  # Left/Right hardware keycode monitor
│       │   └── EventTapInterceptor.swift
│       ├── Engine/
│       │   ├── SessionStateMachine.swift
│       │   ├── ZoneRouter.swift
│       │   ├── UnistrokeRecognizer.swift
│       │   └── LayoutStore.swift
│       ├── Actuators/
│       │   ├── AudioController.swift
│       │   ├── DisplayBrightness.swift
│       │   ├── KeyboardBacklight.swift
│       │   ├── HapticEngine.swift
│       │   └── ActionExecutor.swift
│       └── UI/
│           ├── FloatingHUDPanel.swift
│           ├── PadSettingsView.swift
│           └── ShapeTrainerView.swift
└── Tests/
    └── PadFlowTests/
        └── UnistrokeRecognizerTests.swift
```

---

## 5. Starter Code — Exact Foundation Files

Use these three files as the verified starting point for Phase 1 and Phase 4. Do not rewrite their ABI structs or core math unnecessarily.

### File 1: `Sources/CMultitouch/include/CMultitouch.h`
```c
#ifndef CMULTITOUCH_H
#define CMULTITOUCH_H

#include <CoreFoundation/CoreFoundation.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    float x;
    float y;
} MTPoint;

typedef struct {
    MTPoint position;
    MTPoint velocity;
} MTVector;

/*
 * Exact 96-byte C ABI layout for Apple's private MultitouchSupport.framework.
 * Keeping this in C guarantees alignment matches Apple's binary on arm64 & x86_64.
 */
typedef struct {
    int32_t frame;
    double timestamp;
    int32_t pathIndex;
    int32_t state;            // 1: notTracking, 2: startInRange, 3: hoverInRange, 4: touching, 5: breakTouch, 6: linger, 7: outOfRange
    int32_t fingerID;
    int32_t handID;
    MTVector normalizedVector; // x, y in [0.0, 1.0], origin at bottom-left
    float zTotal;              // Contact area / force proxy
    int32_t field9;
    float angle;
    float majorAxis;           // Use for palm rejection (e.g., > 18.0 mm-scale units)
    float minorAxis;
    MTVector absoluteVector;   // Physical mm coordinates
    int32_t field14;
    int32_t field15;
    float zDensity;
} MTTouch;

typedef void *MTDeviceRef;
typedef int (*MTContactCallbackFunction)(
    MTDeviceRef device,
    MTTouch *touches,
    int32_t numTouches,
    double timestamp,
    int32_t frame
);

#ifdef __cplusplus
}
#endif

#endif /* CMULTITOUCH_H */
```

Add `Sources/CMultitouch/CMultitouch.c`:
```c
#include "CMultitouch.h"
```

### File 2: `Sources/PadFlow/Input/MultitouchBridge.swift`
```swift
import AppKit
import CMultitouch
import Darwin
import Foundation

/// Immutable Swift snapshot of a single finger contact.
public struct TouchSample: Sendable, Hashable {
    public let id: Int32
    public let state: Int32
    public let x: Float            // 0.0 (left) ... 1.0 (right)
    public let y: Float            // 0.0 (bottom) ... 1.0 (top)
    public let vx: Float
    public let vy: Float
    public let majorAxis: Float    // Used for palm rejection
    public let minorAxis: Float
    public let size: Float         // zTotal

    /// True when the finger is physically making contact with the glass.
    public var isTouching: Bool { state == 4 }
}

public struct TouchFrame: Sendable {
    public let deviceID: UInt64
    public let timestamp: Double
    public let touches: [TouchSample]
}

/// Dynamically binds Apple's private MultitouchSupport.framework via dlopen,
/// attaches to all connected trackpads (built-in + Magic Trackpad),
/// and re-binds cleanly after sleep/wake.
public final class MultitouchBridge: @unchecked Sendable {
    public static let shared = MultitouchBridge()

    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias RegisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallbackFunction) -> Void
    private typealias UnregisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallbackFunction) -> Void
    private typealias DeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Void
    private typealias DeviceStopFn = @convention(c) (MTDeviceRef) -> Void
    private typealias GetDeviceIDFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias IsBuiltInFn = @convention(c) (MTDeviceRef) -> Bool

    private var handle: UnsafeMutableRawPointer?
    private var fnCreateList: CreateListFn?
    private var fnRegister: RegisterCallbackFn?
    private var fnUnregister: UnregisterCallbackFn?
    private var fnStart: DeviceStartFn?
    private var fnStop: DeviceStopFn?
    private var fnGetDeviceID: GetDeviceIDFn?
    private var fnIsBuiltIn: IsBuiltInFn?

    private let lock = NSLock()
    private var activeDevices: [MTDeviceRef] = []
    private var deviceIDMap: [UInt: UInt64] = [:]
    private var wakeObserver: NSObjectProtocol?
    private var onFrameHandler: ((TouchFrame) -> Void)?

    private init() {
        loadFramework()
    }

    deinit {
        stop()
        if let handle { dlclose(handle) }
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_LAZY) else {
            NSLog("[MultitouchBridge] Failed to dlopen MultitouchSupport.framework")
            return
        }
        handle = h

        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(h, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }

        fnCreateList = sym("MTDeviceCreateList", as: CreateListFn.self)
        fnRegister = sym("MTRegisterContactFrameCallback", as: RegisterCallbackFn.self)
        fnUnregister = sym("MTUnregisterContactFrameCallback", as: UnregisterCallbackFn.self)
        fnStart = sym("MTDeviceStart", as: DeviceStartFn.self)
        fnStop = sym("MTDeviceStop", as: DeviceStopFn.self)
        fnGetDeviceID = sym("MTDeviceGetDeviceID", as: GetDeviceIDFn.self)
        fnIsBuiltIn = sym("MTDeviceIsBuiltIn", as: IsBuiltInFn.self)
    }

    public func start(onFrame: @escaping (TouchFrame) -> Void) {
        lock.lock()
        onFrameHandler = onFrame
        lock.unlock()

        attachAllDevices()

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // Give macOS HID stack a short beat to re-enumerate trackpads after wake.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self?.restartDevices()
                }
            }
        }
    }

    public func stop() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        detachAllDevices()
        lock.lock()
        onFrameHandler = nil
        lock.unlock()
    }

    public func restartDevices() {
        detachAllDevices()
        attachAllDevices()
    }

    /// Returns currently attached hardware device IDs (pass to MTActuatorCreateFromDeviceID).
    public var connectedDeviceIDs: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return Array(deviceIDMap.values)
    }

    private func attachAllDevices() {
        guard let fnCreateList, let fnRegister, let fnStart else { return }
        guard let list = fnCreateList()?.takeRetainedValue() else { return }

        let count = CFArrayGetCount(list)
        lock.lock()
        defer { lock.unlock() }

        for i in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: rawPtr)
            var devID: UInt64 = 0
            _ = fnGetDeviceID?(device, &devID)

            // Store pointer key -> deviceID for fast lookup inside real-time C callback.
            deviceIDMap[UInt(bitPattern: device)] = devID
            activeDevices.append(device)

            fnRegister(device, mtContactCallback)
            fnStart(device, 0)
        }
    }

    private func detachAllDevices() {
        lock.lock()
        let devices = activeDevices
        activeDevices.removeAll()
        deviceIDMap.removeAll()
        lock.unlock()

        for device in devices {
            fnUnregister?(device, mtContactCallback)
            fnStop?(device)
        }
    }

    fileprivate func handleCallback(
        device: MTDeviceRef?,
        touches: UnsafeMutablePointer<MTTouch>?,
        numTouches: Int32,
        timestamp: Double
    ) {
        lock.lock()
        let handler = onFrameHandler
        let devID = device.flatMap { deviceIDMap[UInt(bitPattern: $0)] } ?? 0
        lock.unlock()

        guard let handler else { return }

        var samples: [TouchSample] = []
        if let touches, numTouches > 0 {
            samples.reserveCapacity(Int(numTouches))
            for i in 0..<Int(numTouches) {
                let t = touches[i]
                samples.append(TouchSample(
                    id: t.pathIndex,
                    state: t.state,
                    x: t.normalizedVector.position.x,
                    y: t.normalizedVector.position.y,
                    vx: t.normalizedVector.velocity.x,
                    vy: t.normalizedVector.velocity.y,
                    majorAxis: t.majorAxis,
                    minorAxis: t.minorAxis,
                    size: t.zTotal
                ))
            }
        }

        handler(TouchFrame(deviceID: devID, timestamp: timestamp, touches: samples))
    }
}

private let mtContactCallback: MTContactCallbackFunction = { device, touches, numTouches, timestamp, _ in
    MultitouchBridge.shared.handleCallback(
        device: device,
        touches: touches,
        numTouches: numTouches,
        timestamp: timestamp
    )
    return 0
}
```

### File 3: `Sources/PadFlow/Engine/UnistrokeRecognizer.swift`
```swift
import CoreGraphics
import Foundation

/// Pure Swift implementation of the $1 Unistroke Recognizer (Wobbrock, Wilson, & Li, 2007).
/// Supports multi-sample enrollment (e.g., 3 drawings per shape), collision checks,
/// and strict confidence thresholding so unknown strokes do nothing rather than guess.
public struct ShapeTemplate: Codable, Identifiable, Sendable {
    public let id: UUID
    public var name: String
    public var actionID: String
    /// Each entry is a normalized N-point resampled stroke (3+ samples recommended).
    public var normalizedSamples: [[CGPoint]]

    public init(id: UUID = UUID(), name: String, actionID: String, normalizedSamples: [[CGPoint]]) {
        self.id = id
        self.name = name
        self.actionID = actionID
        self.normalizedSamples = normalizedSamples
    }
}

public struct RecognitionMatch: Sendable {
    public let template: ShapeTemplate
    public let score: Double  // 0.0 ... 1.0
}

public struct UnistrokeRecognizer: Sendable {
    public static let sampleCount = 64
    public static let squareSize: Double = 250.0
    public static let angleRange: Double = 45.0 * .pi / 180.0
    public static let anglePrecision: Double = 2.0 * .pi / 180.0
    private static let phi: Double = 0.5 * (-1.0 + sqrt(5.0)) // Golden Ratio

    public var minimumScore: Double
    public var collisionThreshold: Double

    public init(minimumScore: Double = 0.80, collisionThreshold: Double = 0.85) {
        self.minimumScore = minimumScore
        self.collisionThreshold = collisionThreshold
    }

    // MARK: - Public API

    /// Normalizes a raw stroke (in trackpad 0...1 coordinates) for storage or matching.
    public func normalize(_ rawPoints: [CGPoint]) -> [CGPoint]? {
        guard rawPoints.count >= 6, pathLength(rawPoints) >= 0.05 else { return nil }
        var pts = resample(rawPoints, n: Self.sampleCount)
        let radians = indicativeAngle(pts)
        pts = rotateBy(pts, radians: -radians)
        pts = scaleTo(pts, size: Self.squareSize)
        pts = translateTo(pts, target: .zero)
        return pts
    }

    /// Recognizes a drawn stroke against all templates. Returns nil if below minimumScore.
    public func recognize(_ rawPoints: [CGPoint], templates: [ShapeTemplate]) -> RecognitionMatch? {
        guard let candidate = normalize(rawPoints), !templates.isEmpty else { return nil }

        let halfDiagonal = 0.5 * sqrt(Self.squareSize * Self.squareSize * 2.0)
        var bestDistance = Double.infinity
        var bestTemplate: ShapeTemplate?

        for template in templates {
            for sample in template.normalizedSamples {
                let d = distanceAtBestAngle(
                    candidate,
                    template: sample,
                    fromAngle: -Self.angleRange,
                    toAngle: Self.angleRange,
                    threshold: Self.anglePrecision
                )
                if d < bestDistance {
                    bestDistance = d
                    bestTemplate = template
                }
            }
        }

        guard let winner = bestTemplate else { return nil }
        let score = max(0.0, 1.0 - (bestDistance / halfDiagonal))
        return score >= minimumScore ? RecognitionMatch(template: winner, score: score) : nil
    }

    /// Checks whether a newly trained set of 3 raw strokes collides with an existing template.
    public func detectCollision(
        newRawSamples: [[CGPoint]],
        existingTemplates: [ShapeTemplate]
    ) -> RecognitionMatch? {
        for raw in newRawSamples {
            if let match = recognize(raw, templates: existingTemplates),
               match.score >= collisionThreshold {
                return match
            }
        }
        return nil
    }

    // MARK: - $1 Geometry Steps

    private func resample(_ points: [CGPoint], n: Int) -> [CGPoint] {
        let interval = pathLength(points) / Double(n - 1)
        var accumulated = 0.0
        var src = points
        var output = [src[0]]
        var i = 1

        while i < src.count {
            let d = distance(src[i - 1], src[i])
            if (accumulated + d) >= interval && d > 0 {
                let t = (interval - accumulated) / d
                let qx = src[i - 1].x + t * (src[i].x - src[i - 1].x)
                let qy = src[i - 1].y + t * (src[i].y - src[i - 1].y)
                let q = CGPoint(x: qx, y: qy)
                output.append(q)
                src.insert(q, at: i)
                accumulated = 0.0
            } else {
                accumulated += d
            }
            i += 1
        }

        while output.count < n {
            output.append(src.last!)
        }
        return output
    }

    private func indicativeAngle(_ points: [CGPoint]) -> Double {
        let c = centroid(points)
        return atan2(c.y - points[0].y, c.x - points[0].x)
    }

    private func rotateBy(_ points: [CGPoint], radians: Double) -> [CGPoint] {
        let c = centroid(points)
        let cosA = cos(radians)
        let sinA = sin(radians)
        return points.map { p in
            let dx = p.x - c.x
            let dy = p.y - c.y
            return CGPoint(
                x: dx * cosA - dy * sinA + c.x,
                y: dx * sinA + dy * cosA + c.y
            )
        }
    }

    private func scaleTo(_ points: [CGPoint], size: Double) -> [CGPoint] {
        let box = boundingBox(points)
        // Guard against 1D straight lines (e.g. swipe up/down/left/right) collapsing width or height to 0.
        let safeW = max(box.width, 1e-4)
        let safeH = max(box.height, 1e-4)
        return points.map { p in
            CGPoint(x: p.x * (size / safeW), y: p.y * (size / safeH))
        }
    }

    private func translateTo(_ points: [CGPoint], target: CGPoint) -> [CGPoint] {
        let c = centroid(points)
        return points.map { CGPoint(x: $0.x + target.x - c.x, y: $0.y + target.y - c.y) }
    }

    private func distanceAtBestAngle(
        _ points: [CGPoint],
        template: [CGPoint],
        fromAngle: Double,
        toAngle: Double,
        threshold: Double
    ) -> Double {
        var a = fromAngle
        var b = toAngle
        var x1 = Self.phi * a + (1.0 - Self.phi) * b
        var f1 = distanceAtAngle(points, template: template, radians: x1)
        var x2 = (1.0 - Self.phi) * a + Self.phi * b
        var f2 = distanceAtAngle(points, template: template, radians: x2)

        while abs(b - a) > threshold {
            if f1 < f2 {
                b = x2
                x2 = x1
                f2 = f1
                x1 = Self.phi * a + (1.0 - Self.phi) * b
                f1 = distanceAtAngle(points, template: template, radians: x1)
            } else {
                a = x1
                x1 = x2
                f1 = f2
                x2 = (1.0 - Self.phi) * a + Self.phi * b
                f2 = distanceAtAngle(points, template: template, radians: x2)
            }
        }
        return min(f1, f2)
    }

    private func distanceAtAngle(_ points: [CGPoint], template: [CGPoint], radians: Double) -> Double {
        let rotated = rotateBy(points, radians: radians)
        return pathDistance(rotated, template)
    }

    private func pathDistance(_ a: [CGPoint], _ b: [CGPoint]) -> Double {
        let count = min(a.count, b.count)
        guard count > 0 else { return .infinity }
        var total = 0.0
        for i in 0..<count {
            total += distance(a[i], b[i])
        }
        return total / Double(count)
    }

    private func pathLength(_ points: [CGPoint]) -> Double {
        guard points.count > 1 else { return 0 }
        var total = 0.0
        for i in 1..<points.count {
            total += distance(points[i - 1], points[i])
        }
        return total
    }

    private func centroid(_ points: [CGPoint]) -> CGPoint {
        var sx = 0.0, sy = 0.0
        for p in points { sx += p.x; sy += p.y }
        let n = Double(points.count)
        return CGPoint(x: sx / n, y: sy / n)
    }

    private func boundingBox(_ points: [CGPoint]) -> CGRect {
        var minX = Double.infinity, maxX = -Double.infinity
        var minY = Double.infinity, maxY = -Double.infinity
        for p in points {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }
        return CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY)
    }

    private func distance(_ a: CGPoint, _ b: CGPoint) -> Double {
        hypot(a.x - b.x, a.y - b.y)
    }
}
```

---

## 6. Build, Signing & macOS Permissions Checklist

### Persistent Local Code Signing (Prevents Accessibility Resets)
1. Open **Keychain Access → Certificate Assistant → Create a Certificate…**
2. Name: `PadFlow Local` | Certificate Type: **Code Signing**.
3. Sign every build with:
   ```bash
   codesign --force --deep --sign "PadFlow Local" --entitlements PadFlow.entitlements build/PadFlow.app
   ```

### Entitlements (`PadFlow.entitlements`)
Explicitly disable App Sandbox:
```xml
<key>com.apple.security.app-sandbox</key>
<false/>
```

### macOS Accessibility Permission Naming by Version
- **macOS 14 – 26:** System Settings → Privacy & Security → **Accessibility**
- **macOS 27.0 – 27.2:** System Settings → Privacy & Security → **Device Control and Data Access**
- **macOS 27.3+:** System Settings → Privacy & Security → **System & App Protection Override** (click `+`, select `PadFlow.app`, choose **Override System Protections**—not "Choose Apps")

---

## 7. Verified Open-Source Reference Repositories

Consult these repositories for proven macOS private-API patterns and SwiftPM dependencies:
- Edge sliders, palm rejection, `CoreAudio`, `DisplayServices`, `CoreBrightness`, `MTActuator` haptics, build script: https://github.com/CTAGRAM/ledge (MIT, Swift 5.9)
- Modern Swift 6 `MultitouchSupport.framework` wrapper (`AsyncStream`): https://github.com/Kyome22/OpenMultitouchSupport (MIT, Swift 6)
- Force Touch `MTActuator*` haptic actuation IDs: https://github.com/niw/HapticKey & https://gist.github.com/b120b460e854ec10cefeeb60784f5dbb (MIT)
- `$1 Unistroke Recognizer` reference in Swift: https://github.com/yoshiki/OneDollerGestureRecognizer (MIT)
- Low-latency `kCGHIDEventTap`, straightness filter for drawn strokes, sleep suspension: https://github.com/jorchford/tactile (Swift 6 + C)
- External monitor DDC/CI brightness on Apple Silicon (USB-C / DisplayPort): https://github.com/waydabber/AppleSiliconDDC, https://github.com/MonitorControl/MonitorControl & https://github.com/waydabber/m1ddc (MIT)
- Keyboard backlight (`CoreBrightness`): https://github.com/oschrenk/keyboard.swift & https://github.com/amol6262/Glow
- Shortcut recorder & Launch at Login SwiftPM packages: https://github.com/sindresorhus/KeyboardShortcuts & https://github.com/sindresorhus/LaunchAtLogin-Modern (MIT)

---

## 8. Phased Implementation Plan (Execute in Order)

1. **Phase 1 — Input & State Machine:** Wire `Package.swift`, `CMultitouch`, `MultitouchBridge`, `ModifierMonitor` (Right `⌘`), `EventTapInterceptor` (cursor freeze + 2-finger passthrough + timeout recovery), and a live coordinate debug popover showing `IDLE / ARMED / ACTIVE / PASSTHROUGH`. Verify cursor freezes cleanly on 1 finger and scrolling still works with 2 fingers via `swift build`.
2. **Phase 2 — Edge Sliders, External Brightness & Haptics:** Implement `AudioController`, `DisplayBrightness` (built-in `DisplayServices` + `AppleSiliconDDC` for external monitors), `KeyboardBacklight`, `HapticEngine` (`MTActuator` with `NSHapticFeedbackManager` fallback), and minimal `FloatingHUDPanel` pill.
3. **Phase 3 — Top Button Row & Per-App Layouts:** Add 1–8 configurable top buttons (custom width weights when ≤3), `ActionExecutor` (`CGEvent` shortcuts, `NX_SYSDEFINED` media keys, `/usr/bin/shortcuts`, URL/app/file launcher, text typing), `NSWorkspace` frontmost-app observer, `LayoutStore` (Codable JSON + import/export), and the 42 starter templates.
4. **Phase 4 — Draw Pad & Polish:** Connect `UnistrokeRecognizer` to the center zone, add the 3-sample `ShapeTrainerView` with collision warnings, draw live stroke trails in `FloatingHUDPanel`, add `PermissionManager` (macOS 14–27.3 guidance), `LaunchAtLogin`, unit tests (`UnistrokeRecognizerTests.swift`), and finalize `scripts/build-app.sh`.