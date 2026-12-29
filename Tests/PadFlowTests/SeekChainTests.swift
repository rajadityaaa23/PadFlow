import XCTest
@testable import PadFlowCore

final class SeekChainTests: XCTestCase {
    // MARK: - Default progression (doubleTapToSeek = true)

    func testDoubleTapForwardProgression() {
        var chain = SeekChain(doubleTapToSeek: true)

        let t1 = chain.tap(forward: true, now: 1.00)
        XCTAssertEqual(t1.id, 1)
        XCTAssertEqual(t1.signedTotal, 0)
        XCTAssertFalse(t1.changed, "Tap 1 silently arms the 450 ms window")

        let t2 = chain.tap(forward: true, now: 1.20)
        XCTAssertEqual(t2.id, 1)
        XCTAssertEqual(t2.signedTotal, 5)
        XCTAssertTrue(t2.changed)

        let t3 = chain.tap(forward: true, now: 1.40)
        XCTAssertEqual(t3.id, 1)
        XCTAssertEqual(t3.signedTotal, 10)
        XCTAssertTrue(t3.changed)

        let t4 = chain.tap(forward: true, now: 1.60)
        XCTAssertEqual(t4.id, 1)
        XCTAssertEqual(t4.signedTotal, 15)
        XCTAssertTrue(t4.changed)

        let t5 = chain.tap(forward: true, now: 1.80)
        XCTAssertEqual(t5.id, 1)
        XCTAssertEqual(t5.signedTotal, 20)
        XCTAssertTrue(t5.changed)
    }

    func testDoubleTapBackwardProgression() {
        var chain = SeekChain(doubleTapToSeek: true)

        let results = [0.0, 0.2, 0.4, 0.6, 0.8].map { chain.tap(forward: false, now: $0) }
        XCTAssertEqual(results.map(\.signedTotal), [0, -5, -10, -15, -20])
        XCTAssertEqual(results.map(\.changed), [false, true, true, true, true])
        XCTAssertTrue(results.allSatisfy { $0.id == 1 })
    }

    // MARK: - Linear mode (doubleTapToSeek = false)

    func testLinearModeProgressionFromTap1() {
        var chain = SeekChain(doubleTapToSeek: false)

        let fwd = [10.0, 10.2, 10.4, 10.6, 10.8].map { chain.tap(forward: true, now: $0) }
        XCTAssertEqual(fwd.map(\.signedTotal), [5, 10, 15, 20, 25])
        XCTAssertEqual(fwd.map(\.changed), [true, true, true, true, true])
        XCTAssertTrue(fwd.allSatisfy { $0.id == 1 })

        let back = [11.0, 11.2, 11.4, 11.6, 11.8].map { chain.tap(forward: false, now: $0) }
        XCTAssertEqual(back.map(\.signedTotal), [-5, -10, -15, -20, -25])
        XCTAssertEqual(back.map(\.changed), [true, true, true, true, true])
        XCTAssertTrue(back.allSatisfy { $0.id == 2 })
    }

    // MARK: - Resets

    func testSideFlipResetsChainAndIncrementsID() {
        var chain = SeekChain(doubleTapToSeek: true)

        let a1 = chain.tap(forward: true, now: 5.00)
        XCTAssertEqual(a1.signedTotal, 0)
        XCTAssertFalse(a1.changed)
        _ = chain.tap(forward: true, now: 5.20)
        let a3 = chain.tap(forward: true, now: 5.40)
        XCTAssertEqual(a3.id, a1.id)
        XCTAssertEqual(a3.signedTotal, 10)
        XCTAssertTrue(a3.changed)

        let b1 = chain.tap(forward: false, now: 5.50)
        XCTAssertEqual(b1.id, a1.id + 1)
        XCTAssertEqual(b1.signedTotal, 0)
        XCTAssertFalse(b1.changed)

        let b2 = chain.tap(forward: false, now: 5.65)
        XCTAssertEqual(b2.id, b1.id)
        XCTAssertEqual(b2.signedTotal, -5)
        XCTAssertTrue(b2.changed)
    }

    func testTimeoutBoundaryAt450ms() {
        var chain = SeekChain(doubleTapToSeek: true)

        let t1 = chain.tap(forward: true, now: 10.000)
        XCTAssertEqual(t1.signedTotal, 0)
        XCTAssertFalse(t1.changed)
        // Exact 0.450s delta stays in chain.
        let t2 = chain.tap(forward: true, now: 10.450)
        XCTAssertEqual(t2.id, t1.id)
        XCTAssertEqual(t2.signedTotal, 5)
        XCTAssertTrue(t2.changed)

        // 0.451s delta (> 0.45) starts a new chain (back to silent arm).
        let t3 = chain.tap(forward: true, now: 10.901)
        XCTAssertEqual(t3.id, t1.id + 1)
        XCTAssertEqual(t3.signedTotal, 0)
        XCTAssertFalse(t3.changed)

        // Linear mode resets to +5s after > 450 ms pause.
        var linear = SeekChain(doubleTapToSeek: false)
        let l1 = linear.tap(forward: true, now: 20.000)
        let l2 = linear.tap(forward: true, now: 20.450)
        XCTAssertEqual(l2.id, l1.id)
        XCTAssertEqual(l2.signedTotal, 10)
        let l3 = linear.tap(forward: true, now: 20.901)
        XCTAssertEqual(l3.id, l1.id + 1)
        XCTAssertEqual(l3.signedTotal, 5)
        XCTAssertTrue(l3.changed)
    }

    func testSwipeEndResetsChainImmediatelyEvenAtZeroTime() {
        var chain = SeekChain(doubleTapToSeek: true)

        let t1 = chain.tap(forward: true, now: 0.0)
        XCTAssertEqual(t1.id, 1)
        XCTAssertEqual(t1.signedTotal, 0)
        XCTAssertFalse(t1.changed)
        let t2 = chain.tap(forward: true, now: 0.0)
        XCTAssertEqual(t2.id, 1)
        XCTAssertEqual(t2.signedTotal, 5)
        XCTAssertTrue(t2.changed)

        chain.end()
        XCTAssertEqual(chain.total, 0)

        // Same timestamp after swipe end still starts a brand-new chain at (0, false).
        let t3 = chain.tap(forward: true, now: 0.0)
        XCTAssertEqual(t3.id, 2)
        XCTAssertEqual(t3.signedTotal, 0)
        XCTAssertFalse(t3.changed)

        // Switching mode after end() immediately follows the new progression.
        chain.end()
        chain.doubleTapToSeek = false
        let t4 = chain.tap(forward: false, now: 0.1)
        XCTAssertEqual(t4.id, 3)
        XCTAssertEqual(t4.signedTotal, -5)
        XCTAssertTrue(t4.changed)
    }

    // MARK: - SeekMath Base & Clamping

    func testEffectiveRateHandlesMissingPlaybackRateForSpotify() {
        XCTAssertEqual(SeekMath.effectiveRate(playing: true, playbackRate: nil), 1.0)
        XCTAssertEqual(SeekMath.effectiveRate(playing: true, playbackRate: 0.0), 1.0)
        XCTAssertEqual(SeekMath.effectiveRate(playing: true, playbackRate: 1.5), 1.5)
        XCTAssertEqual(SeekMath.effectiveRate(playing: false, playbackRate: 1.0), 0.0)
        XCTAssertEqual(SeekMath.effectiveRate(playing: false, playbackRate: nil), 0.0)
    }

    func testCaptureBaseMicrosAdvancesWhenPlayingWithoutPlaybackRate() {
        let base = SeekMath.captureBaseMicros(
            elapsedTimeMicros: 30_000_000,
            elapsedTimeNowMicros: 30_000_000, // simulates stale MediaRemote --now when rate is nil
            timestampEpochMicros: 1_000_000_000,
            durationMicros: 180_000_000,
            playing: true,
            playbackRate: nil,
            captureEpochSeconds: 1_004.5
        )
        XCTAssertNotNil(base)
        XCTAssertEqual(base!, 34_500_000, accuracy: 1.0)
    }

    func testCaptureBaseMicrosDoesNotAdvanceWhenPaused() {
        let base = SeekMath.captureBaseMicros(
            elapsedTimeMicros: 30_000_000,
            elapsedTimeNowMicros: 35_000_000,
            timestampEpochMicros: 1_000_000_000,
            durationMicros: 180_000_000,
            playing: false,
            playbackRate: 0,
            captureEpochSeconds: 1_050.0
        )
        XCTAssertEqual(base, 30_000_000)
    }

    func testCaptureBaseMicrosClampsAndFallsBackGracefully() {
        // Fallback to elapsedTimeNowMicros when elapsedTimeMicros is nil.
        let fallback = SeekMath.captureBaseMicros(
            elapsedTimeMicros: nil,
            elapsedTimeNowMicros: 12_000_000,
            timestampEpochMicros: nil,
            durationMicros: 60_000_000,
            playing: true,
            playbackRate: 1.0,
            captureEpochSeconds: 2_000.0
        )
        XCTAssertEqual(fallback, 12_000_000)

        // Returns nil when neither elapsed key is present.
        XCTAssertNil(SeekMath.captureBaseMicros(
            elapsedTimeMicros: nil,
            elapsedTimeNowMicros: nil,
            timestampEpochMicros: 1_000_000_000,
            durationMicros: 60_000_000,
            playing: true,
            playbackRate: 1.0,
            captureEpochSeconds: 1_005.0
        ))
    }

    func testComputeTargetMicrosClampingAndPlaybackSpeed() {
        // Normal playing advance at 1.0x.
        let normal = SeekMath.computeTargetMicros(
            baseMicros: 40_000_000,
            elapsedSinceCaptureSeconds: 0.4,
            rate: 1.0,
            signedTotalSeconds: 10,
            durationMicros: 120_000_000
        )
        XCTAssertEqual(normal, 50_400_000)

        // Playing at 2.0x speed.
        let fast = SeekMath.computeTargetMicros(
            baseMicros: 40_000_000,
            elapsedSinceCaptureSeconds: 0.5,
            rate: 2.0,
            signedTotalSeconds: 5,
            durationMicros: 120_000_000
        )
        XCTAssertEqual(fast, 46_000_000)

        // Clamp lower bound to 1 microsecond.
        let lower = SeekMath.computeTargetMicros(
            baseMicros: 2_000_000,
            elapsedSinceCaptureSeconds: 0.0,
            rate: 0.0,
            signedTotalSeconds: -10,
            durationMicros: 120_000_000
        )
        XCTAssertEqual(lower, 1)

        // Clamp upper bound to duration - 1s.
        let upper = SeekMath.computeTargetMicros(
            baseMicros: 118_000_000,
            elapsedSinceCaptureSeconds: 0.0,
            rate: 1.0,
            signedTotalSeconds: 5,
            durationMicros: 120_000_000
        )
        XCTAssertEqual(upper, 119_000_000)

        // Very short media (< 1s duration) clamps safely to 1.
        let shortTrack = SeekMath.computeTargetMicros(
            baseMicros: 200_000,
            elapsedSinceCaptureSeconds: 0.0,
            rate: 0.0,
            signedTotalSeconds: 5,
            durationMicros: 500_000
        )
        XCTAssertEqual(shortTrack, 1)

        // Missing duration (live/unknown) clamps only lower bound, NOT upper bound to 1!
        let unknownDuration = SeekMath.computeTargetMicros(
            baseMicros: 25_000_000,
            elapsedSinceCaptureSeconds: 0.25,
            rate: 1.0,
            signedTotalSeconds: 5,
            durationMicros: nil
        )
        XCTAssertEqual(unknownDuration, 30_250_000)
    }

    func testComputeTargetMicrosHandlesNonFiniteInputs() {
        let nanTarget = SeekMath.computeTargetMicros(
            baseMicros: .nan,
            elapsedSinceCaptureSeconds: .infinity,
            rate: .nan,
            signedTotalSeconds: 5,
            durationMicros: 60_000_000
        )
        XCTAssertEqual(nanTarget, 1)
    }

    func testCaptureBaseMicrosIgnoresInvalidEpochTimestamp() {
        let zeroStamp = SeekMath.captureBaseMicros(
            elapsedTimeMicros: 30_000_000,
            elapsedTimeNowMicros: 999_999_999_999, // bogus --now derived from epoch 0
            timestampEpochMicros: 0,
            durationMicros: 180_000_000,
            playing: true,
            playbackRate: 1.0,
            captureEpochSeconds: 1_798_565_636
        )
        XCTAssertEqual(zeroStamp, 30_000_000)

        let negativeStamp = SeekMath.captureBaseMicros(
            elapsedTimeMicros: 42_000_000,
            elapsedTimeNowMicros: 999_999_999_999,
            timestampEpochMicros: -1000,
            durationMicros: nil,
            playing: true,
            playbackRate: nil,
            captureEpochSeconds: 1_798_565_636
        )
        XCTAssertEqual(negativeStamp, 42_000_000)

        let nonFiniteCapture = SeekMath.captureBaseMicros(
            elapsedTimeMicros: 12_000_000,
            elapsedTimeNowMicros: 50_000_000,
            timestampEpochMicros: 1_000_000_000,
            durationMicros: nil,
            playing: true,
            playbackRate: 1.0,
            captureEpochSeconds: .infinity
        )
        XCTAssertEqual(nonFiniteCapture, 12_000_000)
    }

    func testComputeTargetMicrosClampsHugeValuesWithoutInt64Overflow() {
        let noDuration = SeekMath.computeTargetMicros(
            baseMicros: 1e20,
            elapsedSinceCaptureSeconds: 0.0,
            rate: 1.0,
            signedTotalSeconds: 5,
            durationMicros: nil
        )
        XCTAssertEqual(noDuration, Int64(SeekMath.maxSafeMicros))

        let hugeDuration = SeekMath.computeTargetMicros(
            baseMicros: 1e20,
            elapsedSinceCaptureSeconds: 0.0,
            rate: 1.0,
            signedTotalSeconds: 5,
            durationMicros: 1e21
        )
        XCTAssertEqual(hugeDuration, Int64(SeekMath.maxSafeMicros))

        let hugeBase = SeekMath.captureBaseMicros(
            elapsedTimeMicros: 1e20,
            elapsedTimeNowMicros: nil,
            timestampEpochMicros: nil,
            durationMicros: nil,
            playing: false,
            playbackRate: 0.0,
            captureEpochSeconds: 1_000.0
        )
        XCTAssertEqual(hugeBase, SeekMath.maxSafeMicros)
    }
}
