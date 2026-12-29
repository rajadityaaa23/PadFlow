import Combine
import Foundation
import os

private let mediaLog = Logger(subsystem: "local.padflow", category: "MediaBar")

enum ActiveZone: Equatable, Sendable {
    case none
    case topButton(Int)
    case leftBrightness
    case rightVolume
    case bottomMedia
    case center
}

/// Snapshot passed from SessionStateMachine (MT thread) onto @MainActor ZoneRouter.
struct TouchControlEvent: Sendable {
    enum Kind: Sendable {
        case began(deviceID: UInt64, id: Int32, x: Float, y: Float)
        case moved(deviceID: UInt64, id: Int32, x: Float, y: Float)
        case ended
        case cancelled // passthrough (2+ fingers) or device reset
    }
    let kind: Kind
}

/// Owns zone locking, corner precedence, top-row click/tap deduplication,
/// bottom-bar tap + drag handling, slider accumulators (with deadzone & 4× Fine Control),
/// and live HUD state.
@MainActor
final class ZoneRouter: ObservableObject {
    static let shared = ZoneRouter()

    // Base normalized travel per slider step (at sliderSensitivity = 1.0).
    private static let verticalTravelPerStep: Float = 0.040
    private static let verticalDeltaPerStep: Float = 0.050
    private static let seekTravelPerStep: Float = 0.055
    private static let skipSwipeThreshold: Float = 0.140

    @Published private(set) var isTriggerDown = false
    @Published private(set) var isPassthrough = false
    @Published private(set) var activeZone: ActiveZone = .none
    @Published private(set) var hoveredButtonIndex: Int?
    @Published private(set) var flashedButtonIndex: Int?
    @Published private(set) var cancelledButton = false
    @Published private(set) var fineControl = false

    @Published private(set) var brightnessLevel: Float?
    @Published private(set) var brightnessTarget: DisplayBrightness.TargetKind = .builtIn
    @Published private(set) var volumeLevel: Float?
    @Published private(set) var isMuted = false
    @Published private(set) var bottomPulseText: String?
    @Published private(set) var bottomDirection: Int = 0   // -1 left, +1 right, 0 idle (fired flash)
    @Published private(set) var bottomHoverSide: Int = 0   // -1 left half, +1 right half, 0 none
    @Published private(set) var statusMessage: String?

    private var startX: Float = 0
    private var startY: Float = 0
    private var lastAxisPos: Float = 0
    private var accumulated: Float = 0
    private var pastDeadzone = false
    private var activeDeviceID: UInt64 = 0
    private var activeTouchID: Int32 = -1

    private var initialButtonIndex: Int?
    private var buttonFiredThisTouch = false
    private var skipFiredThisTouch = false
    private var bottomDraggedThisTouch = false
    private var bottomTapFiredThisTouch = false
    private var loggedCenterSlidIntoBottom = false

    private var flashClearWorkItem: DispatchWorkItem?
    private var bottomClearWorkItem: DispatchWorkItem?
    private var statusClearWorkItem: DispatchWorkItem?

    private var settingsCancellable: AnyCancellable?

    private init() {
        refreshLevels()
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

    func setTrigger(_ down: Bool) {
        isTriggerDown = down
        isPassthrough = false
        clearActiveTouch()
        if down {
            refreshLevels()
            statusMessage = nil
        } else {
            fineControl = false
            flashedButtonIndex = nil
            bottomPulseText = nil
            bottomDirection = 0
            statusMessage = nil
            flashClearWorkItem?.cancel()
            bottomClearWorkItem?.cancel()
            statusClearWorkItem?.cancel()
        }
        syncHUDVisibility()
    }

    func setFineControl(_ active: Bool) {
        if fineControl != active {
            fineControl = active
        }
    }

    func setPassthrough(_ active: Bool) {
        isPassthrough = active
        if active {
            clearActiveTouch()
            statusMessage = "Passthrough (2+ fingers)"
        } else if statusMessage == "Passthrough (2+ fingers)" {
            statusMessage = nil
        }
        syncHUDVisibility()
    }

    func handle(_ event: TouchControlEvent) {
        guard isTriggerDown else { return }
        switch event.kind {
        case let .began(deviceID, id, x, y):
            beginTouch(deviceID: deviceID, id: id, x: x, y: y)
        case let .moved(deviceID, id, x, y):
            guard deviceID == activeDeviceID, id == activeTouchID else { return }
            moveTouch(x: x, y: y)
        case .ended:
            endTouch()
        case .cancelled:
            clearActiveTouch()
        }
    }

    /// Invoked by EventTapInterceptor on leftMouseDown in a reserved zone.
    /// Fires either a top-row button or a bottom-bar tap (<< / >>).
    @discardableResult
    func handlePhysicalClick() -> Bool {
        guard isTriggerDown else { return false }
        switch activeZone {
        case let .topButton(index):
            guard !cancelledButton, !buttonFiredThisTouch else { return false }
            fireTopButton(index)
            return true
        case .bottomMedia:
            guard !bottomDraggedThisTouch, !skipFiredThisTouch, !bottomTapFiredThisTouch else { return false }
            mediaLog.info("[b] bottom-classified gesture=physical-click mode=\(PadSettings.shared.bottomEdgeMode.rawValue, privacy: .public) side=\(self.startX >= 0.5 ? "right" : "left", privacy: .public)")
            fireBottomTap(atX: startX, source: "bottomClick")
            return true
        default:
            return false
        }
    }

    func syncHUDVisibility() {
        let mode = PadSettings.shared.hudMode
        if isTriggerDown && mode != .hidden {
            FloatingHUDPanel.shared.show(mode: mode)
        } else {
            FloatingHUDPanel.shared.hide()
        }
    }

    // MARK: - Zone Geometry (approved corner precedence)

    private func zoneFor(x: Float, y: Float) -> ActiveZone {
        // Top row wins top-left & top-right corners.
        if y >= (1.0 - PadZones.topRowHeight) {
            return .topButton(buttonIndex(for: x))
        }
        // Left & right vertical sliders win bottom-left & bottom-right corners.
        if x < PadZones.edgeWidth {
            return .leftBrightness
        }
        if x > (1.0 - PadZones.edgeWidth) {
            return .rightVolume
        }
        if y < PadSettings.shared.bottomEdgeHeight {
            return .bottomMedia
        }
        return .center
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

    // MARK: - Touch Lifecycle

    private func beginTouch(deviceID: UInt64, id: Int32, x: Float, y: Float) {
        isPassthrough = false
        activeDeviceID = deviceID
        activeTouchID = id
        startX = x
        startY = y
        accumulated = 0
        pastDeadzone = false
        buttonFiredThisTouch = false
        skipFiredThisTouch = false
        bottomDraggedThisTouch = false
        bottomTapFiredThisTouch = false
        loggedCenterSlidIntoBottom = false
        cancelledButton = false
        statusMessage = nil

        let zone = zoneFor(x: x, y: y)
        activeZone = zone

        switch zone {
        case let .topButton(idx):
            initialButtonIndex = idx
            hoveredButtonIndex = idx
            bottomHoverSide = 0
        case .leftBrightness, .rightVolume:
            initialButtonIndex = nil
            hoveredButtonIndex = nil
            bottomHoverSide = 0
            lastAxisPos = y
            refreshLevels()
            if y < PadSettings.shared.bottomEdgeHeight {
                mediaLog.info("[a] bottom-corner-precedence capturedBy=\(zone == .leftBrightness ? "leftBrightness" : "rightVolume", privacy: .public)")
            }
        case .bottomMedia:
            initialButtonIndex = nil
            hoveredButtonIndex = nil
            bottomHoverSide = x < 0.5 ? -1 : 1
            lastAxisPos = x
            mediaLog.info("[a] bottom-zone-enter mode=\(PadSettings.shared.bottomEdgeMode.rawValue, privacy: .public) side=\(x < 0.5 ? "left" : "right", privacy: .public)")
        case .center, .none:
            initialButtonIndex = nil
            hoveredButtonIndex = nil
            bottomHoverSide = 0
        }
    }

    private func moveTouch(x: Float, y: Float) {
        let deadzone = SessionStateMachine.shared.tapDeadzone
        let sensitivity = max(0.5, min(2.5, PadSettings.shared.sliderSensitivity))

        switch activeZone {
        case .topButton:
            guard let initial = initialButtonIndex else { return }
            let insideTopRow = y >= (1.0 - PadZones.topRowHeight - 0.03)
            let currentIdx = buttonIndex(for: x)
            if !insideTopRow || currentIdx != initial {
                cancelledButton = true
                hoveredButtonIndex = insideTopRow ? currentIdx : nil
            } else if !cancelledButton {
                hoveredButtonIndex = initial
            }

        case .leftBrightness:
            if !pastDeadzone {
                guard abs(y - startY) >= deadzone else { return }
                pastDeadzone = true
                lastAxisPos = startY
            }
            let deltaY = y - lastAxisPos
            lastAxisPos = y
            accumulated += deltaY

            let travel = Self.verticalTravelPerStep / sensitivity
            let valueStep = fineControl ? (Self.verticalDeltaPerStep * 0.25) : Self.verticalDeltaPerStep
            while abs(accumulated) >= travel {
                let sign: Float = accumulated > 0 ? 1.0 : -1.0
                accumulated -= sign * travel
                let res = DisplayBrightness.shared.stepBrightness(delta: sign * valueStep)
                brightnessLevel = res.value ?? brightnessLevel
                brightnessTarget = res.target
                if res.didChange {
                    HapticEngine.shared.tick(deviceID: activeDeviceID)
                }
            }

        case .rightVolume:
            if !pastDeadzone {
                guard abs(y - startY) >= deadzone else { return }
                pastDeadzone = true
                lastAxisPos = startY
            }
            let deltaY = y - lastAxisPos
            lastAxisPos = y
            accumulated += deltaY

            let travel = Self.verticalTravelPerStep / sensitivity
            let valueStep = fineControl ? (Self.verticalDeltaPerStep * 0.25) : Self.verticalDeltaPerStep
            while abs(accumulated) >= travel {
                let sign: Float = accumulated > 0 ? 1.0 : -1.0
                accumulated -= sign * travel
                let res = AudioController.shared.stepVolume(delta: sign * valueStep)
                if let v = res.value { volumeLevel = v }
                if let m = AudioController.shared.isMuted { isMuted = m }
                if res.didChange {
                    HapticEngine.shared.tick(deviceID: activeDeviceID)
                }
            }

        case .bottomMedia:
            bottomHoverSide = x < 0.5 ? -1 : 1
            switch PadSettings.shared.bottomEdgeMode {
            case .seekArrows:
                if !pastDeadzone {
                    guard abs(x - startX) >= deadzone else { return }
                    pastDeadzone = true
                    lastAxisPos = startX
                }
                let deltaX = x - lastAxisPos
                lastAxisPos = x
                accumulated += deltaX

                // For discrete arrow keys, Fine Control requires 4x drag distance per tick for precision.
                let fineMultiplier: Float = fineControl ? 4.0 : 1.0
                let travel = (Self.seekTravelPerStep * fineMultiplier) / sensitivity
                while abs(accumulated) >= travel {
                    bottomDraggedThisTouch = true
                    let forward = accumulated > 0
                    accumulated -= (forward ? 1.0 : -1.0) * travel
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
                    HapticEngine.shared.tick(deviceID: activeDeviceID)
                }

            case .skipTrack:
                guard !skipFiredThisTouch else { return }
                let dx = x - startX
                if abs(dx) >= Self.skipSwipeThreshold {
                    bottomDraggedThisTouch = true
                    skipFiredThisTouch = true
                    mediaLog.info("[b] bottom-classified gesture=swipe mode=skipTrack dir=\(dx > 0 ? "right" : "left", privacy: .public)")
                    if dx > 0 {
                        mediaLog.info("[c] actuator-called target=nextTrack source=bottomSwipe")
                        SyntheticEvents.nextTrack()
                        pulseBottom(text: "Next", direction: 1)
                    } else {
                        mediaLog.info("[c] actuator-called target=previousTrack source=bottomSwipe")
                        SyntheticEvents.previousTrack()
                        pulseBottom(text: "Prev", direction: -1)
                    }
                    HapticEngine.shared.tick(deviceID: activeDeviceID)
                }
            }

        case .center:
            if !loggedCenterSlidIntoBottom && y < PadSettings.shared.bottomEdgeHeight {
                loggedCenterSlidIntoBottom = true
                mediaLog.info("[a] edge-start-lock-drop startedIn=center slidInto=bottomMedia side=\(x < 0.5 ? "left" : "right", privacy: .public)")
            }

        case .none:
            break
        }
    }

    private func endTouch() {
        switch activeZone {
        case let .topButton(index):
            if !cancelledButton, !buttonFiredThisTouch {
                fireTopButton(index)
            }
        case .bottomMedia:
            if !bottomDraggedThisTouch, !skipFiredThisTouch, !bottomTapFiredThisTouch {
                mediaLog.info("[b] bottom-classified gesture=tap-on-lift mode=\(PadSettings.shared.bottomEdgeMode.rawValue, privacy: .public) side=\(self.startX >= 0.5 ? "right" : "left", privacy: .public)")
                fireBottomTap(atX: startX, source: "bottomTap")
            } else {
                mediaLog.debug("[b] bottom-lift-noop dragged=\(self.bottomDraggedThisTouch) skipFired=\(self.skipFiredThisTouch) tapFired=\(self.bottomTapFiredThisTouch)")
            }
        default:
            break
        }
        clearActiveTouch()
    }

    private func clearActiveTouch() {
        if activeZone == .bottomMedia && !bottomDraggedThisTouch && !skipFiredThisTouch && !bottomTapFiredThisTouch {
            mediaLog.info("[b] bottom-cancelled-before-fire mode=\(PadSettings.shared.bottomEdgeMode.rawValue, privacy: .public) passthrough=\(self.isPassthrough) triggerDown=\(self.isTriggerDown)")
        }
        activeZone = .none
        hoveredButtonIndex = nil
        initialButtonIndex = nil
        bottomHoverSide = 0
        cancelledButton = false
        buttonFiredThisTouch = false
        skipFiredThisTouch = false
        bottomDraggedThisTouch = false
        bottomTapFiredThisTouch = false
        loggedCenterSlidIntoBottom = false
        pastDeadzone = false
        accumulated = 0
        activeTouchID = -1
    }

    // MARK: - Actions

    private func fireBottomTap(atX x: Float, source: String) {
        bottomTapFiredThisTouch = true
        let forward = x >= 0.5
        switch PadSettings.shared.bottomEdgeMode {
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
        buttonFiredThisTouch = true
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
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.statusMessage = nil
            }
        }
        statusClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9, execute: work)
    }

    private func flashButton(_ index: Int) {
        flashClearWorkItem?.cancel()
        flashedButtonIndex = index
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.flashedButtonIndex = nil
            }
        }
        flashClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.30, execute: work)
    }

    private func pulseBottom(text: String, direction: Int) {
        bottomClearWorkItem?.cancel()
        bottomPulseText = text
        bottomDirection = direction
        let work = DispatchWorkItem { [weak self] in
            Task { @MainActor in
                self?.bottomPulseText = nil
                self?.bottomDirection = 0
            }
        }
        bottomClearWorkItem = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.40, execute: work)
    }
}
