import XCTest
@testable import PadFlowCore

final class HapticsTests: XCTestCase {
    // MARK: - Top Buttons

    func testButtonPatternIsFixedHighIntensitySinglePulse() {
        let pattern = HapticFeedbackPolicy.button
        XCTAssertEqual(pattern.pulses.count, 1)
        XCTAssertEqual(pattern.pulses[0], HapticPulse(actuationID: 6, delayMs: 0))
    }

    // MARK: - Pulse Clamping

    func testHapticPulseClampsActuationIDAndDelay() {
        XCTAssertEqual(HapticPulse(actuationID: 1, delayMs: -10), HapticPulse(actuationID: 3, delayMs: 0))
        XCTAssertEqual(HapticPulse(actuationID: 15, delayMs: 25), HapticPulse(actuationID: 6, delayMs: 25))
    }

    // MARK: - Sliders (Brightness & Volume)

    func testSliderReturnsNilWhenUnchangedOrZeroDelta() {
        XCTAssertNil(HapticFeedbackPolicy.slider(level: 1.0, deltaSteps: 1, didChange: false))
        XCTAssertNil(HapticFeedbackPolicy.slider(level: 0.0, deltaSteps: -1, didChange: false))
        XCTAssertNil(HapticFeedbackPolicy.slider(level: 0.5, deltaSteps: 0, didChange: true))
        XCTAssertNil(HapticFeedbackPolicy.slider(level: nil, deltaSteps: 1, didChange: false))
        XCTAssertNil(HapticFeedbackPolicy.slider(level: nil, deltaSteps: 0, didChange: true))
    }

    func testSliderRampsUpWhenLevelingUpAndDownWhenLevelingDown() {
        let levelsUp: [Float] = [0.05, 0.20, 0.34, 0.55, 0.67, 0.85, 1.00]
        let idsUp = levelsUp.compactMap {
            HapticFeedbackPolicy.slider(level: $0, deltaSteps: 1, didChange: true)?.pulses.first?.actuationID
        }
        XCTAssertEqual(idsUp, [3, 3, 4, 4, 6, 6, 6])
        for i in 1..<idsUp.count {
            XCTAssertGreaterThanOrEqual(idsUp[i], idsUp[i - 1], "Expected non-decreasing intensity while leveling up")
        }

        let levelsDown = Array(levelsUp.reversed())
        let idsDown = levelsDown.compactMap {
            HapticFeedbackPolicy.slider(level: $0, deltaSteps: -1, didChange: true)?.pulses.first?.actuationID
        }
        XCTAssertEqual(idsDown, [6, 6, 6, 4, 4, 3, 3])
        for i in 1..<idsDown.count {
            XCTAssertLessThanOrEqual(idsDown[i], idsDown[i - 1], "Expected non-increasing intensity while leveling down")
        }
    }

    func testSliderBoundariesAndNonFiniteFallback() {
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: -0.5), 3)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: 0.0), 3)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: 0.339), 3)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: 0.34), 4)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: 0.669), 4)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: 0.67), 6)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: 1.5), 6)
        XCTAssertEqual(HapticFeedbackPolicy.sliderActuationID(forNormalizedLevel: .nan), 3)

        // Nil or non-finite level falls back to step direction.
        XCTAssertEqual(
            HapticFeedbackPolicy.slider(level: nil, deltaSteps: 1, didChange: true)?.pulses,
            [HapticPulse(actuationID: 4, delayMs: 0)]
        )
        XCTAssertEqual(
            HapticFeedbackPolicy.slider(level: nil, deltaSteps: -1, didChange: true)?.pulses,
            [HapticPulse(actuationID: 3, delayMs: 0)]
        )
        XCTAssertEqual(
            HapticFeedbackPolicy.slider(level: .nan, deltaSteps: 1, didChange: true)?.pulses,
            [HapticPulse(actuationID: 4, delayMs: 0)]
        )
        XCTAssertEqual(
            HapticFeedbackPolicy.slider(level: .infinity, deltaSteps: -1, didChange: true)?.pulses,
            [HapticPulse(actuationID: 3, delayMs: 0)]
        )
    }

    // MARK: - Bottom Swipe

    func testSwipeArmedIsInstantHighFrequencyBurst() {
        let armed = HapticFeedbackPolicy.swipeArmed
        XCTAssertEqual(armed.pulses.count, 4)
        XCTAssertEqual(armed.pulses[0].delayMs, 0, "First pulse must fire instantaneously")
        for i in 1..<armed.pulses.count {
            let gap = armed.pulses[i].delayMs - armed.pulses[i - 1].delayMs
            XCTAssertGreaterThan(gap, 0)
            XCTAssertLessThanOrEqual(gap, 20, "Swipe burst gaps must stay high-frequency (<= 20 ms)")
        }
        XCTAssertEqual(armed.pulses.last!.delayMs, 45)
        XCTAssertEqual(HapticFeedbackPolicy.swipeCommit.pulses, [HapticPulse(actuationID: 6, delayMs: 0)])
    }

    // MARK: - Seek Chain (Skipping Seconds)

    func testSeekReturnsNilForZeroSeconds() {
        XCTAssertNil(HapticFeedbackPolicy.seek(signedTotalSeconds: 0))
    }

    func testSeekEscalatesSymmetricallyWithSecondsAndCapsCleanly() {
        let expected: [(Int, [HapticPulse])] = [
            (5, [HapticPulse(actuationID: 3, delayMs: 0)]),
            (10, [HapticPulse(actuationID: 4, delayMs: 0)]),
            (15, [HapticPulse(actuationID: 6, delayMs: 0)]),
            (20, [HapticPulse(actuationID: 6, delayMs: 0), HapticPulse(actuationID: 4, delayMs: 28)]),
            (25, [HapticPulse(actuationID: 6, delayMs: 0), HapticPulse(actuationID: 6, delayMs: 28)]),
            (60, [HapticPulse(actuationID: 6, delayMs: 0), HapticPulse(actuationID: 6, delayMs: 28)]),
        ]

        var prevScore = 0
        for (seconds, pulses) in expected {
            let fwd = HapticFeedbackPolicy.seek(signedTotalSeconds: seconds)
            let back = HapticFeedbackPolicy.seek(signedTotalSeconds: -seconds)
            XCTAssertEqual(fwd?.pulses, pulses)
            XCTAssertEqual(back?.pulses, pulses, "Backward seek must match forward seek intensity")

            let score = pulses.reduce(0) { $0 + Int($1.actuationID) }
            if seconds <= 25 {
                XCTAssertGreaterThan(score, prevScore, "Intensity must strictly increase up to ±25s")
            } else {
                XCTAssertEqual(score, prevScore, "Intensity must cap cleanly beyond ±25s")
            }
            prevScore = score
        }
    }
}
