import CoreGraphics
import Foundation
import os
import PadFlowCore

private let mediaLog = Logger(subsystem: "local.padflow", category: "MediaBar")

/// Snapshot dispatched from `RouterOwner` (MT thread) onto `@MainActor` `ZoneRouter`.
struct RouterDispatch: Sendable {
    let generation: UInt64
    let intents: [Intent]
    let trackingZone: Zone?
    let trackingX0: Float
    let trackingClaimed: Bool
    let activeDeviceID: UInt64
    let releasedClaim: Bool
    let bottomMode: BottomEdgeMode
    let tapFromPhysicalClick: Bool
}

/// Single-lock owner of the pure `Router`.
/// Merges non-palm state 3/4 contacts across all connected multitouch devices,
/// feeds every frame (including empty frames) to `Router`, handles typing suppression,
/// touch-start pointer anchor capture, and left-click/Tap-to-Click swallow coordination.
final class RouterOwner: @unchecked Sendable {
    static let shared = RouterOwner()

    static let defaultPalmMajorAxisThreshold: Float = 18.0

    struct Snapshot: Sendable {
        var phaseLabel = "IDLE"
        var touches: [TouchSample] = []   // includes palms, for calibration readout only
        var fingers = 0
        // Scalar majorAxis calibration stats (memory only, no coordinates).
        var lastMajorAxis: Float?
        var sessionMinMajorAxis: Float?
        var sessionMaxMajorAxis: Float?
    }

    private struct DeviceTouchID: Hashable {
        let deviceID: UInt64
        let id: Int32
    }

    // All mutable state below is guarded strictly by `lock`.
    private let lock = NSLock()
    private var router = Router()
    private var enabled = false
    private var generation: UInt64 = 0
    private var bottomMode: BottomEdgeMode = .seekArrows
    private var perDevice: [UInt64: [TouchSample]] = [:]
    private var deviceForKey: [UInt64: UInt64] = [:]
    private var contactKeys: [DeviceTouchID: UInt64] = [:]
    private var nextContactKey: UInt64 = 1
    private var pendingClick = false
    private var lastEdgeTapTime: Double = -.infinity
    private var anchor: CGPoint?
    private var anchorKey: UInt64?
    private var palmMajorAxisThreshold: Float = defaultPalmMajorAxisThreshold
    private var snap = Snapshot()
    private var loggedBottomDrops: [UInt64: [Int32: String]] = [:]
    private var prevPhaseWasPassthrough = false
    private var prevTrackingKey: UInt64?
    private var prevTrackingZone: Zone?
    private var prevTrackFired = false
    private var prevClaimed = false

    private init() {}

    func isCurrentGeneration(_ candidate: UInt64) -> Bool {
        lock.withLock { enabled && generation == candidate }
    }

    var snapshot: Snapshot {
        lock.withLock { snap }
    }

    var pointerClaimed: Bool {
        lock.withLock { enabled && router.pointerClaimed }
    }

    var currentAnchor: CGPoint? {
        lock.withLock { anchor }
    }

    /// Returns the touch-start pointer anchor for the active claim, falling back to `fallback`
    /// if the MT thread hasn't finished querying the starting cursor location yet.
    func claimAnchor(fallback: CGPoint) -> CGPoint {
        lock.withLock {
            if let anchor { return anchor }
            anchor = fallback
            return fallback
        }
    }

    func configure(
        side: Float? = nil,
        top: Float? = nil,
        bottom: Float? = nil,
        bottomMode: BottomEdgeMode? = nil,
        sliderSensitivity: Float? = nil,
        palmMajorAxisThreshold: Float? = nil
    ) {
        lock.withLock {
            if let side { router.side = max(0.04, min(0.16, side)) }
            if let top { router.top = max(0.08, min(0.24, top)) }
            if let bottom { router.bottom = max(0.08, min(0.22, bottom)) }
            if let bottomMode {
                self.bottomMode = bottomMode
                router.bottomEmitsSteps = (bottomMode == .seekArrows)
            }
            if let sliderSensitivity {
                let s = max(0.5, min(2.5, sliderSensitivity))
                router.step = 0.06 / s
                router.bottomStep = 0.055 / s
            }
            if let palmMajorAxisThreshold {
                let clamped = max(1.0, min(60.0, palmMajorAxisThreshold))
                self.palmMajorAxisThreshold = clamped
                snap.fingers = snap.touches.filter { $0.majorAxis <= clamped }.count
            }
            updatePhaseLabelLocked()
        }
    }

    func setEnabled(_ isEnabled: Bool) {
        let shouldResetUI = lock.withLock { () -> Bool in
            enabled = isEnabled
            if !isEnabled {
                resetLocked(clearTapHistory: true)
                snap.phaseLabel = "OFF"
                return true
            }
            resetLocked(clearTapHistory: true)
            snap.phaseLabel = "IDLE"
            return false
        }
        if shouldResetUI {
            DispatchQueue.main.async {
                ZoneRouter.shared.reset()
            }
        }
    }

    func resetCalibrationStats() {
        lock.withLock {
            snap.lastMajorAxis = nil
            snap.sessionMinMajorAxis = nil
            snap.sessionMaxMajorAxis = nil
        }
    }

    /// Resets transient touch/device state (e.g., on sleep/wake or Magic Trackpad hot-plug).
    func reset() {
        lock.withLock {
            resetLocked(clearTapHistory: false)
            snap.phaseLabel = enabled ? "IDLE" : "OFF"
        }
        DispatchQueue.main.async {
            ZoneRouter.shared.reset()
        }
    }

    /// Consulted by `EventTapInterceptor` on `.leftMouseDown`.
    /// Swallows if the current touch began in an edge zone, or an edge tap fired `< 0.3 s` ago.
    /// For `.top` / `.bottom`, records `pendingClick` so lifting fires the action exactly once.
    func shouldSwallowLeftMouseDown(now: Double = ProcessInfo.processInfo.systemUptime) -> Bool {
        lock.withLock {
            guard enabled else { return false }
            if case let .tracking(t) = router.phase {
                if t.zone == .top || t.zone == .bottom {
                    pendingClick = true
                }
                return true
            }
            return (now - lastEdgeTapTime) < 0.3
        }
    }

    func handle(_ frame: TouchFrame) {
        let hasActiveContact = frame.touches.contains { $0.state == 3 || $0.state == 4 }
        // Read HID elapsed keyDown time outside the lock, and only when a contact is present.
        let sinceKey = hasActiveContact ? SyntheticEvents.secondsSinceRealKeyDown() : .infinity
        let now = ProcessInfo.processInfo.systemUptime

        var diagLogs: [String] = []
        var needAnchorForKey: UInt64?
        var dispatch: RouterDispatch?

        lock.withLock {
            guard enabled else { return }

            let active = frame.touches.filter { $0.state == 3 || $0.state == 4 }
            if active.isEmpty {
                perDevice.removeValue(forKey: frame.deviceID)
            } else {
                perDevice[frame.deviceID] = active
            }

            // Prune per-device drop log entries for lifted contacts.
            let activeIDs = Set(active.map(\.id))
            if var devDrops = loggedBottomDrops[frame.deviceID] {
                devDrops = devDrops.filter { activeIDs.contains($0.key) }
                if devDrops.isEmpty {
                    loggedBottomDrops.removeValue(forKey: frame.deviceID)
                } else {
                    loggedBottomDrops[frame.deviceID] = devDrops
                }
            }

            // Merge non-palm state 3/4 contacts across all devices in deterministic order.
            var indexedTouches: [(deviceID: UInt64, sample: TouchSample)] = []
            var liveKeys: Set<DeviceTouchID> = []
            var merged: [Contact] = []
            var palmContacts: [(id: Int32, x: Float, y: Float)] = []

            for (devID, samples) in perDevice {
                for sample in samples {
                    indexedTouches.append((deviceID: devID, sample: sample))
                    if devID == frame.deviceID {
                        snap.lastMajorAxis = sample.majorAxis
                        snap.sessionMinMajorAxis = snap.sessionMinMajorAxis.map { min($0, sample.majorAxis) } ?? sample.majorAxis
                        snap.sessionMaxMajorAxis = snap.sessionMaxMajorAxis.map { max($0, sample.majorAxis) } ?? sample.majorAxis
                    }
                    if sample.majorAxis <= palmMajorAxisThreshold {
                        let dKey = DeviceTouchID(deviceID: devID, id: sample.id)
                        liveKeys.insert(dKey)
                        let key: UInt64
                        if let existing = contactKeys[dKey] {
                            key = existing
                        } else {
                            key = nextContactKey
                            nextContactKey &+= 1
                            contactKeys[dKey] = key
                        }
                        deviceForKey[key] = devID
                        merged.append(Contact(key: key, x: sample.x, y: sample.y))
                    } else if devID == frame.deviceID, sample.y <= router.bottom {
                        palmContacts.append((sample.id, sample.x, sample.y))
                    }
                }
            }

            indexedTouches.sort {
                if $0.deviceID != $1.deviceID { return $0.deviceID < $1.deviceID }
                return $0.sample.id < $1.sample.id
            }

            // Remove lifted contacts from key tables to bound memory.
            contactKeys = contactKeys.filter { liveKeys.contains($0.key) }
            let liveKeyValues = Set(contactKeys.values)
            deviceForKey = deviceForKey.filter { liveKeyValues.contains($0.key) }
            merged.sort { $0.key < $1.key }

            snap.touches = indexedTouches.map(\.sample)
            snap.fingers = merged.count

            let wasIdle = (router.phase == .idle)
            let wasTracking = (prevTrackingKey != nil)
            let wasTrackingBottom = (prevTrackingZone == .bottom)
            let wasTrackFired = prevTrackFired
            let wasClaimed = prevClaimed
            let wasPassthrough = prevPhaseWasPassthrough

            let clickedToPass = merged.isEmpty ? pendingClick : false
            if merged.isEmpty {
                pendingClick = false
            }

            let rawIntents = router.update(merged, now: now, sinceKey: sinceKey, clicked: clickedToPass)

            let currentTrack = router.activeTrack
            let isPassthrough = (router.phase == .passthrough)
            let isClaimed = router.pointerClaimed

            if currentTrack == nil {
                pendingClick = false
            }

            if rawIntents.contains(where: { if case .tap = $0 { return true }; return false }) {
                lastEdgeTapTime = now
            }

            // Capture pointer anchor when entering tracking on an edge zone.
            if wasIdle, let t = currentTrack {
                anchor = nil
                anchorKey = t.key
                needAnchorForKey = t.key
                if t.zone == .bottom {
                    let side = t.x0 < 0.5 ? "left" : "right"
                    diagLogs.append("[a] bottom-zone-enter mode=\(bottomMode.rawValue) side=\(side)")
                    if t.x0 <= router.side || t.x0 >= (1.0 - router.side) {
                        diagLogs.append("[a] bottom-corner-precedence capturedBy=bottom")
                    }
                }
            }

            // Typing suppression diagnostic (no raw coordinates).
            if wasIdle, router.phase == .ignored, merged.count == 1,
               let f = merged.first, let z = router.zone(f.x, f.y),
               sinceKey < TypingSuppression.thresholdSeconds,
               z == .bottom,
               let sample = active.first(where: { contactKeys[DeviceTouchID(deviceID: frame.deviceID, id: $0.id)] == f.key }) {
                recordBottomDropLocked(
                    deviceID: frame.deviceID,
                    touchID: sample.id,
                    x: f.x,
                    reason: "typingSuppression",
                    diagLogs: &diagLogs
                )
            }

            // Palm and passthrough diagnostics for bottom touches (no raw coordinates).
            for palm in palmContacts {
                recordBottomDropLocked(
                    deviceID: frame.deviceID,
                    touchID: palm.id,
                    x: palm.x,
                    reason: "palmThreshold",
                    diagLogs: &diagLogs
                )
            }
            if isPassthrough {
                for sample in active where sample.y <= router.bottom && sample.majorAxis <= palmMajorAxisThreshold {
                    recordBottomDropLocked(
                        deviceID: frame.deviceID,
                        touchID: sample.id,
                        x: sample.x,
                        reason: "passthrough",
                        diagLogs: &diagLogs
                    )
                }
            }

            if wasTrackingBottom && currentTrack == nil && !wasTrackFired {
                let didFire = rawIntents.contains {
                    switch $0 {
                    case .tap, .swipe, .step: return true
                    default: return false
                    }
                }
                if !didFire {
                    diagLogs.append("[b] bottom-cancelled-before-fire mode=\(bottomMode.rawValue) passthrough=\(isPassthrough)")
                }
            }

            let releasedClaim = wasClaimed && !isClaimed
            if currentTrack == nil || (currentTrack?.key != anchorKey) {
                anchor = nil
                anchorKey = nil
            }

            // Suppress duplicate `.cancel` messages while fingers remain in passthrough.
            let filteredIntents: [Intent]
            if isPassthrough && wasPassthrough && !wasTracking && !wasClaimed {
                filteredIntents = rawIntents.filter { $0 != .cancel }
            } else {
                filteredIntents = rawIntents
            }

            let newKey = currentTrack?.key
            let newZone = currentTrack?.zone
            let trackingChanged = (newKey != prevTrackingKey) || (newZone != prevTrackingZone) || (isClaimed != prevClaimed)
            let activeDevID = currentTrack.flatMap { deviceForKey[$0.key] } ?? frame.deviceID

            prevTrackingKey = newKey
            prevTrackingZone = newZone
            prevTrackFired = currentTrack?.fired ?? false
            prevClaimed = isClaimed
            prevPhaseWasPassthrough = isPassthrough
            updatePhaseLabelLocked()

            if !filteredIntents.isEmpty || releasedClaim || trackingChanged {
                dispatch = RouterDispatch(
                    generation: generation,
                    intents: filteredIntents,
                    trackingZone: newZone,
                    trackingX0: currentTrack?.x0 ?? 0,
                    trackingClaimed: isClaimed,
                    activeDeviceID: activeDevID,
                    releasedClaim: releasedClaim,
                    bottomMode: bottomMode,
                    tapFromPhysicalClick: clickedToPass
                )
            }
        }

        // Capture touch-start pointer position outside the lock.
        if let key = needAnchorForKey, let loc = CGEvent(source: nil)?.location {
            lock.withLock {
                if case let .tracking(cur) = router.phase, cur.key == key, anchor == nil {
                    anchor = loc
                    anchorKey = key
                }
            }
        }

        for msg in diagLogs {
            mediaLog.info("\(msg, privacy: .public)")
        }

        if let dispatch {
            DispatchQueue.main.async {
                guard RouterOwner.shared.isCurrentGeneration(dispatch.generation) else { return }
                if dispatch.releasedClaim {
                    EventTapInterceptor.shared.restoreCursorAssociation()
                }
                if dispatch.intents.contains(.claim) {
                    EventTapInterceptor.shared.warpToAnchorIfClaimed()
                }
                ZoneRouter.shared.handle(dispatch)
            }
        }
    }

    private func resetLocked(clearTapHistory: Bool) {
        generation &+= 1
        perDevice = [:]
        deviceForKey = [:]
        contactKeys = [:]
        loggedBottomDrops = [:]
        pendingClick = false
        anchor = nil
        anchorKey = nil
        if clearTapHistory {
            lastEdgeTapTime = -.infinity
        }
        router.phase = .idle
        prevPhaseWasPassthrough = false
        prevTrackingKey = nil
        prevTrackingZone = nil
        prevTrackFired = false
        prevClaimed = false
        snap.touches = []
        snap.fingers = 0
    }

    private func updatePhaseLabelLocked() {
        guard enabled else {
            snap.phaseLabel = "OFF"
            return
        }
        switch router.phase {
        case .idle:
            snap.phaseLabel = "IDLE"
        case .ignored:
            snap.phaseLabel = "IGNORED"
        case .passthrough:
            snap.phaseLabel = "PASSTHROUGH"
        case let .tracking(t):
            snap.phaseLabel = t.claimed ? "CLAIMED (\(t.zone))" : "TRACKING (\(t.zone))"
        }
    }

    private func recordBottomDropLocked(
        deviceID: UInt64,
        touchID: Int32,
        x: Float,
        reason: String,
        diagLogs: inout [String]
    ) {
        guard loggedBottomDrops[deviceID]?[touchID] != reason else { return }
        loggedBottomDrops[deviceID, default: [:]][touchID] = reason
        let region: String
        if x <= router.side {
            region = "bottomLeftCorner"
        } else if x >= (1.0 - router.side) {
            region = "bottomRightCorner"
        } else {
            region = "bottomCenter"
        }
        diagLogs.append("[a-router] touch-dropped region=\(region) reason=\(reason)")
    }
}
