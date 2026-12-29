import Combine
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
    @Published private(set) var cancelledButton = false
    @Published private(set) var fineControl = false
    @Published private(set) var isPassthrough = false

    @Published private(set) var brightnessLevel: Float?
    @Published private(set) var brightnessTarget: DisplayBrightness.TargetKind = .builtIn
    @Published private(set) var volumeLevel: Float?
    @Published private(set) var isMuted = false
    @Published private(set) var bottomPulseText: String?
    @Published private(set) var bottomDirection: Int = 0   // -1 left, +1 right, 0 idle
    @Published private(set) var bottomHoverSide: Int = 0   // -1 left half, +1 right half, 0 none
    @Published private(set) var statusMessage: String?

    private var activeDeviceID: UInt64 = 0
    private var isClaimed = false
    private var flashClearWorkItem: DispatchWorkItem?
    private var bottomClearWorkItem: DispatchWorkItem?
    private var statusClearWorkItem: DispatchWorkItem?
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
        activeZone = .none
        hoveredButtonIndex = nil
        flashedButtonIndex = nil
        cancelledButton = false
        fineControl = false
        isPassthrough = false
        isClaimed = false
        bottomPulseText = nil
        bottomDirection = 0
        bottomHoverSide = 0
        statusMessage = nil
        activeDeviceID = 0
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

        // Execute intents emitted by Router.
        for intent in dispatch.intents {
            switch intent {
            case .cancel:
                isClaimed = false
                fineControl = false
                hoveredButtonIndex = nil
                bottomHoverSide = 0
                activeZone = .none
                cancelledButton = false
                isPassthrough = true

            case .claim:
                isClaimed = true
                isPassthrough = false
                if let z = dispatch.trackingZone {
                    switch z {
                    case .left:
                        activeZone = .leftBrightness
                        refreshLevels()
                    case .right:
                        activeZone = .rightVolume
                        refreshLevels()
                    case .bottom:
                        activeZone = .bottomMedia
                        bottomHoverSide = dispatch.trackingX0 < 0.5 ? -1 : 1
                    case .top:
                        break
                    }
                }

            case let .step(zone, count):
                handleStep(zone: zone, count: count)

            case let .swipe(forward):
                mediaLog.info("[b] bottom-classified gesture=swipe mode=skipTrack dir=\(forward ? "right" : "left", privacy: .public)")
                if forward {
                    mediaLog.info("[c] actuator-called target=nextTrack source=bottomSwipe")
                    SyntheticEvents.nextTrack()
                    pulseBottom(text: "Next", direction: 1)
                } else {
                    mediaLog.info("[c] actuator-called target=previousTrack source=bottomSwipe")
                    SyntheticEvents.previousTrack()
                    pulseBottom(text: "Prev", direction: -1)
                }
                HapticEngine.shared.tick(deviceID: activeDeviceID)

            case let .tap(zone, x):
                switch zone {
                case .top:
                    fireTopButton(buttonIndex(for: x))
                case .bottom:
                    let gesture = dispatch.tapFromPhysicalClick ? "physical-click" : "tap-on-lift"
                    let source = dispatch.tapFromPhysicalClick ? "bottomClick" : "bottomTap"
                    mediaLog.info("[b] bottom-classified gesture=\(gesture, privacy: .public) mode=\(dispatch.bottomMode.rawValue, privacy: .public) side=\(x >= 0.5 ? "right" : "left", privacy: .public)")
                    fireBottomTap(atX: x, mode: dispatch.bottomMode, source: source)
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
                let idx = buttonIndex(for: dispatch.trackingX0)
                activeZone = .topButton(idx)
                hoveredButtonIndex = idx
                cancelledButton = false
                bottomHoverSide = 0
            case .left:
                activeZone = dispatch.trackingClaimed ? .leftBrightness : .none
                hoveredButtonIndex = nil
                bottomHoverSide = 0
            case .right:
                activeZone = dispatch.trackingClaimed ? .rightVolume : .none
                hoveredButtonIndex = nil
                bottomHoverSide = 0
            case .bottom:
                hoveredButtonIndex = nil
                if dispatch.trackingClaimed {
                    activeZone = .bottomMedia
                    bottomHoverSide = dispatch.trackingX0 < 0.5 ? -1 : 1
                } else {
                    activeZone = .none
                    bottomHoverSide = 0
                }
            }
        } else {
            isClaimed = false
            fineControl = false
            hoveredButtonIndex = nil
            bottomHoverSide = 0
            cancelledButton = false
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
        let hasTransientFeedback = flashedButtonIndex != nil || bottomPulseText != nil || statusMessage != nil
        if isClaimed || hasTopHover || hasTransientFeedback {
            FloatingHUDPanel.shared.show(mode: mode)
        } else {
            FloatingHUDPanel.shared.hide()
        }
    }

    // MARK: - Actions

    private func handleStep(zone: Zone, count: Int) {
        guard count != 0 else { return }

        switch zone {
        case .left:
            let flags = CGEventSource.flagsState(.hidSystemState)
            let fine = flags.contains(.maskShift) && flags.contains(.maskAlternate)
            fineControl = fine
            let stepDelta = Float(count) * (fine ? Self.verticalDeltaPerStep * 0.25 : Self.verticalDeltaPerStep)
            let res = DisplayBrightness.shared.stepBrightness(delta: stepDelta)
            brightnessLevel = res.value ?? brightnessLevel
            brightnessTarget = res.target
            if res.didChange {
                HapticEngine.shared.tick(deviceID: activeDeviceID)
            }

        case .right:
            let flags = CGEventSource.flagsState(.hidSystemState)
            let fine = flags.contains(.maskShift) && flags.contains(.maskAlternate)
            fineControl = fine
            let stepDelta = Float(count) * (fine ? Self.verticalDeltaPerStep * 0.25 : Self.verticalDeltaPerStep)
            let res = AudioController.shared.stepVolume(delta: stepDelta)
            if let v = res.value { volumeLevel = v }
            if let m = AudioController.shared.isMuted { isMuted = m }
            if res.didChange {
                HapticEngine.shared.tick(deviceID: activeDeviceID)
            }

        case .bottom:
            fineControl = false
            let forward = count > 0
            for _ in 0..<abs(count) {
                mediaLog.info("[b] bottom-classified gesture=drag mode=seekArrows dir=\(forward ? "right" : "left", privacy: .public)")
                if forward {
                    mediaLog.info("[c] actuator-called target=seekRight source=bottomDrag")
                    SyntheticEvents.seekRight()
                    pulseBottom(text: "Seek +", direction: 1)
                } else {
                    mediaLog.info("[c] actuator-called target=seekLeft source=bottomDrag")
                    SyntheticEvents.seekLeft()
                    pulseBottom(text: "Seek −", direction: -1)
                }
            }
            HapticEngine.shared.tick(deviceID: activeDeviceID)

        case .top:
            break
        }
    }

    private func buttonIndex(for x: Float) -> Int {
        let clamped = max(0.0, min(0.9999, x))
        return min(PadZones.topButtonCount - 1, Int(clamped * Float(PadZones.topButtonCount)))
    }

    private func buttonConfig(at index: Int) -> TopButtonConfig {
        let buttons = PadSettings.shared.topButtons
        if buttons.indices.contains(index) { return buttons[index] }
        return TopButtonConfig.defaults[max(0, min(TopButtonConfig.defaults.count - 1, index))]
    }

    private func fireBottomTap(atX x: Float, mode: BottomEdgeMode, source: String) {
        let forward = x >= 0.5
        switch mode {
        case .seekArrows:
            if forward {
                mediaLog.info("[c] actuator-called target=seekRight source=\(source, privacy: .public)")
                SyntheticEvents.seekRight()
                pulseBottom(text: "Seek +", direction: 1)
            } else {
                mediaLog.info("[c] actuator-called target=seekLeft source=\(source, privacy: .public)")
                SyntheticEvents.seekLeft()
                pulseBottom(text: "Seek −", direction: -1)
            }
        case .skipTrack:
            if forward {
                mediaLog.info("[c] actuator-called target=nextTrack source=\(source, privacy: .public)")
                SyntheticEvents.nextTrack()
                pulseBottom(text: "Next", direction: 1)
            } else {
                mediaLog.info("[c] actuator-called target=previousTrack source=\(source, privacy: .public)")
                SyntheticEvents.previousTrack()
                pulseBottom(text: "Prev", direction: -1)
            }
        }
        HapticEngine.shared.tick(deviceID: activeDeviceID)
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

    private func showStatus(_ text: String) {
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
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

    private func pulseBottom(text: String, direction: Int) {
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: work)
    }
}
