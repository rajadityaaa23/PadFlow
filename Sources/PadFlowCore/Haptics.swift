/// A single Force Touch trackpad actuation pulse (`actuationID` in `3...6`).
public struct HapticPulse: Equatable, Sendable {
    /// MultitouchSupport actuation ID (`3` weak, `4` medium, `6` strong).
    public let actuationID: Int32
    /// Delay from the start of the pattern in milliseconds (`0` fires immediately).
    public let delayMs: Int

    public init(actuationID: Int32, delayMs: Int = 0) {
        self.actuationID = max(3, min(6, actuationID))
        self.delayMs = max(0, delayMs)
    }
}

/// Ordered sequence of trackpad actuation pulses for a single gesture feedback event.
public struct HapticPattern: Equatable, Sendable {
    public let pulses: [HapticPulse]

    public init(pulses: [HapticPulse]) {
        self.pulses = pulses
    }

    public var isEmpty: Bool { pulses.isEmpty }
}

/// Pure haptic feedback policy mapping PadFlow gestures and live actuator state
/// to trackpad actuation patterns.
public enum HapticFeedbackPolicy {
    /// Fixed high intensity (single crisp strong actuation, not harsh/buzzy) for top buttons.
    public static let button = HapticPattern(pulses: [
        HapticPulse(actuationID: 6, delayMs: 0)
    ])

    /// Instant high-frequency burst when a horizontal bottom swipe arms Next/Prev.
    public static let swipeArmed = HapticPattern(pulses: [
        HapticPulse(actuationID: 3, delayMs: 0),
        HapticPulse(actuationID: 4, delayMs: 15),
        HapticPulse(actuationID: 6, delayMs: 30),
        HapticPulse(actuationID: 4, delayMs: 45)
    ])

    /// Crisp strong confirmation pulse when an armed swipe commits on lift.
    public static let swipeCommit = HapticPattern(pulses: [
        HapticPulse(actuationID: 6, delayMs: 0)
    ])

    /// Maps normalized brightness/volume level (`0...1`) to monotonically ordered
    /// discrete actuation IDs (`3` weak -> `4` medium -> `6` strong).
    /// Avoids ID `5` because community `tpad_act_plist` references disagree on `4` vs `5` ordering.
    public static func sliderActuationID(forNormalizedLevel level: Float) -> Int32 {
        let clamped = max(0.0, min(1.0, level.isFinite ? level : 0.0))
        if clamped < 0.34 { return 3 }
        if clamped < 0.67 { return 4 }
        return 6
    }

    /// Computes slider haptic feedback only when brightness or volume actually changes.
    /// - When leveling up, vibration intensity increases with the new level (`3 -> 4 -> 6`).
    /// - When leveling down, vibration intensity decreases with the new level (`6 -> 4 -> 3`).
    /// - When unchanged (`!didChange` or `deltaSteps == 0`), returns `nil`.
    /// - When the hardware does not report a scalar level, falls back to step direction (`4` up, `3` down).
    public static func slider(
        level: Float?,
        deltaSteps: Int,
        didChange: Bool
    ) -> HapticPattern? {
        guard didChange, deltaSteps != 0 else { return nil }
        let actuationID: Int32
        if let level, level.isFinite {
            actuationID = sliderActuationID(forNormalizedLevel: level)
        } else {
            actuationID = deltaSteps > 0 ? 4 : 3
        }
        return HapticPattern(pulses: [HapticPulse(actuationID: actuationID, delayMs: 0)])
    }

    /// Escalating haptic feedback for bottom seek-chain taps.
    /// Minimal tick at ±5s, increasing as cumulative skipped seconds increase,
    /// capped cleanly at two strong pulses for ±25s and beyond.
    public static func seek(signedTotalSeconds: Int) -> HapticPattern? {
        let magnitude = abs(signedTotalSeconds)
        guard magnitude > 0 else { return nil }

        switch magnitude {
        case 1...5:
            return HapticPattern(pulses: [
                HapticPulse(actuationID: 3, delayMs: 0)
            ])
        case 6...10:
            return HapticPattern(pulses: [
                HapticPulse(actuationID: 4, delayMs: 0)
            ])
        case 11...15:
            return HapticPattern(pulses: [
                HapticPulse(actuationID: 6, delayMs: 0)
            ])
        case 16...20:
            return HapticPattern(pulses: [
                HapticPulse(actuationID: 6, delayMs: 0),
                HapticPulse(actuationID: 4, delayMs: 28)
            ])
        default:
            return HapticPattern(pulses: [
                HapticPulse(actuationID: 6, delayMs: 0),
                HapticPulse(actuationID: 6, delayMs: 28)
            ])
        }
    }
}
