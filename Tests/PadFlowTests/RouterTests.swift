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
        XCTAssertEqual(r.update([c(1, 0.98, 0.54)], now: 0.04, sinceKey: 1.0), [.claim])
        XCTAssertTrue(r.pointerClaimed)

        // Second finger touches down on opposite side -> cancel immediately and release pointer.
        XCTAssertEqual(r.update([c(1, 0.98, 0.54), c(2, 0.10, 0.50)], now: 0.06, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Lifting the second finger does not re-claim the first.
        XCTAssertEqual(r.update([c(1, 0.98, 0.70)], now: 0.10, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)

        // Empty frame returns to idle.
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
        XCTAssertEqual(r.update([c(1, 0.02, 0.55)], now: 0.04, sinceKey: 1.0), [.claim])
        XCTAssertEqual(r.update([c(2, 0.02, 0.55)], now: 0.05, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .ignored)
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
        XCTAssertEqual(r.update(frame2, now: 0.05, sinceKey: 1.0), [.claim])
        XCTAssertTrue(r.pointerClaimed)

        let frame3 = filter([
            RawTouch(key: 1, x: 0.50, y: 0.25, state: 4, major: 26.0),
            RawTouch(key: 2, x: 0.02, y: 0.60, state: 4, major: 9.5)
        ])
        XCTAssertEqual(r.update(frame3, now: 0.10, sinceKey: 1.0), [.step(.left, 1)])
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
        XCTAssertEqual(r.update([c(1, 0.525, 0.92)], now: 0.05, sinceKey: 1.0), [])
        XCTAssertEqual(r.phase, .ignored)
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0, clicked: true), [])
    }

    // MARK: - Bottom Tap vs Horizontal Swipe / Seek Steps

    func testBottomShortTapFiresTapNotSwipe() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.72, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.725, 0.06)], now: 0.05, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0), [.tap(.bottom, x: 0.72)])
    }

    func testBottomHorizontalSwipeForwardAndBackward() {
        var r = Router()
        // Forward swipe
        XCTAssertEqual(r.update([c(1, 0.40, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.435, 0.06)], now: 0.03, sinceKey: 1.0), [.claim])
        XCTAssertTrue(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.53, 0.06)], now: 0.08, sinceKey: 1.0), [.swipe(forward: true)])
        // Further movement does not fire a second swipe.
        XCTAssertEqual(r.update([c(1, 0.65, 0.06)], now: 0.12, sinceKey: 1.0), [])
        // Lift does not fire a tap.
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [])

        // Backward swipe
        XCTAssertEqual(r.update([c(2, 0.60, 0.06)], now: 0.3, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(2, 0.48, 0.06)], now: 0.35, sinceKey: 1.0), [.claim, .swipe(forward: false)])
        XCTAssertEqual(r.update([], now: 0.40, sinceKey: 1.0), [])
    }

    func testBottomSeekStepMode() {
        var r = Router(bottomStep: 0.055, bottomEmitsSteps: true)
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.535, 0.06)], now: 0.03, sinceKey: 1.0), [.claim])
        XCTAssertEqual(r.update([c(1, 0.595, 0.06)], now: 0.06, sinceKey: 1.0), [.step(.bottom, 1)])
        XCTAssertEqual(r.update([c(1, 0.480, 0.06)], now: 0.10, sinceKey: 1.0), [.step(.bottom, -2)])
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [])
    }

    func testBottomClaimThenReturnDoesNotTapOnLift() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.06)], now: 0.03, sinceKey: 1.0), [.claim])
        XCTAssertEqual(r.update([c(1, 0.50, 0.06)], now: 0.08, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.10, sinceKey: 1.0), [])
    }

    func testBottomPhysicalClickHeldAndCornerPrecedenceTaps() {
        var r = Router()
        // Physical click held > 250ms in bottom row fires tap once on lift.
        XCTAssertEqual(r.update([c(1, 0.02, 0.05)], now: 1.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 1.45, sinceKey: 1.0, clicked: true), [.tap(.bottom, x: 0.02)])

        // Corner tap in top-right corner fires .top (not .right).
        XCTAssertEqual(r.update([c(2, 0.98, 0.92)], now: 2.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 2.08, sinceKey: 1.0), [.tap(.top, x: 0.98)])

        // Physical click on bottom followed by swipe does not also tap on lift.
        XCTAssertEqual(r.update([c(3, 0.40, 0.05)], now: 3.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(3, 0.54, 0.05)], now: 3.1, sinceKey: 1.0), [.claim, .swipe(forward: true)])
        XCTAssertEqual(r.update([], now: 3.4, sinceKey: 1.0, clicked: true), [])
    }

    func testBottomSecondFingerAfterClaimAndSeekStepNoDoubleTap() {
        var r = Router(bottomStep: 0.055, bottomEmitsSteps: true)
        XCTAssertEqual(r.update([c(1, 0.50, 0.05)], now: 0.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(1, 0.54, 0.05)], now: 0.03, sinceKey: 1.0), [.claim])
        XCTAssertEqual(r.update([c(1, 0.54, 0.05), c(2, 0.50, 0.50)], now: 0.05, sinceKey: 1.0), [.cancel])
        XCTAssertEqual(r.phase, .passthrough)
        XCTAssertFalse(r.pointerClaimed)
        XCTAssertEqual(r.update([c(1, 0.65, 0.05)], now: 0.08, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([], now: 0.12, sinceKey: 1.0, clicked: true), [])
        XCTAssertEqual(r.phase, .idle)

        // Fresh click + step drag in seekArrows mode emits step only, no tap on lift.
        XCTAssertEqual(r.update([c(3, 0.50, 0.05)], now: 1.0, sinceKey: 1.0), [])
        XCTAssertEqual(r.update([c(3, 0.54, 0.05)], now: 1.03, sinceKey: 1.0), [.claim])
        XCTAssertEqual(r.update([c(3, 0.60, 0.05)], now: 1.06, sinceKey: 1.0), [.step(.bottom, 1)])
        XCTAssertEqual(r.update([], now: 1.40, sinceKey: 1.0, clicked: true), [])
    }

    // MARK: - Left / Right Sliders & Cross-Axis Cancel

    func testLeftSliderClaimAndSteps() {
        var r = Router()
        XCTAssertEqual(r.update([c(1, 0.02, 0.40)], now: 0.0, sinceKey: 1.0), [])
        // Small vertical move below 0.03 does not claim.
        XCTAssertEqual(r.update([c(1, 0.02, 0.42)], now: 0.02, sinceKey: 1.0), [])
        XCTAssertFalse(r.pointerClaimed)
        // Cross 0.03 with steep angle -> claim.
        XCTAssertEqual(r.update([c(1, 0.025, 0.44)], now: 0.04, sinceKey: 1.0), [.claim])
        XCTAssertTrue(r.pointerClaimed)
        // Vertical steps (step = 0.06).
        XCTAssertEqual(r.update([c(1, 0.025, 0.505)], now: 0.08, sinceKey: 1.0), [.step(.left, 1)])
        XCTAssertEqual(r.update([c(1, 0.025, 0.38)], now: 0.12, sinceKey: 1.0), [.step(.left, -2)])
        XCTAssertEqual(r.update([], now: 0.15, sinceKey: 1.0), [])
        XCTAssertFalse(r.pointerClaimed)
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
