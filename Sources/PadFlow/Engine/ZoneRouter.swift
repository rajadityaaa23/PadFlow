import AppKit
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

enum ActivityKind: Equatable, Sendable {
    case brightness
    case volume
    case media
    case action
    case warning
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
    @Published private(set) var brightnessDisplayName: String?
    @Published private(set) var volumeLevel: Float?
    @Published private(set) var isMuted = false
    @Published private(set) var transientMenuIcon: String?
    @Published private(set) var liveActivityIcon: String?
    @Published private(set) var liveActivityText: String?
    @Published private(set) var liveActivityKind: ActivityKind = .action
    @Published private(set) var bottomPulseText: String?
    @Published private(set) var bottomDirection: Int = 0        // -1 left, +1 right, 0 idle
    @Published private(set) var bottomArmedDirection: Int = 0   // -1 armed Prev, +1 armed Next, 0 none
    @Published private(set) var bottomHoverSide: Int = 0        // -1 left half, +1 right half, 0 none
    @Published private(set) var statusMessage: String?
    @Published private(set) var cancelledMessage: String?

    private static let transientIconDuration: Duration = .seconds(3.0)

    private var activeDeviceID: UInt64 = 0
    private var isClaimed = false
    private var trackingSliderZone = false

    private var brightnessDisplayID: CGDirectDisplayID?
    private var volumeDeviceID: AudioDeviceID?

    private var seekChain = SeekChain(doubleTapToSeek: true)
    private var mediaFeedbackSeq: Int = 0
    private var transientActivitySeq: Int = 0
    private var mediaEpoch: UInt64 = 0
    private var flashClearWorkItem: DispatchWorkItem?
    private var bottomClearWorkItem: DispatchWorkItem?
    private var statusClearWorkItem: DispatchWorkItem?
    private var cancelledClearWorkItem: DispatchWorkItem?
    private var transientClearTask: Task<Void, Never>?
    private var settingsCancellable: AnyCancellable?

    private init() {
        settingsCancellable = PadSettings.shared.$hudMode.sink { [weak self] _ in
            Task { @MainActor in
                self?.syncHUDVisibility()
            }
        }
    }

    func refreshLevels() {
        let info = DisplayBrightness.shared.currentBrightnessInfo
        brightnessLevel = info.value
        brightnessTarget = info.target
        brightnessDisplayName = Self.displayName(for: info.displayID)
        volumeLevel = AudioController.shared.volume
        isMuted = AudioController.shared.isMuted ?? false
    }

    func setBrightnessFromUI(_ value: Float, on explicitDisplayID: CGDirectDisplayID? = nil) {
        let clamped = max(0.0, min(1.0, value))
        let targetDisplayID = explicitDisplayID ?? DisplayBrightness.shared.currentBrightnessInfo.displayID
        let prev = brightnessLevel ?? clamped
        let res = DisplayBrightness.shared.setBrightness(target: clamped, on: targetDisplayID)
        brightnessLevel = res.value ?? brightnessLevel
        brightnessTarget = res.target
        brightnessDisplayName = Self.displayName(for: targetDisplayID)
        let label = brightnessLevel.map { "Brightness \(Int(($0 * 100).rounded()))%" } ?? "Brightness (\(res.target.rawValue))"
        let increasing = clamped > prev || (clamped == prev && clamped > 0.005)
        showTransientActivity(icon: increasing ? "sun.max.fill" : "sun.min.fill", text: label, kind: .brightness)
    }

    func setVolumeFromUI(_ value: Float) {
        let clamped = max(0.0, min(1.0, value))
        let prev = volumeLevel ?? clamped
        let shouldUnmute = isMuted && clamped > 0.001
        let res = AudioController.shared.applyVolume(
            clamped,
            explicitMute: shouldUnmute ? false : nil
        )
        if let v = res.value {
            volumeLevel = v
        } else if res.didChange {
            volumeLevel = clamped
        }
        isMuted = AudioController.shared.isMuted ?? (shouldUnmute ? false : isMuted)
        let label = isMuted ? "Muted" : (volumeLevel.map { "Volume \(Int(($0 * 100).rounded()))%" } ?? "Volume")
        let increasing = clamped > prev || (clamped == prev && clamped > 0.005)
        let icon = Self.volumeMenuIcon(level: volumeLevel, increasing: increasing, muted: isMuted)
        showTransientActivity(icon: icon, text: label, kind: .volume)
    }

    func toggleMuteFromUI() {
        let mutedNow = AudioController.shared.toggleMute() ?? !isMuted
        isMuted = mutedNow
        if let v = AudioController.shared.volume {
            volumeLevel = v
        }
        showTransientActivity(
            icon: mutedNow ? "speaker.slash.fill" : "speaker.wave.2.fill",
            text: mutedNow ? "Muted" : "Unmuted",
            kind: .volume
        )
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
        clearTransientActivity()
        activeZone = .none
        hoveredButtonIndex = nil
        flashedButtonIndex = nil
        fineControl = false
        isPassthrough = false
        isClaimed = false
        trackingSliderZone = false
        brightnessDisplayID = nil
        volumeDeviceID = nil
        bottomPulseText = nil
        bottomDirection = 0
        bottomArmedDirection = 0
        bottomHoverSide = 0
        statusMessage = nil
        cancelledMessage = nil
        activeDeviceID = 0
        HapticEngine.shared.cancelPendingPulses()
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
                HapticEngine.shared.cancelPendingPulses()
                let wasSliderZone = trackingSliderZone || activeZone == .leftBrightness || activeZone == .rightVolume
                let hadActiveGesture = isClaimed
                    || activeZone != .none
                    || bottomArmedDirection != 0
                    || hoveredButtonIndex != nil
                brightnessDisplayID = nil
                volumeDeviceID = nil
                seekChain.end()
                isClaimed = false
                trackingSliderZone = false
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
                    if !wasSliderZone && (hadActiveGesture || dispatch.isCancelled) {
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
                    brightnessDisplayID = info.displayID
                    brightnessLevel = info.value
                    brightnessTarget = info.target
                    brightnessDisplayName = Self.displayName(for: info.displayID)
                case .right:
                    seekChain.end()
                    activeZone = .rightVolume
                    volumeDeviceID = AudioController.shared.activeDeviceID
                    volumeLevel = AudioController.shared.volume
                    isMuted = AudioController.shared.isMuted ?? false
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

            case let .step(zone, deltaSteps):
                handleSliderStep(zone: zone, count: deltaSteps)

            case let .swipeArmed(forward):
                clearTransientMessages()
                bottomClearWorkItem?.cancel()
                bottomClearWorkItem = nil
                bottomArmedDirection = forward ? 1 : -1
                bottomDirection = forward ? 1 : -1
                bottomPulseText = forward ? "Release for Next ⏭" : "Release for Prev ⏮"
                HapticEngine.shared.play(HapticFeedbackPolicy.swipeArmed, deviceID: activeDeviceID)

            case let .swipeCommit(forward):
                handledCommitOrStatus = true
                bottomArmedDirection = 0
                seekChain.end()
                mediaLog.info("[b] bottom-classified gesture=swipe-commit dir=\(forward ? "right" : "left", privacy: .public)")
                triggerSkip(forward: forward, source: "bottomSwipe")
                HapticEngine.shared.play(HapticFeedbackPolicy.swipeCommit, deviceID: activeDeviceID)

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
            trackingSliderZone = (zone == .left || zone == .right)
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
            trackingSliderZone = false
            fineControl = false
            hoveredButtonIndex = nil
            bottomHoverSide = 0
            if !handledCommitOrStatus {
                bottomArmedDirection = 0
            }
            if !handledCancel {
                brightnessDisplayID = nil
                volumeDeviceID = nil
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

    // MARK: - Live Sliders (Exempt from Commit-on-Lift / Veer-Cancel)

    private func handleSliderStep(zone: Zone, count: Int) {
        guard count != 0 else { return }

        let flags = CGEventSource.flagsState(.hidSystemState)
        let fine = flags.contains(.maskShift) && flags.contains(.maskAlternate)
        fineControl = fine
        let stepDelta = Float(count) * (fine ? Self.verticalDeltaPerStep * 0.25 : Self.verticalDeltaPerStep)

        switch zone {
        case .left:
            let res = DisplayBrightness.shared.stepBrightness(delta: stepDelta, on: brightnessDisplayID)
            brightnessLevel = res.value ?? brightnessLevel
            brightnessTarget = res.target
            if let displayID = brightnessDisplayID {
                brightnessDisplayName = Self.displayName(for: displayID)
            }
            if let pattern = HapticFeedbackPolicy.slider(level: res.value, deltaSteps: count, didChange: res.didChange) {
                HapticEngine.shared.play(pattern, deviceID: activeDeviceID)
            }
            let icon = count >= 0 ? "sun.max.fill" : "sun.min.fill"
            let label = brightnessLevel.map { "Brightness \(Int(($0 * 100).rounded()))%" } ?? "Brightness (\(res.target.rawValue))"
            showTransientActivity(icon: icon, text: label, kind: .brightness)

        case .right:
            let res = AudioController.shared.stepVolume(delta: stepDelta, on: volumeDeviceID)
            if let v = res.value { volumeLevel = v }
            if let m = AudioController.shared.isMuted { isMuted = m }
            if let pattern = HapticFeedbackPolicy.slider(level: res.value, deltaSteps: count, didChange: res.didChange) {
                HapticEngine.shared.play(pattern, deviceID: activeDeviceID)
            }
            let icon = Self.volumeMenuIcon(level: volumeLevel, increasing: count >= 0, muted: isMuted)
            let label = isMuted ? "Muted" : (volumeLevel.map { "Volume \(Int(($0 * 100).rounded()))%" } ?? (count >= 0 ? "Volume Up" : "Volume Down"))
            showTransientActivity(icon: icon, text: label, kind: .volume)

        case .top, .bottom:
            break
        }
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
        let pillLabel = forward ? "Forward +\(mag)s" : "Back −\(mag)s"
        let icon = Self.seekMenuIcon(signedSeconds: step.signedTotal)
        mediaFeedbackSeq &+= 1
        let seq = mediaFeedbackSeq
        let epoch = mediaEpoch
        mediaLog.info("[c] actuator-called target=mediaRemoteSeek chainID=\(step.id) seekDelta=\(step.signedTotal) seq=\(seq) source=\(source, privacy: .public)")
        pulseBottom(text: label, direction: dir, duration: 0.55)
        let activitySeq = showTransientActivity(icon: icon, text: pillLabel, kind: .media)
        if let pattern = HapticFeedbackPolicy.seek(signedTotalSeconds: step.signedTotal) {
            HapticEngine.shared.play(pattern, deviceID: activeDeviceID)
        }

        Task { [weak self] in
            let outcome = await MediaRemoteController.shared.seek(
                epoch: epoch,
                chainID: step.id,
                signedTotalSeconds: step.signedTotal,
                requestSeq: seq
            )
            await MainActor.run {
                self?.applyMediaOutcome(outcome, seq: seq, direction: dir, fallbackIcon: icon, activitySeq: activitySeq)
            }
        }
    }

    private func triggerSkip(forward: Bool, source: String) {
        mediaFeedbackSeq &+= 1
        let seq = mediaFeedbackSeq
        let epoch = mediaEpoch
        let dir = forward ? 1 : -1
        let optimistic = forward ? "Next" : "Prev"
        let icon = forward ? "forward.end.fill" : "backward.end.fill"
        mediaLog.info("[c] actuator-called target=\(forward ? "nextTrack" : "previousTrack", privacy: .public) seq=\(seq) source=\(source, privacy: .public)")
        pulseBottom(text: optimistic, direction: dir, duration: 0.50)
        let activitySeq = showTransientActivity(
            icon: icon,
            text: forward ? "Next Track" : "Previous Track",
            kind: .media
        )

        Task { [weak self] in
            let outcome = await MediaRemoteController.shared.skip(epoch: epoch, seq: seq, forward: forward)
            await MainActor.run {
                self?.applyMediaOutcome(outcome, seq: seq, direction: dir, fallbackIcon: icon, activitySeq: activitySeq)
            }
        }
    }

    private func applyMediaOutcome(
        _ outcome: MediaRemoteOutcome,
        seq: Int,
        direction: Int,
        fallbackIcon: String,
        activitySeq: Int
    ) {
        guard seq == mediaFeedbackSeq else { return }
        switch outcome {
        case .noActiveMedia:
            pulseBottom(text: "No active media", direction: direction, duration: 0.90)
            if activitySeq == transientActivitySeq {
                showTransientActivity(icon: fallbackIcon, text: "No active media", kind: .warning)
            }
        case let .unavailable(label):
            pulseBottom(text: label, direction: direction, duration: 0.90)
            if activitySeq == transientActivitySeq {
                showTransientActivity(icon: fallbackIcon, text: label, kind: .warning)
            }
        case .ok, .droppedStale, .cancelled:
            break
        }
    }

    private func fireTopButton(_ index: Int) {
        HapticEngine.shared.play(HapticFeedbackPolicy.button, deviceID: activeDeviceID)
        flashButton(index)

        let config = buttonConfig(at: index)
        let displayName = config.label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? config.action.defaultLabel
            : config.label

        switch config.action {
        case .notes:
            SyntheticEvents.openNotes()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .notes, muted: isMuted), text: displayName, kind: .action)
        case .screenshot:
            SyntheticEvents.screenshotInteractive()
            showStatus("\(displayName) (⇧⌘4)")
            showTransientActivity(icon: Self.menuIcon(for: .screenshot, muted: isMuted), text: displayName, kind: .action)
        case .playPause:
            mediaLog.info("[c] actuator-called target=playPause source=topButton")
            SyntheticEvents.playPause()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .playPause, muted: isMuted), text: "Play / Pause", kind: .media)
        case .mute:
            if let muted = AudioController.shared.toggleMute() {
                isMuted = muted
                showStatus(muted ? "\(displayName): On" : "\(displayName): Off")
            } else {
                isMuted.toggle()
                showStatus("\(displayName) toggled")
            }
            if let v = AudioController.shared.volume {
                volumeLevel = v
            }
            showTransientActivity(
                icon: Self.menuIcon(for: .mute, muted: isMuted),
                text: isMuted ? "Muted" : "Unmuted",
                kind: .volume
            )
        case .missionControl:
            SyntheticEvents.missionControl()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .missionControl, muted: isMuted), text: displayName, kind: .action)
        case .lockScreen:
            SyntheticEvents.lockScreen()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .lockScreen, muted: isMuted), text: displayName, kind: .action)
        case .copy:
            SyntheticEvents.copy()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .copy, muted: isMuted), text: displayName, kind: .action)
        case .paste:
            SyntheticEvents.paste()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .paste, muted: isMuted), text: displayName, kind: .action)
        case .undo:
            SyntheticEvents.undo()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .undo, muted: isMuted), text: displayName, kind: .action)
        case .spotlight:
            SyntheticEvents.spotlight()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .spotlight, muted: isMuted), text: displayName, kind: .action)
        case .nextTrack:
            mediaLog.info("[c] actuator-called target=nextTrack source=topButton")
            SyntheticEvents.nextTrack()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .nextTrack, muted: isMuted), text: "Next Track", kind: .media)
        case .previousTrack:
            mediaLog.info("[c] actuator-called target=previousTrack source=topButton")
            SyntheticEvents.previousTrack()
            showStatus(displayName)
            showTransientActivity(icon: Self.menuIcon(for: .previousTrack, muted: isMuted), text: "Previous Track", kind: .media)
        }
    }

    // MARK: - Transient Menu Bar Icon & Activity Pill (3.0s, zero polling)

    @discardableResult
    private func showTransientActivity(icon: String, text: String, kind: ActivityKind) -> Int {
        guard PadSettings.shared.isEnabled else { return transientActivitySeq }
        transientActivitySeq &+= 1
        transientClearTask?.cancel()
        transientMenuIcon = icon
        liveActivityIcon = icon
        liveActivityText = text
        liveActivityKind = kind
        transientClearTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: Self.transientIconDuration)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.clearTransientActivity()
        }
        return transientActivitySeq
    }

    private func clearTransientActivity() {
        transientClearTask?.cancel()
        transientClearTask = nil
        transientMenuIcon = nil
        liveActivityIcon = nil
        liveActivityText = nil
        liveActivityKind = .action
    }

    static func volumeMenuIcon(level: Float?, increasing: Bool, muted: Bool) -> String {
        if muted { return "speaker.slash.fill" }
        if increasing {
            return (level ?? 1.0) >= 0.66 ? "speaker.wave.3.fill" : "speaker.wave.2.fill"
        }
        return "speaker.wave.1.fill"
    }

    static func seekMenuIcon(signedSeconds: Int) -> String {
        let mag = abs(signedSeconds)
        if signedSeconds >= 0 {
            switch mag {
            case 5: return "goforward.5"
            case 10: return "goforward.10"
            case 15: return "goforward.15"
            default: return "goforward.plus"
            }
        }
        switch mag {
        case 5: return "gobackward.5"
        case 10: return "gobackward.10"
        case 15: return "gobackward.15"
        default: return "gobackward.minus"
        }
    }

    static func menuIcon(for action: TopButtonAction, muted: Bool) -> String {
        switch action {
        case .notes: return "note.text"
        case .screenshot: return "camera.viewfinder"
        case .missionControl: return "rectangle.3.group"
        case .lockScreen: return "lock.fill"
        case .spotlight: return "magnifyingglass"
        case .playPause: return "playpause.fill"
        case .mute: return muted ? "speaker.slash.fill" : "speaker.wave.2.fill"
        case .nextTrack: return "forward.end.fill"
        case .previousTrack: return "backward.end.fill"
        case .copy, .paste, .undo: return "sparkles"
        }
    }

    private static func displayName(for displayID: CGDirectDisplayID) -> String? {
        guard let name = NSScreen.screens.first(where: {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID) == displayID
        })?.localizedName.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else {
            return nil
        }
        return name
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
