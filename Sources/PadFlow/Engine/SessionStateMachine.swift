import Foundation

enum SessionState: String, Sendable { case idle = "IDLE", armed = "ARMED", active = "ACTIVE", passthrough = "PASSTHROUGH" }

/// Thread-safe: fed by the multitouch thread and the event tap.
/// `lock` protects all mutable state (`snap`, `perDevice`, `start`, `dragged`,
/// `reserved`, `reservedLift`, `triggerDown`, `_tapDeadzone`, `_palmMajorAxisThreshold`).
final class SessionStateMachine: @unchecked Sendable {
    static let shared = SessionStateMachine()

    static let defaultTapDeadzone: Float = 0.015
    static let defaultPalmMajorAxisThreshold: Float = 18.0
    static let tapDeadzoneKey = "tapDeadzone"
    static let palmMajorAxisThresholdKey = "palmMajorAxisThreshold"

    struct Snapshot: Sendable {
        var state = SessionState.idle
        var touches: [TouchSample] = []   // includes palms, for calibration
        var fingers = 0
        // Scalar majorAxis calibration stats (memory only, no coordinates).
        var lastMajorAxis: Float?
        var sessionMinMajorAxis: Float?
        var sessionMaxMajorAxis: Float?
    }

    private let lock = NSLock()
    private var snap = Snapshot()
    private var perDevice: [UInt64: [TouchSample]] = [:]
    private var start: (x: Float, y: Float, device: UInt64, id: Int32)?
    private var dragged = false
    private var reserved = false          // touch began in an edge or top zone
    private var reservedLift: CFAbsoluteTime = -.infinity
    private var triggerDown = false
    private var _tapDeadzone: Float
    private var _palmMajorAxisThreshold: Float
    private var _bottomEdgeHeight: Float = PadZones.defaultBottomEdgeHeight

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.tapDeadzoneKey) != nil {
            let stored = defaults.float(forKey: Self.tapDeadzoneKey)
            _tapDeadzone = stored > 0 ? stored : Self.defaultTapDeadzone
        } else {
            _tapDeadzone = Self.defaultTapDeadzone
        }
        if defaults.object(forKey: Self.palmMajorAxisThresholdKey) != nil {
            let stored = defaults.float(forKey: Self.palmMajorAxisThresholdKey)
            _palmMajorAxisThreshold = stored > 0 ? stored : Self.defaultPalmMajorAxisThreshold
        } else {
            _palmMajorAxisThreshold = Self.defaultPalmMajorAxisThreshold
        }
    }

    var tapDeadzone: Float {
        get { lock.withLock { _tapDeadzone } }
        set {
            let clamped = max(0.001, min(0.1, newValue))
            lock.withLock { _tapDeadzone = clamped }
            UserDefaults.standard.set(clamped, forKey: Self.tapDeadzoneKey)
        }
    }

    var palmMajorAxisThreshold: Float {
        get { lock.withLock { _palmMajorAxisThreshold } }
        set {
            let clamped = max(1.0, min(60.0, newValue))
            lock.withLock {
                _palmMajorAxisThreshold = clamped
                snap.fingers = snap.touches.filter { $0.majorAxis <= clamped }.count
                if snap.state != .idle { evaluate() }
            }
            UserDefaults.standard.set(clamped, forKey: Self.palmMajorAxisThresholdKey)
        }
    }

    var bottomEdgeHeight: Float {
        get { lock.withLock { _bottomEdgeHeight } }
        set {
            let clamped = max(0.08, min(0.22, newValue))
            lock.withLock { _bottomEdgeHeight = clamped }
        }
    }

    var snapshot: Snapshot { lock.withLock { snap } }

    func resetCalibrationStats() {
        lock.withLock {
            snap.lastMajorAxis = nil
            snap.sessionMinMajorAxis = nil
            snap.sessionMaxMajorAxis = nil
        }
    }

    func setTrigger(_ down: Bool) {
        let shouldCancel = lock.withLock { () -> Bool in
            triggerDown = down
            snap.state = down ? .armed : .idle
            start = nil; dragged = false; reserved = false
            reservedLift = -.infinity
            if down { evaluate() }
            return !down
        }
        if shouldCancel {
            emit(TouchControlEvent(kind: .cancelled))
        }
    }

    func handle(_ frame: TouchFrame) {
        var events: [TouchControlEvent] = []
        var enteredPassthrough: Bool?

        lock.withLock {
            let active = frame.touches.filter(\.isTouching)
            perDevice[frame.deviceID] = active
            let all = perDevice.values.flatMap { $0 }
            snap.touches = all
            snap.fingers = all.filter { $0.majorAxis <= _palmMajorAxisThreshold }.count
            for t in active {
                snap.lastMajorAxis = t.majorAxis
                snap.sessionMinMajorAxis = snap.sessionMinMajorAxis.map { min($0, t.majorAxis) } ?? t.majorAxis
                snap.sessionMaxMajorAxis = snap.sessionMaxMajorAxis.map { max($0, t.majorAxis) } ?? t.majorAxis
            }
            if snap.state != .idle {
                let prevState = snap.state
                let result = evaluate()
                events = result.events
                if prevState != .passthrough && snap.state == .passthrough {
                    enteredPassthrough = true
                } else if prevState == .passthrough && snap.state != .passthrough {
                    enteredPassthrough = false
                }
            }
        }

        if let pt = enteredPassthrough {
            Task { @MainActor in
                ZoneRouter.shared.setPassthrough(pt)
            }
        }
        for ev in events {
            emit(ev)
        }
    }

    /// Resets transient device/touch state while preserving the held trigger state
    /// (unless an explicit resynced trigger value is provided).
    func reset(triggerHeld: Bool? = nil) {
        lock.withLock {
            if let triggerHeld { triggerDown = triggerHeld }
            perDevice = [:]
            snap.state = triggerDown ? .armed : .idle
            snap.touches = []
            snap.fingers = 0
            start = nil
            dragged = false
            reserved = false
            reservedLift = -.infinity
        }
        emit(TouchControlEvent(kind: .cancelled))
    }

    /// Clicks pass for a stationary center touch, or in PASSTHROUGH.
    var allowsClick: Bool {
        lock.withLock {
            switch snap.state {
            case .idle, .passthrough: return true
            case .active: return !dragged && !reserved
            // Tap to Click arrives after the finger lifts.
            case .armed: return (CFAbsoluteTimeGetCurrent() - reservedLift) > 0.3
            }
        }
    }

    @discardableResult
    private func evaluate() -> (events: [TouchControlEvent], Void) {
        if snap.fingers >= 2 {
            let wasActive = snap.state == .active
            snap.state = .passthrough
            start = nil
            return (wasActive ? [TouchControlEvent(kind: .cancelled)] : [], ())
        }
        if snap.fingers == 0 {
            let wasActive = snap.state == .active
            if wasActive, reserved { reservedLift = CFAbsoluteTimeGetCurrent() }
            // Stay in PASSTHROUGH until every contact has lifted.
            snap.state = .armed; start = nil; dragged = false; reserved = false
            return (wasActive ? [TouchControlEvent(kind: .ended)] : [], ())
        }
        guard snap.state != .passthrough else { return ([], ()) }
        var out: [TouchControlEvent] = []
        for (device, touches) in perDevice {
            guard let t = touches.first(where: { $0.majorAxis <= _palmMajorAxisThreshold }) else { continue }
            if let s = start, s.device == device, s.id == t.id {
                if hypot(t.x - s.x, t.y - s.y) >= _tapDeadzone { dragged = true }
                out.append(TouchControlEvent(kind: .moved(deviceID: device, id: t.id, x: t.x, y: t.y)))
            } else {
                start = (t.x, t.y, device, t.id)
                dragged = false
                reserved = PadZones.isReserved(x: t.x, y: t.y, bottomEdgeHeight: _bottomEdgeHeight)
                snap.state = .active
                out.append(TouchControlEvent(kind: .began(deviceID: device, id: t.id, x: t.x, y: t.y)))
            }
            break
        }
        return (out, ())
    }

    private func emit(_ event: TouchControlEvent) {
        DispatchQueue.main.async {
            ZoneRouter.shared.handle(event)
        }
    }
}
