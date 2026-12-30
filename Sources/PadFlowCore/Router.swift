/// Edge zone identifiers for single-finger trackpad control.
/// Corner precedence: `top` and `bottom` rows own the corners.
public enum Zone: Equatable, Sendable {
    case left
    case right
    case top
    case bottom
}

/// A single non-palm contact (state 3 or 4), with coordinates normalized to `[0, 1]`
/// and origin at the bottom-left corner of the trackpad.
public struct Contact: Equatable, Sendable {
    public let key: UInt64
    public let x: Float
    public let y: Float

    public init(key: UInt64, x: Float, y: Float) {
        self.key = key
        self.x = x
        self.y = y
    }
}

/// Pure intents emitted by `Router.update(...)` for its owner to execute.
public enum Intent: Equatable, Sendable {
    case cancel                                  // abort gesture, discard pending swipe/tap, release pointer
    case claim(Zone)                             // lock pointer anchor for sliders or bottom swipe
    case step(Zone, Int)                         // live vertical step delta for left/right sliders
    case swipeArmed(forward: Bool)               // bottom swipe reached >= 0.12 -> show "Release for Next/Prev" preview
    case swipeCommit(forward: Bool)              // finger lifted cleanly while armed -> trigger Next/Prev once
    case tap(Zone, x: Float)                     // clean tap lifted on top/bottom
}

/// Helpers for suppressing edge touch-starts immediately after real typing
/// without letting PadFlow's own synthetic keyDown events suppress rapid edge taps.
public enum TypingSuppression {
    public static let thresholdSeconds: Double = 2.5
    public static let syntheticMatchWindowSeconds: Double = 2.7
    public static let syntheticRetentionSeconds: Double = 3.0
    /// Small tolerances for WindowServer IPC lag/jitter when matching our own synthetic keyDown
    /// without swallowing real keys pressed >12 ms after or >15 ms before a synthetic post.
    private static let postLagTolerance: Double = 0.015
    private static let postLeadTolerance: Double = 0.012

    public static func effectiveSecondsSinceRealKeyDown(
        rawSinceKey: Double,
        sinceLastSyntheticKey: Double
    ) -> Double {
        effectiveSecondsSinceRealKeyDown(
            rawSinceKey: rawSinceKey,
            recentSyntheticKeyAges: [sinceLastSyntheticKey]
        )
    }

    public static func effectiveSecondsSinceRealKeyDown(
        rawSinceKey: Double,
        recentSyntheticKeyAges: [Double]
    ) -> Double {
        guard !rawSinceKey.isNaN, rawSinceKey >= 0 else { return .infinity }
        for age in recentSyntheticKeyAges where age >= 0 && age < syntheticMatchWindowSeconds {
            if rawSinceKey <= age + postLagTolerance,
               rawSinceKey >= age - postLeadTolerance {
                return .infinity
            }
        }
        return rawSinceKey
    }
}

/// Retains timestamps of self-posted synthetic `keyDown` events and computes their ages
/// within `TypingSuppression.syntheticRetentionSeconds`.
public struct SyntheticKeyPostHistory: Equatable, Sendable {
    private var recentKeyDownPostTimes: [Double] = []

    public init() {}

    public mutating func record(at time: Double) {
        guard time.isFinite else { return }
        recentKeyDownPostTimes.append(time)
        recentKeyDownPostTimes.removeAll { time - $0 > TypingSuppression.syntheticRetentionSeconds }
    }

    public mutating func recentPostAges(now: Double) -> [Double] {
        guard now.isFinite else { return [] }
        recentKeyDownPostTimes.removeAll { now - $0 > TypingSuppression.syntheticRetentionSeconds }
        return recentKeyDownPostTimes.map { max(0, now - $0) }
    }
}

/// Pure, single-finger edge router modeled on Appendix A1.
/// Guard all access with a single lock in the owning type.
public struct Router: Sendable {
    public static let topButtonCount = 5

    public static func topButtonIndex(for x: Float, count: Int = topButtonCount) -> Int {
        let clamped = max(0.0, min(0.9999, x))
        return min(max(1, count) - 1, Int(clamped * Float(max(1, count))))
    }

    public struct Track: Equatable, Sendable {
        public let key: UInt64
        public let zone: Zone
        public let x0: Float
        public let y0: Float
        public let t0: Double
        public var lastY: Float
        public var claimX: Float
        public var claimY: Float
        public var travel: Float = 0
        public var claimed = false
        public var armedSwipeForward: Bool?
        public var peakSwipeDX: Float = 0

        public init(
            key: UInt64,
            zone: Zone,
            x0: Float,
            y0: Float,
            t0: Double,
            lastY: Float,
            claimX: Float? = nil,
            claimY: Float? = nil
        ) {
            self.key = key
            self.zone = zone
            self.x0 = x0
            self.y0 = y0
            self.t0 = t0
            self.lastY = lastY
            self.claimX = claimX ?? x0
            self.claimY = claimY ?? y0
        }
    }

    public enum Phase: Equatable, Sendable {
        case idle
        case ignored
        case cancelled
        case passthrough
        case tracking(Track)
    }

    public var phase: Phase = .idle
    public var side: Float = 0.07
    public var top: Float = 0.14
    public var bottom: Float = 0.13
    public var step: Float = 0.06
    public var swipeThreshold: Float = 0.12

    public init(
        side: Float = 0.07,
        top: Float = 0.14,
        bottom: Float = 0.13,
        step: Float = 0.06,
        swipeThreshold: Float = 0.12
    ) {
        self.side = side
        self.top = top
        self.bottom = bottom
        self.step = step
        self.swipeThreshold = swipeThreshold
    }

    public var pointerClaimed: Bool {
        if case let .tracking(t) = phase { return t.claimed }
        return false
    }

    public var activeTrack: Track? {
        if case let .tracking(t) = phase { return t }
        return nil
    }

    /// Top and bottom rows own the corners (V2 Phase B #5).
    public func zone(_ x: Float, _ y: Float) -> Zone? {
        if y >= 1 - top { return .top }
        if y <= bottom { return .bottom }
        if x <= side { return .left }
        if x >= 1 - side { return .right }
        return nil
    }

    public mutating func update(
        _ contacts: [Contact],
        now: Double,
        sinceKey: Double,
        clicked: Bool = false
    ) -> [Intent] {
        if contacts.count >= 2 {
            phase = .passthrough
            return [.cancel]
        }

        guard let f = contacts.first else {
            defer { phase = .idle }
            guard case let .tracking(t) = phase else { return [] }
            if t.zone == .bottom, let forward = t.armedSwipeForward {
                return [.swipeCommit(forward: forward)]
            }
            if (t.zone == .top || t.zone == .bottom),
               !t.claimed,
               t.travel < 0.02,
               clicked || (now - t.t0) < 0.25 {
                return [.tap(t.zone, x: t.x0)]
            }
            return []
        }

        switch phase {
        case .ignored, .cancelled, .passthrough:
            return []

        case .idle:
            guard sinceKey >= TypingSuppression.thresholdSeconds,
                  let z = zone(f.x, f.y) else {
                phase = .ignored
                return []
            }
            phase = .tracking(Track(
                key: f.key,
                zone: z,
                x0: f.x,
                y0: f.y,
                t0: now,
                lastY: f.y,
                claimX: f.x,
                claimY: f.y
            ))
            return []

        case .tracking(var t):
            guard f.key == t.key else {
                phase = .cancelled
                return [.cancel]
            }
            let dx = f.x - t.x0
            let dy = f.y - t.y0
            t.travel = max(t.travel, (dx * dx + dy * dy).squareRoot())
            var out: [Intent] = []

            switch t.zone {
            case .left, .right:
                if !t.claimed {
                    if abs(dy) >= 0.03, abs(dy) > 1.5 * abs(dx) {
                        t.claimed = true
                        t.lastY = f.y
                        t.claimX = f.x
                        t.claimY = f.y
                        out.append(.claim(t.zone))
                    } else if abs(dx) >= 0.03 {
                        phase = .ignored
                        return []
                    }
                } else {
                    let safeStep = max(0.001, step)
                    let n = Int((f.y - t.lastY) / safeStep)
                    if n != 0 {
                        t.lastY += Float(n) * safeStep
                        out.append(.step(t.zone, n))
                    }
                }

            case .bottom:
                if !t.claimed {
                    if abs(dx) >= 0.03, abs(dx) > 1.5 * abs(dy) {
                        t.claimed = true
                        t.claimX = f.x
                        t.claimY = f.y
                        out.append(.claim(.bottom))
                    } else if abs(dy) >= 0.03 {
                        phase = .ignored
                        return []
                    }
                }
                if t.claimed {
                    let leftBottomCorridor = (f.y > bottom + 0.06) || ((f.y - t.y0) >= 0.05)
                    let offAxisVeer = (abs(dx) >= 0.05) && (abs(dy) > 0.65 * abs(dx))
                    if leftBottomCorridor || offAxisVeer {
                        phase = .cancelled
                        return [.cancel]
                    }
                    if let forward = t.armedSwipeForward {
                        let currentAlong = forward ? dx : -dx
                        t.peakSwipeDX = max(t.peakSwipeDX, currentAlong)
                        let reversed = (t.peakSwipeDX - currentAlong) >= 0.04 || currentAlong < 0.06
                        if reversed {
                            phase = .cancelled
                            return [.cancel]
                        }
                    } else if abs(dx) >= swipeThreshold {
                        let forward = dx > 0
                        t.armedSwipeForward = forward
                        t.peakSwipeDX = abs(dx)
                        out.append(.swipeArmed(forward: forward))
                    }
                }

            case .top:
                if t.travel >= 0.02 || Self.topButtonIndex(for: f.x) != Self.topButtonIndex(for: t.x0) {
                    phase = .cancelled
                    return [.cancel]
                }
            }

            phase = .tracking(t)
            return out
        }
    }
}

/// Tracks rapid same-side seek tap chains on the bottom media bar.
/// - `doubleTapToSeek == true` (default): progression `0, 5, 10, 15, 20s` (tap 1 silently arms the 450 ms window).
/// - `doubleTapToSeek == false`: progression `5, 10, 15, 20, 25s` starting on tap 1.
public struct SeekChain: Sendable {
    public static let chainWindowSeconds: Double = 0.45

    public var doubleTapToSeek: Bool
    public private(set) var id: Int = 0
    public private(set) var total: Int = 0
    private var count: Int = 0
    private var forward: Bool = true
    private var last: Double = -.infinity

    public init(doubleTapToSeek: Bool = true) {
        self.doubleTapToSeek = doubleTapToSeek
    }

    public mutating func tap(forward f: Bool, now: Double) -> (id: Int, signedTotal: Int, changed: Bool) {
        if f != forward || (now - last) > Self.chainWindowSeconds {
            count = 0
            total = 0
            id += 1
        }
        forward = f
        last = now
        count += 1
        if doubleTapToSeek {
            if count == 1 {
                total = 0
                return (id, 0, false)
            }
            total = (count - 1) * 5
            return (id, forward ? total : -total, true)
        }
        total = count * 5
        return (id, forward ? total : -total, true)
    }

    public mutating func end() {
        last = -.infinity
        count = 0
        total = 0
    }
}

/// Pure helpers for computing background MediaRemote seek positions in microseconds.
public enum SeekMath {
    public static let oneSecondMicros: Double = 1_000_000.0
    /// Largest finite microsecond value safely convertible to `Int64` (well below `2^63`).
    public static let maxSafeMicros: Double = 9_000_000_000_000_000_000.0

    /// Derives effective playback rate from `playing` and optional `playbackRate`.
    /// Spotify may omit `playbackRate` while actively playing, so `playing == true` defaults to `1.0`.
    public static func effectiveRate(playing: Bool, playbackRate: Double?) -> Double {
        guard playing else { return 0.0 }
        if let playbackRate, playbackRate.isFinite, playbackRate > 0 {
            return playbackRate
        }
        return 1.0
    }

    /// Computes base playback position (in microseconds) at the instant `get` completed.
    /// Uses `elapsedTimeMicros + max(0, captureEpochSeconds - timestampEpochSeconds) * rate * 1e6`
    /// when both are available (fixing missing `playbackRate` in MediaRemote's `--now` estimate),
    /// otherwise falls back to `elapsedTimeNowMicros` or `elapsedTimeMicros`.
    /// Rejects non-positive / non-finite epoch timestamps so bogus epoch-0 values cannot jump to track end.
    public static func captureBaseMicros(
        elapsedTimeMicros: Double?,
        elapsedTimeNowMicros: Double?,
        timestampEpochMicros: Double?,
        durationMicros: Double?,
        playing: Bool,
        playbackRate: Double?,
        captureEpochSeconds: Double
    ) -> Double? {
        let rate = effectiveRate(playing: playing, playbackRate: playbackRate)
        let rawBase: Double?
        if let elapsed = elapsedTimeMicros {
            if rate > 0, let tsMicros = timestampEpochMicros {
                if tsMicros.isFinite, tsMicros > 0, captureEpochSeconds.isFinite {
                    let sinceStamp = max(0.0, captureEpochSeconds - (tsMicros / oneSecondMicros))
                    rawBase = elapsed + sinceStamp * rate * oneSecondMicros
                } else {
                    // Do not fall back to elapsedTimeNowMicros when timestamp is invalid,
                    // because MediaRemote's --now calculation shares the same timestamp.
                    rawBase = elapsed
                }
            } else if rate == 0 {
                rawBase = elapsed
            } else {
                rawBase = elapsedTimeNowMicros ?? elapsed
            }
        } else {
            rawBase = elapsedTimeNowMicros
        }
        guard let base = rawBase, base.isFinite else { return nil }
        let nonNegative = max(0.0, min(base, maxSafeMicros))
        if let duration = durationMicros, duration.isFinite, duration > 0 {
            return min(nonNegative, duration)
        }
        return nonNegative
    }

    /// Computes target seek microseconds clamped safely to `[1, max(durationMicros - 1e6, 1)]`
    /// when `durationMicros > 0`, or `[1, maxSafeMicros]` for streams without known duration.
    public static func computeTargetMicros(
        baseMicros: Double,
        elapsedSinceCaptureSeconds: Double,
        rate: Double,
        signedTotalSeconds: Int,
        durationMicros: Double?
    ) -> Int64 {
        let clampedElapsed = max(0.0, elapsedSinceCaptureSeconds.isFinite ? elapsedSinceCaptureSeconds : 0.0)
        let safeRate = (rate.isFinite && rate > 0) ? rate : 0.0
        let rawTarget = baseMicros
            + clampedElapsed * safeRate * oneSecondMicros
            + Double(signedTotalSeconds) * oneSecondMicros

        let lowerBound: Double = 1.0
        let upperBound: Double = {
            guard let duration = durationMicros, duration.isFinite, duration > 0 else {
                return maxSafeMicros
            }
            return min(max(duration - oneSecondMicros, lowerBound), maxSafeMicros)
        }()

        let clamped: Double
        if !rawTarget.isFinite {
            clamped = lowerBound
        } else {
            clamped = min(max(rawTarget, lowerBound), upperBound)
        }
        return Int64(clamped.rounded())
    }
}
