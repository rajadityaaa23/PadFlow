import Combine
import CoreAudio
import CoreGraphics
import Foundation
import os
import PadFlowCore

private let mediaLog = Logger(subsystem: "local.padflow", category: "MediaBar")

enum ActiveZone: Equatable, Sendable {
    case none
    case topButton(Int)
    case leftBrightness
    case rightVolume
    case bottomMedia
}

/// Applies pure `Router` intents onto system actuators, haptics, and live HUD state.
@MainActor
final class ZoneRouter: ObservableObject {
    static let shared = ZoneRouter()

    private static let verticalDeltaPerStep: Float = 0.050

    @Published private(set) var activeZone: ActiveZone = .none
    @Published private(set) var hoveredButtonIndex: Int?
    @Published private(set) var flashedButtonIndex: Int?
    @Published private(set) var fineControl = false
    @Published private(set) var isPassthrough = false

    @Published private(set) var brightnessLevel: Float?
    @Published private(set) var brightnessTarget: DisplayBrightness.TargetKind = .builtIn
    @Published private(set) var brightnessIsPreview = false
    @Published private(set) var volumeLevel: Float?
    @Published private(set) var volumeIsPreview = false
    @Published private(set) var isMuted = false
    @Published private(set) var bottomPulseText: String?
    @Published private(set) var bottomDirection: Int = 0        // -1 left, +1 right, 0 idle
    @Published private(set) var bottomArmedDirection: Int = 0   // -1 armed Prev, +1 armed Next, 0 none
    @Published private(set) var bottomHoverSide: Int = 0        // -1 left half, +1 right half, 0 none
    @Published private(set) var statusMessage: String?
    @Published private(set) var cancelledMessage: String?

    private var activeDeviceID: UInt64 = 0
    private var isClaimed = false

    private var brightnessBaseline: Float?
    private var brightnessDisplayID: CGDirectDisplayID?
    private var brightnessPendingDelta: Float = 0
    private var brightnessDidMutateLive = false

    private var volumeBaseline: Float?
    private var muteBaseline: Bool?
    private var volumeDeviceID: AudioDeviceID?
    private var volumePendingSteps: Int = 0
    private var volumeDidMutateLive = false

    private var seekChain = SeekChain(doubleTapToSeek: true)
    private var mediaFeedbackSeq: Int = 0
    private var mediaEpoch: UInt64 = 0
    private var flashClearWorkItem: DispatchWorkItem?
    private var bottomClearWorkItem: DispatchWorkItem?
    private var statusClearWorkItem: DispatchWorkItem?
    private var cancelledClearWorkItem: DispatchWorkItem?
    private var settingsCancellable: AnyCancellable?

    private init() {
        settingsCancellable = PadSettings.shared.$hudMode.sink { [weak self] _ in
            Task { @MainActor in
                self?.syncHUDVisibility()
            }
        }
    }

    func refreshLevels() {
        let b = DisplayBrightness.shared.currentBrightness
        brightnessLevel = b.value
        brightnessTarget = b.target
        volumeLevel = AudioController.shared.volume
        isMuted = AudioController.shared.isMuted ?? false
    }

    func reset() {
        flashClearWorkItem?.cancel()
        flashClearWorkItem = nil
        bottomClearWorkItem?.cancel()
        bottomClearWorkItem = nil
        statusClearWorkItem?.cancel()
        statusClearWorkItem = nil
        cancelledClearWorkItem?.cancel()
        cancelledClearWorkItem = nil
        activeZone = .none
        hoveredButtonIndex = nil
        flashedButtonIndex = nil
        fineControl = false
        isPassthrough = false
        isClaimed = false
        clearPendingSliders(restoreBaselineHUD: false)
        bottomPulseText = nil
        bottomDirection = 0
        bottomArmedDirection = 0
        bottomHoverSide = 0
        statusMessage = nil
        cancelledMessage = nil
        activeDeviceID = 0
        seekChain.end()
        mediaFeedbackSeq &+= 1
        mediaEpoch &+= 1
        let epoch = mediaEpoch
        Task {
            await MediaRemoteController.shared.cancelInFlight(minValidEpoch: epoch)
        }
        syncHUDVisibility()
    }

    func handle(_ dispatch: RouterDispatch) {
        guard PadSettings.shared.isEnabled else {
            reset()
            return
        }
        guard RouterOwner.shared.isCurrentGeneration(dispatch.generation) else {
            return
        }

        activeDeviceID = dispatch.activeDeviceID
        var handledCancel = false
        var handledCommitOrStatus = false

        // Execute intents emitted by Router.
        for intent in dispatch.intents {
            switch intent {
            case .cancel:
                handledCancel = true
                let hadActiveGesture = isClaimed
                    || activeZone != .none
                    || bottomArmedDirection != 0
                    || hoveredButtonIndex != nil
                revertLiveSlidersIfNeeded()
                clearPendingSliders(restoreBaselineHUD: true)
                seekChain.end()
                isClaimed = false
                fineControl = false
                hoveredButtonIndex = nil
                bottomHoverSide = 0
                bottomArmedDirection = 0
                bottomDirection = 0
                bottomPulseText = nil
                bottomClearWorkItem?.cancel()
                bottomClearWorkItem = nil
                activeZone = .none
                if dispatch.isPassthrough {
                    isPassthrough = true
                    clearTransientMessages()
                } else {
                    isPassthrough = false
                    if hadActiveGesture || dispatch.isCancelled {
                        showCancelled()
                    }
                }

            case let .claim(zone):
                isClaimed = true
                isPassthrough = false
                clearTransientMessages()
                switch zone {
                case .left:
                    seekChain.end()
                    activeZone = .leftBrightness
                    let info = DisplayBrightness.shared.currentBrightnessInfo
                    brightnessBaseline = info.value
                    brightnessDisplayID = info.displayID
                    brightnessPendingDelta = 0
                    brightnessDidMutateLive = false
                    brightnessIsPreview = PadSettings.shared.applySlidersOnLift
                    brightnessLevel = info.value
                    brightnessTarget = info.target
                case .right:
                    seekChain.end()
                    activeZone = .rightVolume
                    volumeBaseline = AudioController.shared.volume
                    muteBaseline = AudioController.shared.isMuted
                    volumeDeviceID = AudioController.shared.activeDeviceID
                    volumePendingSteps = 0
                    volumeDidMutateLive = false
                    volumeIsPreview = PadSettings.shared.applySlidersOnLift
                    volumeLevel = volumeBaseline
                    isMuted = muteBaseline ?? false
                case .bottom:
                    activeZone = .bottomMedia
                    bottomHoverSide = dispatch.trackingX0 < 0.5 ? -1 : 1
                    bottomArmedDirection = 0
                    bottomDirection = 0
                    bottomPulseText = nil
                    bottomClearWorkItem?.cancel()
                    bottomClearWorkItem = nil
                case .top:
                    break
                }

            case let .sliderPreview(zone, deltaSteps):
                handleSliderPreview(zone: zone, count: deltaSteps)

            case let .sliderCommit(zone):
                handledCommitOrStatus = true
                handleSliderCommit(zone: zone)

            case let .swipeArmed(forward):
                clearTransientMessages()
                bottomClearWorkItem?.cancel()
                bottomClearWorkItem = nil
                bottomArmedDirection = forward ? 1 : -1
                bottomDirection = forward ? 1 : -1
                bottomPulseText = forward ? "Release for Next ⏭" : "Release for Prev ⏮"
                HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)

            case let .swipeCommit(forward):
                handledCommitOrStatus = true
                bottomArmedDirection = 0
                seekChain.end()
                mediaLog.info("[b] bottom-classified gesture=swipe-commit dir=\(forward ? "right" : "left", privacy: .public)")
                triggerSkip(forward: forward, source: "bottomSwipe")
                HapticEngine.shared.tick(deviceID: activeDeviceID)

            case let .tap(zone, x):
                handledCommitOrStatus = true
                switch zone {
                case .top:
                    seekChain.end()
                    fireTopButton(Router.topButtonIndex(for: x, count: PadZones.topButtonCount))
                case .bottom:
                    let gesture = dispatch.tapFromPhysicalClick ? "physical-click" : "tap-on-lift"
                    let source = dispatch.tapFromPhysicalClick ? "bottomClick" : "bottomTap"
                    mediaLog.info("[b] bottom-classified gesture=\(gesture, privacy: .public) side=\(x >= 0.5 ? "right" : "left", privacy: .public)")
                    fireBottomTap(atX: x, source: source)
                case .left, .right:
                    break
                }
            }
        }

        // Sync live hover/tracking state when no intent replaced it.
        if let zone = dispatch.trackingZone {
            isPassthrough = false
            isClaimed = dispatch.trackingClaimed
            switch zone {
            case .top:
                clearTransientMessages()
                let idx = Router.topButtonIndex(for: dispatch.trackingX0, count: PadZones.topButtonCount)
                activeZone = .topButton(idx)
                hoveredButtonIndex = idx
                bottomHoverSide = 0
                bottomArmedDirection = 0
            case .left:
                activeZone = dispatch.trackingClaimed ? .leftBrightness : .none
                hoveredButtonIndex = nil
                bottomHoverSide = 0
                bottomArmedDirection = 0
            case .right:
                activeZone = dispatch.trackingClaimed ? .rightVolume : .none
                hoveredButtonIndex = nil
                bottomHoverSide = 0
                bottomArmedDirection = 0
            case .bottom:
                hoveredButtonIndex = nil
                if dispatch.trackingClaimed {
                    activeZone = .bottomMedia
                    bottomHoverSide = dispatch.trackingX0 < 0.5 ? -1 : 1
                } else {
                    activeZone = .none
                    bottomHoverSide = 0
                    bottomArmedDirection = 0
                }
            }
        } else {
            isClaimed = false
            fineControl = false
            hoveredButtonIndex = nil
            bottomHoverSide = 0
            if !handledCommitOrStatus {
                bottomArmedDirection = 0
            }
            if !handledCancel {
                clearPendingSliders(restoreBaselineHUD: false)
            }
            activeZone = .none
            if !dispatch.intents.contains(.cancel) {
                isPassthrough = false
            }
        }

        syncHUDVisibility()
    }

    func syncHUDVisibility() {
        let mode = PadSettings.shared.hudMode
        guard PadSettings.shared.isEnabled, mode != .hidden else {
            FloatingHUDPanel.shared.hide()
            return
        }
        let hasTopHover: Bool = {
            if case .topButton = activeZone { return true }
            return false
        }()
        let hasTransientFeedback = flashedButtonIndex != nil
            || bottomPulseText != nil
            || statusMessage != nil
            || cancelledMessage != nil
        if isClaimed || hasTopHover || hasTransientFeedback {
            FloatingHUDPanel.shared.show(mode: mode)
        } else {
            FloatingHUDPanel.shared.hide()
        }
    }

    // MARK: - Sliders (Commit-on-Lift default + Live-with-Revert optional)

    private func handleSliderPreview(zone: Zone, count: Int) {
        guard count != 0 else { return }

        let flags = CGEventSource.flagsState(.hidSystemState)
        let fine = flags.contains(.maskShift) && flags.contains(.maskAlternate)
        fineControl = fine
        let stepDelta = Float(count) * (fine ? Self.verticalDeltaPerStep * 0.25 : Self.verticalDeltaPerStep)
        let commitOnLift = PadSettings.shared.applySlidersOnLift

        switch zone {
        case .left:
            if commitOnLift && !brightnessDidMutateLive {
                brightnessIsPreview = true
                if let baseline = brightnessBaseline {
                    let prev = brightnessLevel ?? baseline
                    let next = max(0.0, min(1.0, prev + stepDelta))
                    let changed = abs(next - prev) > 0.0005
                    brightnessLevel = next
                    brightnessPendingDelta = next - baseline
                    if changed {
                        HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)
                    }
                } else {
                    brightnessPendingDelta += stepDelta
                    HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)
                }
            } else {
                brightnessIsPreview = false
                let res = DisplayBrightness.shared.stepBrightness(delta: stepDelta, on: brightnessDisplayID)
                brightnessLevel = res.value ?? brightnessLevel
                brightnessTarget = res.target
                if res.didChange {
                    brightnessDidMutateLive = true
                    HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)
                }
            }

        case .right:
            if commitOnLift && !volumeDidMutateLive {
                volumeIsPreview = true
                volumePendingSteps += count
                if let baseline = volumeBaseline {
                    let prev = volumeLevel ?? baseline
                    let next = max(0.0, min(1.0, prev + stepDelta))
                    let changed = abs(next - prev) > 0.0005
                    volumeLevel = next
                    if next > baseline && muteBaseline == true {
                        isMuted = false
                    } else if next <= baseline, let muteBaseline {
                        isMuted = muteBaseline
                    }
                    if changed {
                        HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)
                    }
                } else {
                    HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)
                }
            } else {
                volumeIsPreview = false
                let res = AudioController.shared.stepVolume(delta: stepDelta, on: volumeDeviceID)
                if let v = res.value { volumeLevel = v }
                if let m = AudioController.shared.isMuted { isMuted = m }
                if res.didChange {
                    volumeDidMutateLive = true
                    HapticEngine.shared.tick(deviceID: activeDeviceID, actuationID: 3)
                }
            }

        case .top, .bottom:
            break
        }
    }

    private func handleSliderCommit(zone: Zone) {
        switch zone {
        case .left:
            if !brightnessDidMutateLive {
                if let baseline = brightnessBaseline, let target = brightnessLevel {
                    if abs(target - baseline) > 0.0005 {
                        let res = DisplayBrightness.shared.setBrightness(target: target, on: brightnessDisplayID)
                        let finalValue = res.value ?? target
                        brightnessLevel = finalValue
                        brightnessTarget = res.target
                        showStatus("Brightness \(Int((finalValue * 100).rounded()))%", duration: 0.55)
                    }
                } else if abs(brightnessPendingDelta) > 0.0005 {
                    let res = DisplayBrightness.shared.stepBrightness(delta: brightnessPendingDelta, on: brightnessDisplayID)
                    brightnessLevel = res.value ?? brightnessLevel
                    brightnessTarget = res.target
                    if let v = res.value {
                        showStatus("Brightness \(Int((v * 100).rounded()))%", duration: 0.55)
                    }
                }
            }
            clearLeftSliderState(restoreBaselineHUD: false)

        case .right:
            if !volumeDidMutateLive {
                if let baseline = volumeBaseline, let target = volumeLevel {
                    if abs(target - baseline) > 0.0005 {
                        let res = AudioController.shared.applyVolume(
                            target,
                            on: volumeDeviceID,
                            unmuteIfRaising: target > baseline
                        )
                        let finalValue = res.value ?? target
                        volumeLevel = finalValue
                        let mutedNow = AudioController.shared.isMuted ?? isMuted
                        isMuted = mutedNow
                        let pct = Int((finalValue * 100).rounded())
                        showStatus(mutedNow ? "Volume \(pct)% (Muted)" : "Volume \(pct)%", duration: 0.55)
                    }
                } else if volumePendingSteps != 0 {
                    let singleDelta: Float = volumePendingSteps > 0 ? Self.verticalDeltaPerStep : -Self.verticalDeltaPerStep
                    for _ in 0..<abs(volumePendingSteps) {
                        _ = AudioController.shared.stepVolume(delta: singleDelta, on: volumeDeviceID)
                    }
                    volumeLevel = AudioController.shared.volume
                    if let m = AudioController.shared.isMuted { isMuted = m }
                }
            }
            clearRightSliderState(restoreBaselineHUD: false)

        case .top, .bottom:
            break
        }
    }

    private func revertLiveSlidersIfNeeded() {
        if brightnessDidMutateLive, let baseline = brightnessBaseline {
            let res = DisplayBrightness.shared.setBrightness(target: baseline, on: brightnessDisplayID)
            brightnessLevel = res.value ?? baseline
            brightnessTarget = res.target
        }
        if volumeDidMutateLive, let baseline = volumeBaseline {
            let res = AudioController.shared.applyVolume(
                baseline,
                on: volumeDeviceID,
                explicitMute: muteBaseline
            )
            volumeLevel = res.value ?? baseline
            if let muteBaseline {
                isMuted = muteBaseline
            } else if let m = AudioController.shared.isMuted {
                isMuted = m
            }
        }
    }

    private func clearPendingSliders(restoreBaselineHUD: Bool) {
        clearLeftSliderState(restoreBaselineHUD: restoreBaselineHUD)
        clearRightSliderState(restoreBaselineHUD: restoreBaselineHUD)
    }

    private func clearLeftSliderState(restoreBaselineHUD: Bool) {
        if restoreBaselineHUD, let baseline = brightnessBaseline {
            brightnessLevel = baseline
        }
        brightnessIsPreview = false
        brightnessBaseline = nil
        brightnessDisplayID = nil
        brightnessPendingDelta = 0
        brightnessDidMutateLive = false
    }

    private func clearRightSliderState(restoreBaselineHUD: Bool) {
        if restoreBaselineHUD {
            if let baseline = volumeBaseline {
                volumeLevel = baseline
            }
            if let muteBaseline {
                isMuted = muteBaseline
            }
        }
        volumeIsPreview = false
        volumeBaseline = nil
        muteBaseline = nil
        volumeDeviceID = nil
        volumePendingSteps = 0
        volumeDidMutateLive = false
    }

    // MARK: - Buttons & Media

    private func buttonConfig(at index: Int) -> TopButtonConfig {
        let buttons = PadSettings.shared.topButtons
        if buttons.indices.contains(index) { return buttons[index] }
        return TopButtonConfig.defaults[max(0, min(TopButtonConfig.defaults.count - 1, index))]
    }

    private func fireBottomTap(atX x: Float, source: String) {
        let forward = x >= 0.5
        let desiredDoubleTap = PadSettings.shared.doubleTapToSeek
        if seekChain.doubleTapToSeek != desiredDoubleTap {
            seekChain.end()
            seekChain.doubleTapToSeek = desiredDoubleTap
        }
        let step = seekChain.tap(forward: forward, now: ProcessInfo.processInfo.systemUptime)
        let dir = forward ? 1 : -1

        if !step.changed {
            // Tap 1 in double-tap mode silently arms the 450 ms same-side window
            // without calling MediaRemoteController or spawning perl.
            mediaLog.info("[c] seek-chain-armed chainID=\(step.id) side=\(forward ? "right" : "left", privacy: .public) source=\(source, privacy: .public)")
            return
        }

        let mag = abs(step.signedTotal)
        let label = forward ? "+\(mag)s" : "−\(mag)s"
        mediaFeedbackSeq &+= 1
        let seq = mediaFeedbackSeq
        let epoch = mediaEpoch
        mediaLog.info("[c] actuator-called target=mediaRemoteSeek chainID=\(step.id) seekDelta=\(step.signedTotal) seq=\(seq) source=\(source, privacy: .public)")
        pulseBottom(text: label, direction: dir, duration: 0.55)
        HapticEngine.shared.tick(deviceID: activeDeviceID)

        Task { [weak self] in
            let outcome = await MediaRemoteController.shared.seek(
                epoch: epoch,
                chainID: step.id,
                signedTotalSeconds: step.signedTotal,
                requestSeq: seq
            )
            await MainActor.run {
                self?.applyMediaOutcome(outcome, seq: seq, direction: dir)
            }
        }
    }

    private func triggerSkip(forward: Bool, source: String) {
        mediaFeedbackSeq &+= 1
        let seq = mediaFeedbackSeq
        let epoch = mediaEpoch
        let dir = forward ? 1 : -1
        let optimistic = forward ? "Next" : "Prev"
        mediaLog.info("[c] actuator-called target=\(forward ? "nextTrack" : "previousTrack", privacy: .public) seq=\(seq) source=\(source, privacy: .public)")
        pulseBottom(text: optimistic, direction: dir, duration: 0.50)

        Task { [weak self] in
            let outcome = await MediaRemoteController.shared.skip(epoch: epoch, seq: seq, forward: forward)
            await MainActor.run {
                self?.applyMediaOutcome(outcome, seq: seq, direction: dir)
            }
        }
    }

    private func applyMediaOutcome(_ outcome: MediaRemoteOutcome, seq: Int, direction: Int) {
        guard seq == mediaFeedbackSeq else { return }
        switch outcome {
        case .noActiveMedia:
            pulseBottom(text: "No active media", direction: direction, duration: 0.90)
        case let .unavailable(label):
            pulseBottom(text: label, direction: direction, duration: 0.90)
        case .ok, .droppedStale, .cancelled:
            break
        }
    }

    private func fireTopButton(_ index: Int) {
        HapticEngine.shared.tick(deviceID: activeDeviceID)
        flashButton(index)

        let config = buttonConfig(at: index)
        let displayName = config.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? config.action.defaultLabel
            : config.label

        switch config.action {
        case .notes:
            SyntheticEvents.openNotes()
            showStatus(displayName)
        case .screenshot:
            SyntheticEvents.screenshotInteractive()
            showStatus("\(displayName) (⇧⌘4)")
        case .showDesktop:
            SyntheticEvents.showDesktop()
            showStatus(displayName)
        case .playPause:
            mediaLog.info("[c] actuator-called target=playPause source=topButton")
            SyntheticEvents.playPause()
            showStatus(displayName)
        case .mute:
            if let muted = AudioController.shared.toggleMute() {
                isMuted = muted
                showStatus(muted ? "\(displayName): On" : "\(displayName): Off")
            } else {
                isMuted.toggle()
                showStatus("\(displayName) toggled")
            }
        case .missionControl:
            SyntheticEvents.missionControl()
            showStatus(displayName)
        case .lockScreen:
            SyntheticEvents.lockScreen()
            showStatus(displayName)
        case .copy:
            SyntheticEvents.copy()
            showStatus(displayName)
        case .paste:
            SyntheticEvents.paste()
            showStatus(displayName)
        case .undo:
            SyntheticEvents.undo()
            showStatus(displayName)
        case .spotlight:
            SyntheticEvents.spotlight()
            showStatus(displayName)
        case .nextTrack:
            mediaLog.info("[c] actuator-called target=nextTrack source=topButton")
            SyntheticEvents.nextTrack()
            showStatus(displayName)
        case .previousTrack:
            mediaLog.info("[c] actuator-called target=previousTrack source=topButton")
            SyntheticEvents.previousTrack()
            showStatus(displayName)
        }
    }

    private func clearTransientMessages() {
        statusClearWorkItem?.cancel()
        statusClearWorkItem = nil
        statusMessage = nil
        cancelledClearWorkItem?.cancel()
        cancelledClearWorkItem = nil
        cancelledMessage = nil
    }

    private func showCancelled(duration: TimeInterval = 0.60) {
        statusClearWorkItem?.cancel()
        statusClearWorkItem = nil
        statusMessage = nil
        cancelledClearWorkItem?.cancel()
        cancelledMessage = "Cancelled"
        syncHUDVisibility()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.cancelledMessage = nil
                self?.syncHUDVisibility()
            }
        }
        cancelledClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func showStatus(_ text: String, duration: TimeInterval = 0.9) {
        cancelledClearWorkItem?.cancel()
        cancelledClearWorkItem = nil
        cancelledMessage = nil
        statusClearWorkItem?.cancel()
        statusMessage = text
        syncHUDVisibility()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.statusMessage = nil
                self?.syncHUDVisibility()
            }
        }
        statusClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }

    private func flashButton(_ index: Int) {
        flashClearWorkItem?.cancel()
        flashedButtonIndex = index
        syncHUDVisibility()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.flashedButtonIndex = nil
                self?.syncHUDVisibility()
            }
        }
        flashClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    private func pulseBottom(text: String, direction: Int, duration: TimeInterval = 0.45) {
        cancelledClearWorkItem?.cancel()
        cancelledClearWorkItem = nil
        cancelledMessage = nil
        bottomClearWorkItem?.cancel()
        bottomPulseText = text
        bottomDirection = direction
        syncHUDVisibility()
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.bottomPulseText = nil
                self?.bottomDirection = 0
                self?.syncHUDVisibility()
            }
        }
        bottomClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
