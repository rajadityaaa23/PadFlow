import Foundation

enum SessionState: String { case idle = "IDLE", armed = "ARMED", active = "ACTIVE", passthrough = "PASSTHROUGH" }

/// Thread-safe: fed by the multitouch thread and the event tap.
final class SessionStateMachine: @unchecked Sendable {
    static let shared = SessionStateMachine()

    let tapDeadzone: Float = 0.015
    let palmMajorAxisThreshold: Float = 18.0

    struct Snapshot {
        var state = SessionState.idle
        var touches: [TouchSample] = []   // includes palms, for calibration
        var fingers = 0
    }

    private let lock = NSLock()
    private var snap = Snapshot()
    private var perDevice: [UInt64: [TouchSample]] = [:]
    private var start: (x: Float, y: Float, device: UInt64, id: Int32)?
    private var dragged = false
    private var reserved = false          // touch began in an edge or top zone
    private var reservedLift = Date.distantPast

    var snapshot: Snapshot { lock.withLock { snap } }

    func setTrigger(_ down: Bool) {
        lock.withLock {
            snap.state = down ? .armed : .idle
            start = nil; dragged = false; reserved = false
            reservedLift = .distantPast
            if down { evaluate() }
        }
    }

    func handle(_ frame: TouchFrame) {
        lock.withLock {
            perDevice[frame.deviceID] = frame.touches.filter(\.isTouching)
            snap.touches = perDevice.values.flatMap { $0 }
            snap.fingers = snap.touches.filter { $0.majorAxis <= palmMajorAxisThreshold }.count
            if snap.state != .idle { evaluate() }
        }
    }

    func reset() {
        lock.withLock { perDevice = [:]; snap = Snapshot(); start = nil }
    }

    /// Clicks pass for a stationary center touch, or in PASSTHROUGH.
    var allowsClick: Bool {
        lock.withLock {
            switch snap.state {
            case .idle, .passthrough: return true
            case .active: return !dragged && !reserved
            // Tap to Click arrives after the finger lifts.
            case .armed: return Date().timeIntervalSince(reservedLift) > 0.3
            }
        }
    }

    private func evaluate() {
        if snap.fingers >= 2 { snap.state = .passthrough; start = nil; return }
        if snap.fingers == 0 {
            if snap.state == .active, reserved { reservedLift = Date() }
            // Stay in PASSTHROUGH until every contact has lifted.
            snap.state = .armed; start = nil; dragged = false; reserved = false
            return
        }
        guard snap.state != .passthrough else { return }
        for (device, touches) in perDevice {
            guard let t = touches.first(where: { $0.majorAxis <= palmMajorAxisThreshold }) else { continue }
            if let s = start, s.device == device, s.id == t.id {
                if hypot(t.x - s.x, t.y - s.y) >= tapDeadzone { dragged = true }
            } else {
                start = (t.x, t.y, device, t.id)
                dragged = false
                reserved = t.x < 0.08 || t.x > 0.92 || t.y >= 0.84
                snap.state = .active
            }
        }
    }
}
