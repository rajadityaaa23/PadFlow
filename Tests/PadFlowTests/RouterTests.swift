import XCTest
@testable import PadFlowCore

final class RouterTests: XCTestCase {
    private func c(_ key: UInt64, _ x: Float, _ y: Float) -> Contact {
        Contact(key: key, x: x, y: y)
    }

    // MARK: - Zone & Corner Precedence

    func testDefaultEdgeSizesAndCornerPrecedence() {
        let r = Router()
        // Defaults: side = 0.07, top = 0.14, bottom = 0.13
        XCTAssertEqual(r.zone(0.02, 0.90), .top, "Top row owns top-left corner")
        XCTAssertEqual(r.zone(0.98, 0.90), .top, "Top row owns top-right corner")
        XCTAssertEqual(r.zone(0.02, 0.05), .bottom, "Bottom row owns bottom-left corner")
        XCTAssertEqual(r.zone(0.98, 0.05), .bottom, "Bottom row owns bottom-right corner")
        XCTAssertEqual(r.zone(0.07, 0.50), .left)
        XCTAssertEqual(r.zone(0.93, 0.50), .right)
        XCTAssertEqual(r.zone(0.50, 0.86), .top)
        XCTAssertEqual(r.zone(0.50, 0.13), .bottom)
        XCTAssertNil(r.zone(0.071, 0.50))
        XCTAssertNil(r.zone(0.929, 0.50))
        XCTAssertNil(r.zone(0.50, 0.859))
        XCTAssertNil(r.zone(0.50, 0.131))
    }

    // MARK: - Center & Edge-Start Only

    func testCenterStartIsIgnoredUntilLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.50)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)

        XCTAssertEqual(r.update([c(1, 0.50, 0.65)], now: 0.1, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)

        XCTAssertEqual(r.update([], now: 0.2, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testCenterToEdgeDragIsNeverClaimed() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.50)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)

        // Slide into left edge and drag vertically far past claim + step thresholds.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.05, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.70)], now: 0.10, sinceKey: 3.0), [])
        XCTAssertFalse(r.pointerClaimed)

        // Also slide into bottom edge and tap/lift.
        XCTAssertEqual(r.update([c(1, 0.50, 0.05)], now: 0.15, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 0.18, sinceKey: 3.0, clicked: true), [])
        XCTAssertEqual(r.phase, .idle)

        // Subsequent fresh edge touch works.
        XCTAssertEqual(r.update([c(2, 0.02, 0.50)], now: 0.30, sinceKey: 3.0), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)
    }

    // MARK: - Multi-Finger Strict Rule

    func testSecondFingerBeforeClaimCancelsAndStaysPassthroughUntilAllLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)
        XCTAssertFalse(r.pointerClaimed)

        // Second finger anywhere triggers cancel + passthrough.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50), c(2, 0.50, 0.50)], now: 0.02, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Second finger lifts while first finger stays and drags vertically: still passthrough.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.05, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.75)], now: 0.10, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // All lift -> idle.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testSecondFingerAfterClaimCancelsAndStaysPassthroughUntilAllLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.98, 0.50)], now: 0.0, sinceKey: 3.0), [])
        // Claim right slider with vertical drag >= 0.03.
        XCTAssertEqual(r.update([c(1, 0.98, 0.54)], now: 0.04, sinceKey: 3.0), [.claim(.right)])
        XCTAssertTrue(r.pointerClaimed)
        // Emit immediate live step before 2nd finger lands.
        XCTAssertEqual(r.update([c(1, 0.98, 0.61)], now: 0.05, sinceKey: 3.0), [.step(.right, 1)])

        // Second finger touches down on opposite side -> cancel immediately and release pointer.
        XCTAssertEqual(r.update([c(1, 0.98, 0.61), c(2, 0.10, 0.50)], now: 0.06, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Lifting the second finger does not re-claim the first.
        XCTAssertEqual(r.update([c(1, 0.98, 0.70)], now: 0.10, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Empty frame returns to idle cleanly.
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTwoFingersFromIdleEnterPassthrough() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50), c(2, 0.98, 0.50)], now: 0.0, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertEqual(r.update([c(1, 0.02, 0.65)], now: 0.05, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testContactReplacementWhileTrackingCancels() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.55)], now: 0.04, sinceKey: 3.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(2, 0.02, 0.55)], now: 0.05, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
    }

    // MARK: - Palm + Finger (Palm filtered out before Router.update)

    func testPalmPlusFingerAllowsSingleFingerControl() {
        // Simulate RouterOwner filtering out palms (majorAxis > threshold) before calling Router.update.
        struct RawTouch { let key: UInt64; let x: Float; let y: Float; let state: Int32; let major: Float }
        let threshold: Float = 18.0
        func filter(_ raw: [RawTouch]) -> [Contact] {
            raw.filter { ($0.state == 3 || $0.state == 4) && $0.major <= threshold }
                .map { Contact(key: $0.key, x: $0.x, y: $0.y) }
        }

        var r = Router()
        // Palm resting in center + fingertip on left edge.
        let frame1 = filter([
            RawTouch(key: 1, x: 0.50, y: 0.25, state: 4, major: 26.0),
            RawTouch(key: 2, x: 0.02, y: 0.50, state: 3, major: 9.5)
        ])
        XCTAssertEqual(frame1.count, 1)
        XCTAssertEqual(r.update(frame1, now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)

        let frame2 = filter([
            RawTouch(key: 1, x: 0.50, y: 0.25, state: 4, major: 26.0),
            RawTouch(key: 2, x: 0.02, y: 0.54, state: 4, major: 9.5)
        ])
        XCTAssertEqual(r.update(frame2, now: 0.05, sinceKey: 3.0), [.claim(.left)])
        XCTAssertTrue(r.pointerClaimed)

        let frame3 = filter([
            RawTouch(key: 1, x: 0.50, y: 0.25, state: 4, major: 26.0),
            RawTouch(key: 2, x: 0.02, y: 0.61, state: 4, major: 9.5)
        ])
        XCTAssertEqual(r.update(frame3, now: 0.10, sinceKey: 3.0), [.step(.left, 1)])
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    // MARK: - Typing Suppression (2.5s Window)

    func testTypingSuppressionSuppressesAllZonesUnder2Point5Seconds() {
        XCTAssertEqual(TypingSuppression.thresholdSeconds, 2.5)

        let zones: [(zone: Zone, start: (Float, Float), drag: (Float, Float))] = [
            (.left, (0.02, 0.50), (0.02, 0.65)),
            (.right, (0.98, 0.50), (0.98, 0.35)),
            (.top, (0.50, 0.92), (0.50, 0.92)),
            (.bottom, (0.50, 0.06), (0.68, 0.06)),
        ]
        let suppressedIntervals: [Double] = [0.0, 0.30, 1.0, 2.49]

        for entry in zones {
            for sinceKey in suppressedIntervals {
                for clicked in [false, true] {
                    var r = Router()
                    XCTAssertEqual(
                        r.update([c(1, entry.start.0, entry.start.1)], now: 0.0, sinceKey: sinceKey, clicked: clicked),
                        [],
                        "Expected suppression on touch-down for \(entry.zone) at sinceKey=\(sinceKey)"
                    )
                    XCTAssertEqual(r.phase, .ignored)
                    XCTAssertFalse(r.pointerClaimed)
                    XCTAssertNil(r.activeTrack)

                    XCTAssertEqual(
                        r.update([c(1, entry.drag.0, entry.drag.1)], now: 0.08, sinceKey: sinceKey + 0.08, clicked: clicked),
                        []
                    )
                    XCTAssertEqual(r.phase, .ignored)
                    XCTAssertFalse(r.pointerClaimed)
                    XCTAssertNil(r.activeTrack)

                    XCTAssertEqual(
                        r.update([], now: 0.14, sinceKey: sinceKey + 0.14, clicked: clicked),
                        []
                    )
                    XCTAssertEqual(r.phase, .idle)
                    XCTAssertFalse(r.pointerClaimed)
                    XCTAssertNil(r.activeTrack)
                }
            }
        }
    }

    func testTypingSuppressionHoldAcross2Point5BoundaryDoesNotClaimUntilLift() {
        let zones: [(zone: Zone, start: (Float, Float), drag: (Float, Float))] = [
            (.left, (0.02, 0.50), (0.02, 0.65)),
            (.right, (0.98, 0.50), (0.98, 0.35)),
            (.top, (0.50, 0.92), (0.50, 0.92)),
            (.bottom, (0.50, 0.06), (0.68, 0.06)),
        ]

        for entry in zones {
            var r = Router()
            // Touch starts inside 2.5s window (e.g. 0.30s and 2.49s are both suppressed).
            XCTAssertEqual(r.update([c(1, entry.start.0, entry.start.1)], now: 0.0, sinceKey: 2.49), [])
            XCTAssertEqual(r.phase, .ignored)
            XCTAssertFalse(r.pointerClaimed)
            XCTAssertNil(r.activeTrack)

            // Holding and moving across sinceKey >= 2.5 must NOT claim while finger stays down.
            XCTAssertEqual(r.update([c(1, entry.drag.0, entry.drag.1)], now: 0.02, sinceKey: 2.51), [])
            XCTAssertEqual(r.phase, .ignored)
            XCTAssertFalse(r.pointerClaimed)
            XCTAssertNil(r.activeTrack)

            XCTAssertEqual(r.update([c(1, entry.drag.0, entry.drag.1)], now: 0.60, sinceKey: 3.09), [])
            XCTAssertEqual(r.phase, .ignored)
            XCTAssertFalse(r.pointerClaimed)
            XCTAssertNil(r.activeTrack)

            // Lift resets to idle without emitting tap/swipe/claim.
            XCTAssertEqual(r.update([], now: 0.65, sinceKey: 3.14, clicked: true), [])
            XCTAssertEqual(r.phase, .idle)

            // Touch after lift at exact boundary 2.50s is allowed.
            XCTAssertEqual(r.update([c(2, entry.start.0, entry.start.1)], now: 0.70, sinceKey: 2.50), [])
            XCTAssertEqual(r.activeTrack?.zone, entry.zone)
        }
    }

    func testTypingSuppressionAllowsAllZonesAtAndAfter2Point5Seconds() {
        // Exact boundary 2.50s on .left slider
        do {
            var r = Router()
            XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 2.50), [])
            XCTAssertEqual(r.activeTrack?.zone, .left)
            XCTAssertEqual(r.update([c(1, 0.02, 0.44)], now: 0.03, sinceKey: 2.53), [.claim(.left)])
            XCTAssertEqual(r.update([c(1, 0.02, 0.51)], now: 0.06, sinceKey: 2.56), [.step(.left, 1)])
            XCTAssertEqual(r.update([], now: 0.10, sinceKey: 2.60), [])
        }

        // Exact boundary 2.50s on .right slider
        do {
            var r = Router()
            XCTAssertEqual(r.update([c(1, 0.98, 0.50)], now: 0.0, sinceKey: 2.50), [])
            XCTAssertEqual(r.activeTrack?.zone, .right)
            XCTAssertEqual(r.update([c(1, 0.98, 0.46)], now: 0.03, sinceKey: 2.53), [.claim(.right)])
            XCTAssertEqual(r.update([c(1, 0.98, 0.39)], now: 0.06, sinceKey: 2.56), [.step(.right, -1)])
            XCTAssertEqual(r.update([], now: 0.10, sinceKey: 2.60), [])
        }

        // Exact boundary 2.50s on .top tap
        do {
            var r = Router()
            XCTAssertEqual(r.update([c(1, 0.50, 0.92)], now: 0.0, sinceKey: 2.50), [])
            XCTAssertEqual(r.activeTrack?.zone, .top)
            XCTAssertEqual(r.update([], now: 0.08, sinceKey: 2.58), [.tap(.top, x: 0.50)])
        }

        // Exact boundary 2.50s on .bottom tap and > 2.5s swipe
        do {
            var r = Router()
            XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 2.50), [])
            XCTAssertEqual(r.activeTrack?.zone, .bottom)
            XCTAssertEqual(r.update([], now: 0.08, sinceKey: 2.58), [.tap(.bottom, x: 0.50)])

            XCTAssertEqual(r.update([c(2, 0.40, 0.06)], now: 0.20, sinceKey: 2.51), [])
            XCTAssertEqual(r.update([c(2, 0.54, 0.06)], now: 0.24, sinceKey: 2.55), [.claim(.bottom), .swipeArmed(forward: true)])
            XCTAssertEqual(r.update([], now: 0.28, sinceKey: 2.59), [.swipeCommit(forward: true)])
        }
    }

    func testNormalCursorMovementAndClicksRemainUnblockedDuringSuppression() {
        var r = Router()

        // Center movement + click during suppression never claims pointer or emits special intents.
        XCTAssertEqual(r.update([c(1, 0.50, 0.50)], now: 0.0, sinceKey: 0.20, clicked: false), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertNil(r.activeTrack)

        XCTAssertEqual(r.update([c(1, 0.55, 0.55)], now: 0.05, sinceKey: 0.25, clicked: true), [])
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertNil(r.activeTrack)

        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 0.30, clicked: true), [])
        XCTAssertEqual(r.phase, .idle)

        // Edge touch + drag + click during suppression also never claims pointer or emits special intents.
        let edgePoints: [(Float, Float, Float, Float)] = [
            (0.02, 0.50, 0.02, 0.65),
            (0.98, 0.50, 0.98, 0.35),
            (0.50, 0.92, 0.50, 0.92),
            (0.50, 0.06, 0.68, 0.06),
        ]
        for (idx, pts) in edgePoints.enumerated() {
            let t0 = Double(idx) * 0.2 + 0.5
            let key = UInt64(idx + 10)
            XCTAssertEqual(r.update([c(key, pts.0, pts.1)], now: t0, sinceKey: 1.20, clicked: true), [])
            XCTAssertFalse(r.pointerClaimed)
            XCTAssertNil(r.activeTrack)

            XCTAssertEqual(r.update([c(key, pts.2, pts.3)], now: t0 + 0.05, sinceKey: 1.25, clicked: true), [])
            XCTAssertFalse(r.pointerClaimed)
            XCTAssertNil(r.activeTrack)

            XCTAssertEqual(r.update([], now: t0 + 0.10, sinceKey: 1.30, clicked: true), [])
            XCTAssertEqual(r.phase, .idle)
            XCTAssertFalse(r.pointerClaimed)
            XCTAssertNil(r.activeTrack)
        }
    }

    func testSyntheticKeyPostDoesNotSuppressNextTouch() {
        // Self-posted synthetic keys stay non-suppressing (.infinity) across the full 2.5s window.
        for syntheticAge in [0.10, 0.75, 1.50, 2.40] {
            for raw in [syntheticAge, syntheticAge - 0.005, syntheticAge + 0.005] {
                let effective = TypingSuppression.effectiveSecondsSinceRealKeyDown(
                    rawSinceKey: raw,
                    sinceLastSyntheticKey: syntheticAge
                )
                XCTAssertEqual(effective, .infinity, "Expected synthetic age \(syntheticAge)s to match raw \(raw)s")

                var r = Router()
                XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: effective), [])
                XCTAssertEqual(r.activeTrack?.zone, .left)
            }
        }

        // Real keys outside the synthetic tolerances return their real elapsed time (< 2.5s) and suppress touches.
        for realElapsed in [0.20, 1.20, 2.40] {
            let noSynthetic = TypingSuppression.effectiveSecondsSinceRealKeyDown(
                rawSinceKey: realElapsed,
                sinceLastSyntheticKey: .infinity
            )
            XCTAssertEqual(noSynthetic, realElapsed)

            let mismatchedSynthetic = TypingSuppression.effectiveSecondsSinceRealKeyDown(
                rawSinceKey: realElapsed,
                sinceLastSyntheticKey: realElapsed + 0.05
            )
            XCTAssertEqual(mismatchedSynthetic, realElapsed)

            var r = Router()
            XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: mismatchedSynthetic), [])
            XCTAssertEqual(r.phase, .ignored)
            XCTAssertFalse(r.pointerClaimed)
        }

        // Real key typed 20 ms after synthetic post (0.25s ago -> raw 0.23s) -> still suppressed.
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.23, sinceLastSyntheticKey: 0.25),
            0.23
        )
        // Real key typed 40 ms before synthetic post that didn't update HID (0.10s ago -> raw 0.14s) -> still suppressed.
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.14, sinceLastSyntheticKey: 0.10),
            0.14
        )
        // Back-to-back synthetic keys: match either recent synthetic age without masking unrelated real keys.
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 1.505, recentSyntheticKeyAges: [1.50, 0.40]),
            .infinity
        )
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.85, recentSyntheticKeyAges: [1.50, 0.40]),
            0.85
        )
    }

    func testSyntheticKeyPostHistoryRecordingAgesAndPruning() {
        var history = SyntheticKeyPostHistory()
        XCTAssertEqual(history.recentPostAges(now: 10.0), [])

        history.record(at: 10.0)

        let agesAt0_6 = history.recentPostAges(now: 10.6)
        XCTAssertEqual(agesAt0_6.count, 1)
        XCTAssertEqual(agesAt0_6[0], 0.6, accuracy: 1e-9)

        let agesAt2_49 = history.recentPostAges(now: 12.49)
        XCTAssertEqual(agesAt2_49.count, 1)
        XCTAssertEqual(agesAt2_49[0], 2.49, accuracy: 1e-9)

        let agesAt2_7 = history.recentPostAges(now: 12.7)
        XCTAssertEqual(agesAt2_7.count, 1)
        XCTAssertEqual(agesAt2_7[0], 2.7, accuracy: 1e-9)

        // Entries older than 3.0s are pruned.
        XCTAssertEqual(history.recentPostAges(now: 13.05), [])

        // Recording a newer post prunes expired entries while retaining recent ones.
        history.record(at: 20.0)
        history.record(at: 21.5)
        let agesAfterSecondRecord = history.recentPostAges(now: 23.1)
        XCTAssertEqual(agesAfterSecondRecord.count, 1)
        XCTAssertEqual(agesAfterSecondRecord[0], 1.6, accuracy: 1e-9)

        // Recording at 24.6 prunes 21.5 (3.1s old > 3.0s) and retains 24.6.
        history.record(at: 24.6)
        let agesAt24_6 = history.recentPostAges(now: 24.6)
        XCTAssertEqual(agesAt24_6.count, 1)
        XCTAssertEqual(agesAt24_6[0], 0.0, accuracy: 1e-9)

        // Non-finite timestamps are ignored safely.
        history.record(at: .nan)
        history.record(at: .infinity)
        XCTAssertEqual(history.recentPostAges(now: .nan), [])
    }

    // MARK: - Top Row Taps

    func testTopTapShortFires() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.42, 0.92)], now: 1.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.43, 0.92)], now: 1.05, sinceKey: 3.0), [])
        let intents = r.update([], now: 1.12, sinceKey: 3.0)
        XCTAssertEqual(intents, [.tap(.top, x: 0.42)])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTopTapWithPhysicalClickFiresEvenAfter250ms() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.80, 0.94)], now: 2.0, sinceKey: 3.0), [])
        let intents = r.update([], now: 2.45, sinceKey: 3.0, clicked: true)
        XCTAssertEqual(intents, [.tap(.top, x: 0.80)])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTopHoldOver250msWithoutClickIsIgnored() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.20, 0.92)], now: 3.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 3.25, sinceKey: 3.0, clicked: false), [])
        XCTAssertEqual(r.phase, .idle)

        XCTAssertEqual(r.update([c(2, 0.20, 0.92)], now: 4.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 4.40, sinceKey: 3.0, clicked: false), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTopMovePast020CancelsTapEvenIfClicked() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.92)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.525, 0.92)], now: 0.05, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 3.0, clicked: true), [])
    }

    func testTopSlideAcrossButtonBoundaryCancelsImmediately() {
        var r = Router()
        // Button 0 ends at x = 0.20; start at 0.195 and slide 0.01 (< 0.02 travel) into button 1.
        XCTAssertEqual(r.update([c(1, 0.195, 0.92)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.205, 0.92)], now: 0.04, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.08, sinceKey: 3.0, clicked: true), [])
    }

    // MARK: - Bottom Tap vs Horizontal Swipe (Commit-on-Lift & Cancel-on-Veer)

    func testBottomShortTapFiresTapNotSwipe() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.72, 0.06)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.725, 0.06)], now: 0.05, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 3.0), [.tap(.bottom, x: 0.72)])
    }

    func testBottomMoveOver020CancelsTapOrTransitionsToSwipe() {
        var r = Router()
        // Move 0.025 (< 0.03 claim threshold) and lift -> no tap, no swipe.
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.525, 0.06)], now: 0.04, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 0.08, sinceKey: 3.0, clicked: true), [])

        // Move past 0.03 horizontally -> transitions to swipe claim.
        XCTAssertEqual(r.update([c(2, 0.50, 0.06)], now: 0.2, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.525, 0.06)], now: 0.22, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.54, 0.06)], now: 0.24, sinceKey: 3.0), [.claim(.bottom)])
    }

    func testBottomHorizontalSwipeArmsAt012AndCommitsOnlyOnLift() {
        var r = Router()
        // Forward swipe
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.435, 0.06)], now: 0.03, sinceKey: 3.0), [.claim(.bottom)])
        XCTAssertTrue(r.pointerClaimed)
        // Below 0.12 -> still not armed.
        XCTAssertEqual(r.update([c(1, 0.51, 0.06)], now: 0.06, sinceKey: 3.0), [])
        // Cross 0.12 -> arms, does NOT commit while finger is down.
        XCTAssertEqual(r.update([c(1, 0.53, 0.06)], now: 0.08, sinceKey: 3.0), [.swipeArmed(forward: true)])
        // Further movement in same direction does not arm again or commit.
        XCTAssertEqual(r.update([c(1, 0.65, 0.06)], now: 0.12, sinceKey: 3.0), [])
        // Clean lift commits once.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 3.0), [.swipeCommit(forward: true)])
        XCTAssertEqual(r.phase, .idle)

        // Backward swipe (fast single-frame jump past 0.12).
        XCTAssertEqual(r.update([c(2, 0.60, 0.06)], now: 0.3, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.48, 0.06)], now: 0.35, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: false)])
        XCTAssertEqual(r.update([], now: 0.40, sinceKey: 3.0), [.swipeCommit(forward: false)])
    }

    func testBottomSwipeCancelsOnUpwardCorridorExitOrDeltaY() {
        var r = Router()
        // Case 1: upward y > bottom + 0.06 (0.13 + 0.06 = 0.19) after arming at y0 = 0.13.
        XCTAssertEqual(r.update([c(1, 0.40, 0.13)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.13)], now: 0.04, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: true)])
        // dy = 0.062 >= 0.05 and y = 0.192 > 0.19.
        XCTAssertEqual(r.update([c(1, 0.56, 0.192)], now: 0.08, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 3.0), [])

        // Case 2: stays below bottom + 0.06 (0.072 < 0.19), but upward dy = 0.052 >= 0.05 -> cancels!
        XCTAssertEqual(r.update([c(2, 0.40, 0.02)], now: 0.3, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.54, 0.02)], now: 0.34, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([c(2, 0.56, 0.072)], now: 0.38, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.42, sinceKey: 3.0), [])
    }

    func testBottomSwipeCancelsOnOffAxisVeer() {
        var r = Router()
        // Downward off-axis veer (so it doesn't trigger upward corridor check):
        // y0 = 0.10, dx = 0.06 (>= 0.05), dy = -0.042 -> abs(dy) 0.042 > 0.65 * 0.06 (0.039) -> cancel!
        XCTAssertEqual(r.update([c(1, 0.40, 0.10)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.44, 0.10)], now: 0.03, sinceKey: 3.0), [.claim(.bottom)])
        XCTAssertEqual(r.update([c(1, 0.46, 0.058)], now: 0.06, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 3.0), [])

        // Upward off-axis veer before dy reaches 0.05: dx = 0.06, dy = 0.042 (> 0.039).
        XCTAssertEqual(r.update([c(2, 0.40, 0.05)], now: 0.2, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.44, 0.05)], now: 0.23, sinceKey: 3.0), [.claim(.bottom)])
        XCTAssertEqual(r.update([c(2, 0.46, 0.092)], now: 0.26, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.30, sinceKey: 3.0), [])
    }

    func testBottomSwipeCancelsOnHorizontalReversalAfterArming() {
        var r = Router()
        // Forward swipe peaks at dx = +0.18, pulls back by 0.045 to +0.135 -> cancel!
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.06)], now: 0.04, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([c(1, 0.58, 0.06)], now: 0.06, sinceKey: 3.0), [])
        // Still within 0.04 pullback (0.18 - 0.15 = 0.03) -> stays armed.
        XCTAssertEqual(r.update([c(1, 0.55, 0.06)], now: 0.08, sinceKey: 3.0), [])
        // Pull back to 0.135 (0.18 - 0.135 = 0.045 >= 0.04) -> cancel immediately!
        XCTAssertEqual(r.update([c(1, 0.535, 0.06)], now: 0.10, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        // Lift emits ZERO commit.
        XCTAssertEqual(r.update([], now: 0.14, sinceKey: 3.0), [])

        // Backward swipe pulls back past threshold (currentAlong drops below 0.06) -> cancel immediately!
        XCTAssertEqual(r.update([c(2, 0.60, 0.06)], now: 0.3, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.47, 0.06)], now: 0.34, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: false)])
        XCTAssertEqual(r.update([c(2, 0.545, 0.06)], now: 0.38, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.42, sinceKey: 3.0), [])
    }

    func testBottomClaimThenReturnWithoutArmingDoesNotCommitOrTap() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.06)], now: 0.03, sinceKey: 3.0), [.claim(.bottom)])
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.08, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 3.0, clicked: true), [])
    }

    func testBottomPhysicalClickHeldAndCornerPrecedenceTaps() {
        var r = Router()
        // Physical click held > 250ms in bottom row fires tap once on lift.
        XCTAssertEqual(r.update([c(1, 0.02, 0.05)], now: 1.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 1.45, sinceKey: 3.0, clicked: true), [.tap(.bottom, x: 0.02)])

        // Corner tap in top-right corner fires .top (not .right).
        XCTAssertEqual(r.update([c(2, 0.98, 0.92)], now: 2.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 2.08, sinceKey: 3.0), [.tap(.top, x: 0.98)])

        // Physical click on bottom followed by armed swipe commits swipe once, does not tap.
        XCTAssertEqual(r.update([c(3, 0.40, 0.05)], now: 3.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(3, 0.54, 0.05)], now: 3.1, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([], now: 3.4, sinceKey: 3.0, clicked: true), [.swipeCommit(forward: true)])
    }

    func testBottomSecondFingerAfterArmingCancelsWithZeroCommit() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.40, 0.05)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.05)], now: 0.04, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([c(1, 0.54, 0.05), c(2, 0.50, 0.50)], now: 0.06, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.65, 0.05)], now: 0.08, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 3.0, clicked: true), [])
        XCTAssertEqual(r.phase, .idle)
    }

    // MARK: - Left / Right Sliders (Live Immediate Steps, Exempt from Commit-on-Lift & Veer-Cancel)

    func testLeftSliderEmitsImmediateLiveStepsAndDoesNotWaitForLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 3.0), [])
        // Small vertical move below 0.03 does not claim.
        XCTAssertEqual(r.update([c(1, 0.02, 0.42)], now: 0.02, sinceKey: 3.0), [])
        XCTAssertFalse(r.pointerClaimed)
        // Cross 0.03 with steep angle -> claim.
        XCTAssertEqual(r.update([c(1, 0.025, 0.44)], now: 0.04, sinceKey: 3.0), [.claim(.left)])
        XCTAssertTrue(r.pointerClaimed)
        // Moving up and then down emits immediate live .step deltas (step = 0.06).
        XCTAssertEqual(r.update([c(1, 0.025, 0.565)], now: 0.08, sinceKey: 3.0), [.step(.left, 2)])
        XCTAssertEqual(r.update([c(1, 0.025, 0.495)], now: 0.12, sinceKey: 3.0), [.step(.left, -1)])
        // Lift emits no deferred commit intent.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 3.0), [])
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.phase, .idle)
    }

    func testSliderClaimWithoutStepsEmitsNothingOnLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.44)], now: 0.03, sinceKey: 3.0), [.claim(.left)])
        XCTAssertEqual(r.update([], now: 0.08, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testLeftAndRightSlidersDoNotVeerCancelAfterVerticalClaim() {
        var r = Router()
        // Left edge: drift far right past side + 0.05 and abs(x - claimX) >= 0.05 after claiming -> stays claimed and keeps stepping.
        XCTAssertEqual(r.update([c(1, 0.06, 0.40)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.06, 0.44)], now: 0.03, sinceKey: 3.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(1, 0.06, 0.51)], now: 0.06, sinceKey: 3.0), [.step(.left, 1)])
        XCTAssertEqual(r.update([c(1, 0.25, 0.58)], now: 0.09, sinceKey: 3.0), [.step(.left, 1)])
        XCTAssertTrue(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)

        // Right edge: drift far left past 1 - side - 0.05 and abs(x - claimX) >= 0.05 after claiming -> stays claimed and keeps stepping.
        XCTAssertEqual(r.update([c(2, 0.94, 0.40)], now: 0.2, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.94, 0.44)], now: 0.23, sinceKey: 3.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(2, 0.94, 0.51)], now: 0.26, sinceKey: 3.0), [.step(.right, 1)])
        XCTAssertEqual(r.update([c(2, 0.70, 0.37)], now: 0.29, sinceKey: 3.0), [.step(.right, -2)])
        XCTAssertTrue(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.32, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testRightSliderEmitsLiveStepsAndNothingOnLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.98, 0.50)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.98, 0.54)], now: 0.03, sinceKey: 3.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(1, 0.98, 0.47)], now: 0.06, sinceKey: 3.0), [.step(.right, -1)])
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testRightSliderHorizontalDriftAndSameFrameVerticalMoveStillStep() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.98, 0.40)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.98, 0.44)], now: 0.03, sinceKey: 3.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(1, 0.98, 0.565)], now: 0.06, sinceKey: 3.0), [.step(.right, 2)])
        XCTAssertEqual(r.update([c(1, 0.98, 0.495)], now: 0.09, sinceKey: 3.0), [.step(.right, -1)])
        // Drifting inward across the trackpad while moving vertically continues emitting live steps (no cancel).
        XCTAssertEqual(r.update([c(1, 0.80, 0.65)], now: 0.12, sinceKey: 3.0), [.step(.right, 2)])
        XCTAssertTrue(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testLeftSliderSecondFingerAfterLiveStepsCancelsIntoPassthrough() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.44)], now: 0.03, sinceKey: 3.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(1, 0.02, 0.51)], now: 0.06, sinceKey: 3.0), [.step(.left, 1)])
        XCTAssertEqual(r.update([c(1, 0.02, 0.51), c(2, 0.50, 0.50)], now: 0.08, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.02, 0.70)], now: 0.10, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testBottomSwipeExactArmThresholdAndPullbackCancel() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.44, 0.06)], now: 0.02, sinceKey: 3.0), [.claim(.bottom)])
        // dx = 0.119 < 0.12 -> not armed yet.
        XCTAssertEqual(r.update([c(1, 0.519, 0.06)], now: 0.04, sinceKey: 3.0), [])
        // dx = 0.125 >= 0.12 -> arms forward (no commit while down).
        XCTAssertEqual(r.update([c(1, 0.525, 0.06)], now: 0.06, sinceKey: 3.0), [.swipeArmed(forward: true)])
        // Lift with no pullback -> commits once.
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 3.0), [.swipeCommit(forward: true)])

        // Pullback past 0.04 from exact peak cancels immediately.
        XCTAssertEqual(r.update([c(2, 0.40, 0.06)], now: 0.20, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.54, 0.06)], now: 0.24, sinceKey: 3.0), [.claim(.bottom), .swipeArmed(forward: true)])
        // dx = 0.095 -> pullback = 0.14 - 0.095 = 0.045 >= 0.04 -> cancel!
        XCTAssertEqual(r.update([c(2, 0.495, 0.06)], now: 0.28, sinceKey: 3.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.30, sinceKey: 3.0), [])
    }

    func testTopButtonIndexBoundariesAndClamping() {
        XCTAssertEqual(Router.topButtonIndex(for: -0.5), 0)
        XCTAssertEqual(Router.topButtonIndex(for: 0.0), 0)
        XCTAssertEqual(Router.topButtonIndex(for: 0.199), 0)
        XCTAssertEqual(Router.topButtonIndex(for: 0.2), 1)
        XCTAssertEqual(Router.topButtonIndex(for: 0.4), 2)
        XCTAssertEqual(Router.topButtonIndex(for: 0.6), 3)
        XCTAssertEqual(Router.topButtonIndex(for: 0.8), 4)
        XCTAssertEqual(Router.topButtonIndex(for: 1.0), 4)
        XCTAssertEqual(Router.topButtonIndex(for: 1.5), 4)
    }

    func testCrossAxisCancelOnLeftRightAndBottom() {
        var r = Router()
        // Left edge horizontal drag releases to macOS.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(1, 0.055, 0.51)], now: 0.03, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.05, sinceKey: 3.0), [])

        // Right edge horizontal drag releases to macOS.
        XCTAssertEqual(r.update([c(2, 0.98, 0.50)], now: 0.1, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(2, 0.945, 0.51)], now: 0.13, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 3.0), [])

        // Right edge diagonal drag (abs(dy) <= 1.5 * abs(dx)) releases to macOS.
        XCTAssertEqual(r.update([c(3, 0.98, 0.50)], now: 0.16, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(3, 0.95, 0.54)], now: 0.19, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.20, sinceKey: 3.0), [])

        // Bottom edge vertical drag releases to macOS.
        XCTAssertEqual(r.update([c(4, 0.50, 0.05)], now: 0.21, sinceKey: 3.0), [])
        XCTAssertEqual(r.update([c(4, 0.51, 0.085)], now: 0.24, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.25, sinceKey: 3.0), [])
    }

    func testBottomDiagonalDragFailsRatioCheckAndCancels() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.05)], now: 0.0, sinceKey: 3.0), [])
        // dx = 0.04, dy = 0.035 -> 0.04 <= 1.5 * 0.035 (0.0525) -> cross-axis cancel.
        XCTAssertEqual(r.update([c(1, 0.54, 0.085)], now: 0.03, sinceKey: 3.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
    }

    func testCustomEdgeDimensions() {
        let r = Router(side: 0.10, top: 0.20, bottom: 0.18)
        XCTAssertEqual(r.zone(0.09, 0.50), .left)
        XCTAssertEqual(r.zone(0.91, 0.50), .right)
        XCTAssertEqual(r.zone(0.50, 0.81), .top)
        XCTAssertEqual(r.zone(0.50, 0.17), .bottom)
        XCTAssertNil(r.zone(0.11, 0.50))
        XCTAssertNil(r.zone(0.50, 0.79))
        XCTAssertNil(r.zone(0.50, 0.19))
    }
}
