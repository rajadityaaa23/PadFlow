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
        XCTAssertEqual(r.update([c(1, 0.50, 0.50)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)

        XCTAssertEqual(r.update([c(1, 0.50, 0.65)], now: 0.1, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)

        XCTAssertEqual(r.update([], now: 0.2, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testCenterToEdgeDragIsNeverClaimed() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.50)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)

        // Slide into left edge and drag vertically far past claim + step thresholds.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.05, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.70)], now: 0.10, sinceKey: 1.0), [])
        XCTAssertFalse(r.pointerClaimed)

        // Also slide into bottom edge and tap/lift.
        XCTAssertEqual(r.update([c(1, 0.50, 0.05)], now: 0.15, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.18, sinceKey: 1.0, clicked: true), [])
        XCTAssertEqual(r.phase, .idle)

        // Subsequent fresh edge touch works.
        XCTAssertEqual(r.update([c(2, 0.02, 0.50)], now: 0.30, sinceKey: 1.0), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)
    }

    // MARK: - Multi-Finger Strict Rule

    func testSecondFingerBeforeClaimCancelsAndStaysPassthroughUntilAllLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)
        XCTAssertFalse(r.pointerClaimed)

        // Second finger anywhere triggers cancel + passthrough.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50), c(2, 0.50, 0.50)], now: 0.02, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Second finger lifts while first finger stays and drags vertically: still passthrough.
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.05, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.75)], now: 0.10, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // All lift -> idle.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testSecondFingerAfterClaimCancelsAndStaysPassthroughUntilAllLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.98, 0.50)], now: 0.0, sinceKey: 1.0), [])
        // Claim right slider with vertical drag >= 0.03.
        XCTAssertEqual(r.update([c(1, 0.98, 0.54)], now: 0.04, sinceKey: 1.0), [.claim(.right)])
        XCTAssertTrue(r.pointerClaimed)
        // Accumulate a preview step before 2nd finger lands.
        XCTAssertEqual(r.update([c(1, 0.98, 0.61)], now: 0.05, sinceKey: 1.0), [.sliderPreview(.right, deltaSteps: 1)])

        // Second finger touches down on opposite side -> cancel immediately and release pointer.
        XCTAssertEqual(r.update([c(1, 0.98, 0.61), c(2, 0.10, 0.50)], now: 0.06, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Lifting the second finger does not re-claim the first.
        XCTAssertEqual(r.update([c(1, 0.98, 0.70)], now: 0.10, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Empty frame returns to idle with zero sliderCommit.
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTwoFingersFromIdleEnterPassthrough() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50), c(2, 0.98, 0.50)], now: 0.0, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertEqual(r.update([c(1, 0.02, 0.65)], now: 0.05, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testContactReplacementWhileTrackingCancels() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.55)], now: 0.04, sinceKey: 1.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(2, 0.02, 0.55)], now: 0.05, sinceKey: 1.0), [.cancel])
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
        XCTAssertEqual(r.update(frame1, now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)

        let frame2 = filter([
            RawTouch(key: 1, x: 0.50, y: 0.25, state: 4, major: 26.0),
            RawTouch(key: 2, x: 0.02, y: 0.54, state: 4, major: 9.5)
        ])
        XCTAssertEqual(r.update(frame2, now: 0.05, sinceKey: 1.0), [.claim(.left)])
        XCTAssertTrue(r.pointerClaimed)

        let frame3 = filter([
            RawTouch(key: 1, x: 0.50, y: 0.25, state: 4, major: 26.0),
            RawTouch(key: 2, x: 0.02, y: 0.61, state: 4, major: 9.5)
        ])
        XCTAssertEqual(r.update(frame3, now: 0.10, sinceKey: 1.0), [.sliderPreview(.left, deltaSteps: 1)])
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [.sliderCommit(.left)])
    }

    // MARK: - Typing Suppression

    func testTypingSuppressionIgnoresEdgeTouchStartUnder300ms() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 0.29), [])
        XCTAssertEqual(r.phase, .ignored)
        // Even waiting until sinceKey >= 0.3 while finger remains down must NOT claim.
        XCTAssertEqual(r.update([c(1, 0.02, 0.60)], now: 0.20, sinceKey: 0.49), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)

        // Lift, then touch at exact boundary 0.30s -> allowed.
        XCTAssertEqual(r.update([], now: 0.25, sinceKey: 0.54), [])
        XCTAssertEqual(r.update([c(2, 0.02, 0.50)], now: 0.30, sinceKey: 0.30), [])
        XCTAssertEqual(r.activeTrack?.zone, .left)
    }

    func testSyntheticKeyPostDoesNotSuppressNextTouch() {
        // Synthetic key posted 0.10s ago, HID reports 0.095s since keyDown -> treated as self-posted.
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.095, sinceLastSyntheticKey: 0.10),
            .infinity
        )
        // Real key typed 0.05s ago after synthetic key posted 0.15s ago -> still suppressed.
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.05, sinceLastSyntheticKey: 0.15),
            0.05
        )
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
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.152, recentSyntheticKeyAges: [0.15, 0.05]),
            .infinity
        )
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.09, recentSyntheticKeyAges: [0.15, 0.05]),
            0.09
        )
        // Real key typed 0.20s ago with no synthetic key -> still suppressed.
        XCTAssertEqual(
            TypingSuppression.effectiveSecondsSinceRealKeyDown(rawSinceKey: 0.20, sinceLastSyntheticKey: .infinity),
            0.20
        )
    }

    // MARK: - Top Row Taps

    func testTopTapShortFires() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.42, 0.92)], now: 1.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.43, 0.92)], now: 1.05, sinceKey: 1.0), [])
        let intents = r.update([], now: 1.12, sinceKey: 1.0)
        XCTAssertEqual(intents, [.tap(.top, x: 0.42)])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTopTapWithPhysicalClickFiresEvenAfter250ms() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.80, 0.94)], now: 2.0, sinceKey: 1.0), [])
        let intents = r.update([], now: 2.45, sinceKey: 1.0, clicked: true)
        XCTAssertEqual(intents, [.tap(.top, x: 0.80)])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTopHoldOver250msWithoutClickIsIgnored() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.20, 0.92)], now: 3.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 3.25, sinceKey: 1.0, clicked: false), [])
        XCTAssertEqual(r.phase, .idle)

        XCTAssertEqual(r.update([c(2, 0.20, 0.92)], now: 4.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 4.40, sinceKey: 1.0, clicked: false), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testTopMovePast020CancelsTapEvenIfClicked() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.92)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.525, 0.92)], now: 0.05, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0, clicked: true), [])
    }

    func testTopSlideAcrossButtonBoundaryCancelsImmediately() {
        var r = Router()
        // Button 0 ends at x = 0.20; start at 0.195 and slide 0.01 (< 0.02 travel) into button 1.
        XCTAssertEqual(r.update([c(1, 0.195, 0.92)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.205, 0.92)], now: 0.04, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.08, sinceKey: 1.0, clicked: true), [])
    }

    // MARK: - Bottom Tap vs Horizontal Swipe (Commit-on-Lift & Cancel-on-Veer)

    func testBottomShortTapFiresTapNotSwipe() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.72, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.725, 0.06)], now: 0.05, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0), [.tap(.bottom, x: 0.72)])
    }

    func testBottomMoveOver020CancelsTapOrTransitionsToSwipe() {
        var r = Router()
        // Move 0.025 (< 0.03 claim threshold) and lift -> no tap, no swipe.
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.525, 0.06)], now: 0.04, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.08, sinceKey: 1.0, clicked: true), [])

        // Move past 0.03 horizontally -> transitions to swipe claim.
        XCTAssertEqual(r.update([c(2, 0.50, 0.06)], now: 0.2, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.525, 0.06)], now: 0.22, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.54, 0.06)], now: 0.24, sinceKey: 1.0), [.claim(.bottom)])
    }

    func testBottomHorizontalSwipeArmsAt012AndCommitsOnlyOnLift() {
        var r = Router()
        // Forward swipe
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.435, 0.06)], now: 0.03, sinceKey: 1.0), [.claim(.bottom)])
        XCTAssertTrue(r.pointerClaimed)
        // Below 0.12 -> still not armed.
        XCTAssertEqual(r.update([c(1, 0.51, 0.06)], now: 0.06, sinceKey: 1.0), [])
        // Cross 0.12 -> arms, does NOT commit while finger is down.
        XCTAssertEqual(r.update([c(1, 0.53, 0.06)], now: 0.08, sinceKey: 1.0), [.swipeArmed(forward: true)])
        // Further movement in same direction does not arm again or commit.
        XCTAssertEqual(r.update([c(1, 0.65, 0.06)], now: 0.12, sinceKey: 1.0), [])
        // Clean lift commits once.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [.swipeCommit(forward: true)])
        XCTAssertEqual(r.phase, .idle)

        // Backward swipe (fast single-frame jump past 0.12).
        XCTAssertEqual(r.update([c(2, 0.60, 0.06)], now: 0.3, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.48, 0.06)], now: 0.35, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: false)])
        XCTAssertEqual(r.update([], now: 0.40, sinceKey: 1.0), [.swipeCommit(forward: false)])
    }

    func testBottomSwipeCancelsOnUpwardCorridorExitOrDeltaY() {
        var r = Router()
        // Case 1: upward y > bottom + 0.06 (0.13 + 0.06 = 0.19) after arming at y0 = 0.13.
        XCTAssertEqual(r.update([c(1, 0.40, 0.13)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.13)], now: 0.04, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: true)])
        // dy = 0.062 >= 0.05 and y = 0.192 > 0.19.
        XCTAssertEqual(r.update([c(1, 0.56, 0.192)], now: 0.08, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0), [])

        // Case 2: stays below bottom + 0.06 (0.072 < 0.19), but upward dy = 0.052 >= 0.05 -> cancels!
        XCTAssertEqual(r.update([c(2, 0.40, 0.02)], now: 0.3, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.54, 0.02)], now: 0.34, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([c(2, 0.56, 0.072)], now: 0.38, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.42, sinceKey: 1.0), [])
    }

    func testBottomSwipeCancelsOnOffAxisVeer() {
        var r = Router()
        // Downward off-axis veer (so it doesn't trigger upward corridor check):
        // y0 = 0.10, dx = 0.06 (>= 0.05), dy = -0.042 -> abs(dy) 0.042 > 0.65 * 0.06 (0.039) -> cancel!
        XCTAssertEqual(r.update([c(1, 0.40, 0.10)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.44, 0.10)], now: 0.03, sinceKey: 1.0), [.claim(.bottom)])
        XCTAssertEqual(r.update([c(1, 0.46, 0.058)], now: 0.06, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0), [])

        // Upward off-axis veer before dy reaches 0.05: dx = 0.06, dy = 0.042 (> 0.039).
        XCTAssertEqual(r.update([c(2, 0.40, 0.05)], now: 0.2, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.44, 0.05)], now: 0.23, sinceKey: 1.0), [.claim(.bottom)])
        XCTAssertEqual(r.update([c(2, 0.46, 0.092)], now: 0.26, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.30, sinceKey: 1.0), [])
    }

    func testBottomSwipeCancelsOnHorizontalReversalAfterArming() {
        var r = Router()
        // Forward swipe peaks at dx = +0.18, pulls back by 0.045 to +0.135 -> cancel!
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.06)], now: 0.04, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([c(1, 0.58, 0.06)], now: 0.06, sinceKey: 1.0), [])
        // Still within 0.04 pullback (0.18 - 0.15 = 0.03) -> stays armed.
        XCTAssertEqual(r.update([c(1, 0.55, 0.06)], now: 0.08, sinceKey: 1.0), [])
        // Pull back to 0.135 (0.18 - 0.135 = 0.045 >= 0.04) -> cancel immediately!
        XCTAssertEqual(r.update([c(1, 0.535, 0.06)], now: 0.10, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        // Lift emits ZERO commit.
        XCTAssertEqual(r.update([], now: 0.14, sinceKey: 1.0), [])

        // Backward swipe pulls back past threshold (currentAlong drops below 0.06) -> cancel immediately!
        XCTAssertEqual(r.update([c(2, 0.60, 0.06)], now: 0.3, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.47, 0.06)], now: 0.34, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: false)])
        XCTAssertEqual(r.update([c(2, 0.545, 0.06)], now: 0.38, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.42, sinceKey: 1.0), [])
    }

    func testBottomClaimThenReturnWithoutArmingDoesNotCommitOrTap() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.06)], now: 0.03, sinceKey: 1.0), [.claim(.bottom)])
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.08, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0, clicked: true), [])
    }

    func testBottomPhysicalClickHeldAndCornerPrecedenceTaps() {
        var r = Router()
        // Physical click held > 250ms in bottom row fires tap once on lift.
        XCTAssertEqual(r.update([c(1, 0.02, 0.05)], now: 1.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 1.45, sinceKey: 1.0, clicked: true), [.tap(.bottom, x: 0.02)])

        // Corner tap in top-right corner fires .top (not .right).
        XCTAssertEqual(r.update([c(2, 0.98, 0.92)], now: 2.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 2.08, sinceKey: 1.0), [.tap(.top, x: 0.98)])

        // Physical click on bottom followed by armed swipe commits swipe once, does not tap.
        XCTAssertEqual(r.update([c(3, 0.40, 0.05)], now: 3.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(3, 0.54, 0.05)], now: 3.1, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([], now: 3.4, sinceKey: 1.0, clicked: true), [.swipeCommit(forward: true)])
    }

    func testBottomSecondFingerAfterArmingCancelsWithZeroCommit() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.40, 0.05)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.05)], now: 0.04, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: true)])
        XCTAssertEqual(r.update([c(1, 0.54, 0.05), c(2, 0.50, 0.50)], now: 0.06, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.65, 0.05)], now: 0.08, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0, clicked: true), [])
        XCTAssertEqual(r.phase, .idle)
    }

    // MARK: - Left / Right Sliders (Commit-on-Lift & Veer-Cancel)

    func testLeftSliderPreviewsAllowsOvershootCorrectionAndCommitsOnLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 1.0), [])
        // Small vertical move below 0.03 does not claim.
        XCTAssertEqual(r.update([c(1, 0.02, 0.42)], now: 0.02, sinceKey: 1.0), [])
        XCTAssertFalse(r.pointerClaimed)
        // Cross 0.03 with steep angle -> claim.
        XCTAssertEqual(r.update([c(1, 0.025, 0.44)], now: 0.04, sinceKey: 1.0), [.claim(.left)])
        XCTAssertTrue(r.pointerClaimed)
        // Moving up and then down along same edge emits preview deltas (step = 0.06).
        XCTAssertEqual(r.update([c(1, 0.025, 0.565)], now: 0.08, sinceKey: 1.0), [.sliderPreview(.left, deltaSteps: 2)])
        XCTAssertEqual(r.update([c(1, 0.025, 0.495)], now: 0.12, sinceKey: 1.0), [.sliderPreview(.left, deltaSteps: -1)])
        // Clean lift inside edge corridor commits once.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [.sliderCommit(.left)])
        XCTAssertFalse(r.pointerClaimed)
    }

    func testSliderClaimWithoutStepsDoesNotCommitOnLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.44)], now: 0.03, sinceKey: 1.0), [.claim(.left)])
        XCTAssertEqual(r.update([], now: 0.08, sinceKey: 1.0), [])
    }

    func testLeftAndRightSliderVeerOutOfCorridorCancelsWithZeroCommit() {
        var r = Router()
        // Left edge: exceeds corridor x > side + 0.05 (0.12).
        XCTAssertEqual(r.update([c(1, 0.06, 0.40)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.06, 0.44)], now: 0.03, sinceKey: 1.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(1, 0.06, 0.51)], now: 0.06, sinceKey: 1.0), [.sliderPreview(.left, deltaSteps: 1)])
        XCTAssertEqual(r.update([c(1, 0.125, 0.51)], now: 0.09, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0), [])

        // Left edge: abs(x - claimX) >= 0.05 cancels even while x <= side + 0.05!
        XCTAssertEqual(r.update([c(2, 0.01, 0.40)], now: 0.2, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.01, 0.44)], now: 0.23, sinceKey: 1.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(2, 0.01, 0.51)], now: 0.26, sinceKey: 1.0), [.sliderPreview(.left, deltaSteps: 1)])
        // x = 0.065 <= 0.12, but abs(0.065 - 0.01) = 0.055 >= 0.05 -> cancel!
        XCTAssertEqual(r.update([c(2, 0.065, 0.51)], now: 0.29, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.32, sinceKey: 1.0), [])

        // Right edge: exceeds corridor x < 1 - side - 0.05 (0.88).
        XCTAssertEqual(r.update([c(3, 0.94, 0.40)], now: 0.4, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(3, 0.94, 0.44)], now: 0.43, sinceKey: 1.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(3, 0.94, 0.51)], now: 0.46, sinceKey: 1.0), [.sliderPreview(.right, deltaSteps: 1)])
        XCTAssertEqual(r.update([c(3, 0.875, 0.51)], now: 0.49, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.52, sinceKey: 1.0), [])

        // Right edge: abs(x - claimX) >= 0.05 cancels even while x >= 1 - side - 0.05!
        XCTAssertEqual(r.update([c(4, 0.99, 0.40)], now: 0.6, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(4, 0.99, 0.44)], now: 0.63, sinceKey: 1.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(4, 0.99, 0.51)], now: 0.66, sinceKey: 1.0), [.sliderPreview(.right, deltaSteps: 1)])
        XCTAssertEqual(r.update([c(4, 0.935, 0.51)], now: 0.69, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.72, sinceKey: 1.0), [])
    }

    func testRightSliderCommitsOnCleanLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.98, 0.50)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.98, 0.54)], now: 0.03, sinceKey: 1.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(1, 0.98, 0.47)], now: 0.06, sinceKey: 1.0), [.sliderPreview(.right, deltaSteps: -1)])
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0), [.sliderCommit(.right)])
    }

    func testRightSliderOvershootAndSameFrameVeerCancelEmitsNoPreview() {
        var r = Router()
        // Overshoot correction (up then down inside corridor) commits on clean lift.
        XCTAssertEqual(r.update([c(1, 0.98, 0.40)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.98, 0.44)], now: 0.03, sinceKey: 1.0), [.claim(.right)])
        XCTAssertEqual(r.update([c(1, 0.98, 0.565)], now: 0.06, sinceKey: 1.0), [.sliderPreview(.right, deltaSteps: 2)])
        XCTAssertEqual(r.update([c(1, 0.98, 0.495)], now: 0.09, sinceKey: 1.0), [.sliderPreview(.right, deltaSteps: -1)])
        // Veering inward while also moving >= 1 step vertically emits ONLY [.cancel] (no preview step).
        XCTAssertEqual(r.update([c(1, 0.87, 0.65)], now: 0.12, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [])
    }

    func testLeftSliderSecondFingerAfterPreviewStepsCancelsWithZeroCommit() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.02, 0.44)], now: 0.03, sinceKey: 1.0), [.claim(.left)])
        XCTAssertEqual(r.update([c(1, 0.02, 0.51)], now: 0.06, sinceKey: 1.0), [.sliderPreview(.left, deltaSteps: 1)])
        XCTAssertEqual(r.update([c(1, 0.02, 0.51), c(2, 0.50, 0.50)], now: 0.08, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.02, 0.70)], now: 0.10, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .idle)
    }

    func testBottomSwipeExactArmThresholdAndPullbackCancel() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.44, 0.06)], now: 0.02, sinceKey: 1.0), [.claim(.bottom)])
        // dx = 0.119 < 0.12 -> not armed yet.
        XCTAssertEqual(r.update([c(1, 0.519, 0.06)], now: 0.04, sinceKey: 1.0), [])
        // dx = 0.125 >= 0.12 -> arms forward (no commit while down).
        XCTAssertEqual(r.update([c(1, 0.525, 0.06)], now: 0.06, sinceKey: 1.0), [.swipeArmed(forward: true)])
        // Lift with no pullback -> commits once.
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0), [.swipeCommit(forward: true)])

        // Pullback past 0.04 from exact peak cancels immediately.
        XCTAssertEqual(r.update([c(2, 0.40, 0.06)], now: 0.20, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.54, 0.06)], now: 0.24, sinceKey: 1.0), [.claim(.bottom), .swipeArmed(forward: true)])
        // dx = 0.095 -> pullback = 0.14 - 0.095 = 0.045 >= 0.04 -> cancel!
        XCTAssertEqual(r.update([c(2, 0.495, 0.06)], now: 0.28, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .cancelled)
        XCTAssertEqual(r.update([], now: 0.30, sinceKey: 1.0), [])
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
        XCTAssertEqual(r.update([c(1, 0.02, 0.50)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.055, 0.51)], now: 0.03, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.05, sinceKey: 1.0), [])

        // Right edge diagonal drag (abs(dy) <= 1.5 * abs(dx)) releases to macOS.
        XCTAssertEqual(r.update([c(2, 0.98, 0.50)], now: 0.1, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.95, 0.54)], now: 0.13, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [])

        // Bottom edge vertical drag releases to macOS.
        XCTAssertEqual(r.update([c(3, 0.50, 0.05)], now: 0.2, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(3, 0.51, 0.085)], now: 0.23, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([], now: 0.25, sinceKey: 1.0), [])
    }

    func testBottomDiagonalDragFailsRatioCheckAndCancels() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.05)], now: 0.0, sinceKey: 1.0), [])
        // dx = 0.04, dy = 0.035 -> 0.04 <= 1.5 * 0.035 (0.0525) -> cross-axis cancel.
        XCTAssertEqual(r.update([c(1, 0.54, 0.085)], now: 0.03, sinceKey: 1.0), [])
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
