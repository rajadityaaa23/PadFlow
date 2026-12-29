import AppKit
import CoreGraphics
import Darwin
import os
import PadFlowCore

private let mediaLog = Logger(subsystem: "local.padflow", category: "MediaBar")

private final class KeyPostClock: @unchecked Sendable {
    private let lock = NSLock()
    private var recentKeyDownPostTimes: [Double] = []

    func record(at time: Double) {
        lock.withLock {
            recentKeyDownPostTimes.append(time)
            recentKeyDownPostTimes.removeAll { time - $0 > 0.6 }
        }
    }

    func recentPostAges(now: Double) -> [Double] {
        lock.withLock {
            recentKeyDownPostTimes.removeAll { now - $0 > 0.6 }
            return recentKeyDownPostTimes.map { max(0, now - $0) }
        }
    }
}

/// Posts isolated synthetic keyboard/media events and launches system actions.
/// - Uses `CGEventSource(stateID: .privateState)` + `.cgSessionEventTap` so physically
///   held modifiers NEVER leak into synthesized shortcuts or arrow keys.
/// - Every posted CGEvent carries `userDataMarker` so EventTapInterceptor passes it untouched.
enum SyntheticEvents {
    static let userDataMarker: Int64 = 0x5041_4446_4C4F_5701
    private static let keyPostClock = KeyPostClock()

    // NX_KEYTYPE_* constants from IOKit/hidsystem/ev_keymap.h
    private static let nxSoundUp = 0
    private static let nxSoundDown = 1
    private static let nxMute = 7
    private static let nxPlay = 16
    private static let nxNext = 17
    private static let nxPrevious = 18

    // Virtual key codes
    private static let kVK_ANSI_C: CGKeyCode = 0x08
    private static let kVK_ANSI_V: CGKeyCode = 0x09
    private static let kVK_ANSI_Z: CGKeyCode = 0x06
    private static let kVK_ANSI_Q: CGKeyCode = 0x0C
    private static let kVK_ANSI_4: CGKeyCode = 0x15
    private static let kVK_Space: CGKeyCode = 0x31
    private static let kVK_F11: CGKeyCode = 0x67
    private static let kVK_LeftArrow: CGKeyCode = 0x7B
    private static let kVK_RightArrow: CGKeyCode = 0x7C

    private typealias CoreDockSendNotificationFn = @convention(c) (CFString, UnsafeMutableRawPointer?) -> Void

    /// Dynamically resolved CoreDockSendNotification from ApplicationServices.framework.
    private static let coreDockNotify: CoreDockSendNotificationFn? = {
        let paths = [
            "/System/Library/Frameworks/ApplicationServices.framework/ApplicationServices",
            "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/HIServices.framework/HIServices"
        ]
        for path in paths {
            guard let handle = dlopen(path, RTLD_LAZY),
                  let sym = dlsym(handle, "CoreDockSendNotification") else {
                continue
            }
            return unsafeBitCast(sym, to: CoreDockSendNotificationFn.self)
        }
        return nil
    }()

    static var hasCoreDockNotification: Bool { coreDockNotify != nil }

    static func isSynthetic(_ event: CGEvent) -> Bool {
        event.getIntegerValueField(.eventSourceUserData) == userDataMarker
    }

    /// Reads HID elapsed seconds since the last keyDown without adding keyDown to the event tap
    /// and without letting PadFlow's own synthetic keyDown events suppress the next edge touch.
    static func secondsSinceRealKeyDown(now: Double? = nil) -> Double {
        let raw = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: .keyDown)
        let readTime = now ?? ProcessInfo.processInfo.systemUptime
        let ages = keyPostClock.recentPostAges(now: readTime)
        return TypingSuppression.effectiveSecondsSinceRealKeyDown(
            rawSinceKey: raw,
            recentSyntheticKeyAges: ages
        )
    }

    static func postKey(_ keyCode: CGKeyCode, flags: CGEventFlags = []) {
        guard let source = CGEventSource(stateID: .privateState),
              let down = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: false) else {
            mediaLog.error("[d] key-post-failed keyCode=0x\(String(keyCode, radix: 16), privacy: .public)")
            return
        }
        // Explicitly set flags on an isolated private source so no modifier leaks.
        down.flags = flags
        up.flags = flags
        down.setIntegerValueField(.eventSourceUserData, value: userDataMarker)
        up.setIntegerValueField(.eventSourceUserData, value: userDataMarker)
        let tBefore = ProcessInfo.processInfo.systemUptime
        down.post(tap: .cgSessionEventTap)
        let tAfter = ProcessInfo.processInfo.systemUptime
        keyPostClock.record(at: 0.5 * (tBefore + tAfter))
        up.post(tap: .cgSessionEventTap)
        mediaLog.info("[d] key-posted keyCode=0x\(String(keyCode, radix: 16), privacy: .public) flags=0x\(String(flags.rawValue, radix: 16), privacy: .public) tap=cgSessionEventTap marker=0x\(String(Self.userDataMarker, radix: 16), privacy: .public)")
    }

    private static func postMediaKey(_ key: Int) {
        for isDown in [true, false] {
            let flagsRaw: UInt = isDown ? 0x0A00 : 0x0B00
            let data1 = Int((key << 16) | ((isDown ? 0x0A : 0x0B) << 8))
            guard let nsEvent = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: flagsRaw),
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            ), let cgEvent = nsEvent.cgEvent else {
                mediaLog.error("[d] media-key-failed nxKey=\(key) isDown=\(isDown)")
                continue
            }
            cgEvent.flags = []
            cgEvent.setIntegerValueField(.eventSourceUserData, value: userDataMarker)
            cgEvent.post(tap: .cgSessionEventTap)
            mediaLog.info("[d] media-key-posted nxKey=\(key) phase=\(isDown ? "down" : "up", privacy: .public) subtype=8 data1=0x\(String(data1, radix: 16), privacy: .public) cgFlags=0x\(String(cgEvent.flags.rawValue, radix: 16), privacy: .public) tap=cgSessionEventTap")
        }
    }

    // MARK: - Top Row & Built-In Actions

    @MainActor
    static func openNotes() {
        let notesBundleID = "com.apple.Notes"
        if let running = NSRunningApplication.runningApplications(withBundleIdentifier: notesBundleID).first {
            if running.isHidden { running.unhide() }
            running.activate()
        }
        let url = URL(fileURLWithPath: "/System/Applications/Notes.app")
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in }
    }

    static func screenshotInteractive() {
        postKey(kVK_ANSI_4, flags: [.maskShift, .maskCommand])
    }

    static func showDesktop() {
        if let notify = coreDockNotify {
            notify("com.apple.showdesktop.awake" as CFString, nil)
        } else {
            // Fallback only when CoreDockSendNotification is unavailable.
            postKey(kVK_F11, flags: [.maskSecondaryFn])
        }
    }

    static func missionControl() {
        if let notify = coreDockNotify {
            notify("com.apple.expose.awake" as CFString, nil)
        }
    }

    static func lockScreen() {
        postKey(kVK_ANSI_Q, flags: [.maskControl, .maskCommand])
    }

    static func copy() { postKey(kVK_ANSI_C, flags: [.maskCommand]) }
    static func paste() { postKey(kVK_ANSI_V, flags: [.maskCommand]) }
    static func undo() { postKey(kVK_ANSI_Z, flags: [.maskCommand]) }
    static func spotlight() { postKey(kVK_Space, flags: [.maskCommand]) }

    static func playPause() { postMediaKey(nxPlay) }
    static func nextTrack() { postMediaKey(nxNext) }
    static func previousTrack() { postMediaKey(nxPrevious) }
    static func soundUp() { postMediaKey(nxSoundUp) }
    static func soundDown() { postMediaKey(nxSoundDown) }
    static func muteToggleKey() { postMediaKey(nxMute) }

    static func seekLeft() { postKey(kVK_LeftArrow, flags: []) }
    static func seekRight() { postKey(kVK_RightArrow, flags: []) }
}
