import Foundation
import ServiceManagement

enum HUDMode: String, CaseIterable, Identifiable, Sendable {
    case full
    case minimal
    case hidden

    var id: String { rawValue }

    var label: String {
        switch self {
        case .full: return "Full"
        case .minimal: return "Minimal"
        case .hidden: return "Hidden"
        }
    }
}

/// Built-in actions assignable to the 5 top-row buttons.
enum TopButtonAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case notes
    case screenshot
    case missionControl
    case playPause
    case mute
    case lockScreen
    case copy
    case paste
    case undo
    case spotlight
    case nextTrack
    case previousTrack

    var id: String { rawValue }

    var defaultLabel: String {
        switch self {
        case .notes: return "Notes"
        case .screenshot: return "Screenshot"
        case .missionControl: return "Mission Control"
        case .playPause: return "Play/Pause"
        case .mute: return "Mute"
        case .lockScreen: return "Lock"
        case .copy: return "Copy"
        case .paste: return "Paste"
        case .undo: return "Undo"
        case .spotlight: return "Spotlight"
        case .nextTrack: return "Next"
        case .previousTrack: return "Previous"
        }
    }

    var systemImage: String {
        switch self {
        case .notes: return "note.text"
        case .screenshot: return "camera.viewfinder"
        case .missionControl: return "rectangle.3.group"
        case .playPause: return "playpause.fill"
        case .mute: return "speaker.slash.fill"
        case .lockScreen: return "lock.fill"
        case .copy: return "doc.on.doc"
        case .paste: return "doc.on.clipboard"
        case .undo: return "arrow.uturn.backward"
        case .spotlight: return "magnifyingglass"
        case .nextTrack: return "forward.end.fill"
        case .previousTrack: return "backward.end.fill"
        }
    }
}

struct TopButtonConfig: Codable, Identifiable, Equatable, Sendable {
    let index: Int
    var label: String
    var action: TopButtonAction

    var id: Int { index }

    static let defaults: [TopButtonConfig] = [
        TopButtonConfig(index: 0, label: "Notes", action: .notes),
        TopButtonConfig(index: 1, label: "Screenshot", action: .screenshot),
        TopButtonConfig(index: 2, label: "Mission Control", action: .missionControl),
        TopButtonConfig(index: 3, label: "Play/Pause", action: .playPause),
        TopButtonConfig(index: 4, label: "Mute", action: .mute),
    ]
}

/// Geometry constants for the lean 4-zone default layout.
/// Corner precedence: top and bottom rows own the corners.
enum PadZones {
    static let defaultSideEdgeWidth: Float = 0.07    // x <= 0.07 / x >= 0.93
    static let defaultTopEdgeHeight: Float = 0.14    // y >= 0.86
    static let defaultBottomEdgeHeight: Float = 0.13 // y <= 0.13
    static let topButtonCount = 5
}

@MainActor
final class PadSettings: ObservableObject {
    static let shared = PadSettings()

    private enum Keys {
        static let isEnabled = "isEnabled"
        static let hudMode = "hudMode"
        static let doubleTapToSeek = "doubleTapToSeek"
        static let sideEdgeWidth = "sideEdgeWidth"
        static let topEdgeHeight = "topEdgeHeight"
        static let bottomEdgeHeight = "bottomEdgeHeight"
        static let sliderSensitivity = "sliderSensitivity"
        static let palmMajorAxisThreshold = "palmMajorAxisThreshold"
        static let topButtons = "topButtonsConfig"
    }

    var onEnabledChange: ((Bool) -> Void)?

    @Published var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Keys.isEnabled)
            if isEnabled != oldValue {
                onEnabledChange?(isEnabled)
            }
        }
    }

    @Published var hudMode: HUDMode {
        didSet { UserDefaults.standard.set(hudMode.rawValue, forKey: Keys.hudMode) }
    }

    @Published var doubleTapToSeek: Bool {
        didSet {
            UserDefaults.standard.set(doubleTapToSeek, forKey: Keys.doubleTapToSeek)
        }
    }

    @Published var sideEdgeWidth: Float {
        didSet {
            let clamped = max(0.04, min(0.16, sideEdgeWidth))
            if clamped != sideEdgeWidth { sideEdgeWidth = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.sideEdgeWidth)
            RouterOwner.shared.configure(side: clamped)
        }
    }

    @Published var topEdgeHeight: Float {
        didSet {
            let clamped = max(0.08, min(0.24, topEdgeHeight))
            if clamped != topEdgeHeight { topEdgeHeight = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.topEdgeHeight)
            RouterOwner.shared.configure(top: clamped)
        }
    }

    @Published var bottomEdgeHeight: Float {
        didSet {
            let clamped = max(0.08, min(0.22, bottomEdgeHeight))
            if clamped != bottomEdgeHeight { bottomEdgeHeight = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.bottomEdgeHeight)
            RouterOwner.shared.configure(bottom: clamped)
        }
    }

    @Published var sliderSensitivity: Float {
        didSet {
            let clamped = max(0.5, min(2.5, sliderSensitivity))
            if clamped != sliderSensitivity { sliderSensitivity = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.sliderSensitivity)
            RouterOwner.shared.configure(sliderSensitivity: clamped)
        }
    }

    @Published var palmMajorAxisThreshold: Float {
        didSet {
            let clamped = max(1.0, min(60.0, palmMajorAxisThreshold))
            if clamped != palmMajorAxisThreshold { palmMajorAxisThreshold = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.palmMajorAxisThreshold)
            RouterOwner.shared.configure(palmMajorAxisThreshold: clamped)
        }
    }

    @Published var topButtons: [TopButtonConfig] {
        didSet { saveTopButtons() }
    }

    @Published var launchAtLogin: Bool
    @Published var launchAtLoginRequiresApproval = false
    @Published var launchAtLoginError: String?

    private init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Keys.isEnabled) != nil {
            isEnabled = defaults.bool(forKey: Keys.isEnabled)
        } else {
            isEnabled = true
        }
        hudMode = defaults.string(forKey: Keys.hudMode).flatMap(HUDMode.init(rawValue:)) ?? .full
        if defaults.object(forKey: Keys.doubleTapToSeek) != nil {
            doubleTapToSeek = defaults.bool(forKey: Keys.doubleTapToSeek)
        } else {
            doubleTapToSeek = true
        }

        if defaults.object(forKey: Keys.sideEdgeWidth) != nil {
            let w = defaults.float(forKey: Keys.sideEdgeWidth)
            sideEdgeWidth = (0.04...0.16).contains(w) ? w : PadZones.defaultSideEdgeWidth
        } else {
            sideEdgeWidth = PadZones.defaultSideEdgeWidth
        }

        if defaults.object(forKey: Keys.topEdgeHeight) != nil {
            let h = defaults.float(forKey: Keys.topEdgeHeight)
            topEdgeHeight = (0.08...0.24).contains(h) ? h : PadZones.defaultTopEdgeHeight
        } else {
            topEdgeHeight = PadZones.defaultTopEdgeHeight
        }

        if defaults.object(forKey: Keys.bottomEdgeHeight) != nil {
            let h = defaults.float(forKey: Keys.bottomEdgeHeight)
            bottomEdgeHeight = (0.08...0.22).contains(h) ? h : PadZones.defaultBottomEdgeHeight
        } else {
            bottomEdgeHeight = PadZones.defaultBottomEdgeHeight
        }

        if defaults.object(forKey: Keys.sliderSensitivity) != nil {
            let s = defaults.float(forKey: Keys.sliderSensitivity)
            sliderSensitivity = (0.5...2.5).contains(s) ? s : 1.0
        } else {
            sliderSensitivity = 1.0
        }

        if defaults.object(forKey: Keys.palmMajorAxisThreshold) != nil {
            let p = defaults.float(forKey: Keys.palmMajorAxisThreshold)
            palmMajorAxisThreshold = (1.0...60.0).contains(p) ? p : RouterOwner.defaultPalmMajorAxisThreshold
        } else {
            palmMajorAxisThreshold = RouterOwner.defaultPalmMajorAxisThreshold
        }

        let migratedTopButtons: Bool
        if let data = defaults.data(forKey: Keys.topButtons),
           let migrated = Self.decodeAndMigrateTopButtons(from: data) {
            topButtons = migrated.buttons
            migratedTopButtons = migrated.didMigrate
        } else {
            topButtons = TopButtonConfig.defaults
            migratedTopButtons = false
        }

        let initStatus = SMAppService.mainApp.status
        launchAtLogin = initStatus == .enabled
        launchAtLoginRequiresApproval = initStatus == .requiresApproval
        if migratedTopButtons {
            saveTopButtons()
        }
        syncToRouter()
    }

    func syncToRouter() {
        RouterOwner.shared.configure(
            side: sideEdgeWidth,
            top: topEdgeHeight,
            bottom: bottomEdgeHeight,
            sliderSensitivity: sliderSensitivity,
            palmMajorAxisThreshold: palmMajorAxisThreshold
        )
    }

    func resetEdgeSizes() {
        sideEdgeWidth = PadZones.defaultSideEdgeWidth
        topEdgeHeight = PadZones.defaultTopEdgeHeight
        bottomEdgeHeight = PadZones.defaultBottomEdgeHeight
    }

    func resetTopButtons() {
        topButtons = TopButtonConfig.defaults
    }

    func setTopButtonLabel(_ index: Int, label: String) {
        guard topButtons.indices.contains(index) else { return }
        topButtons[index].label = label
    }

    func setTopButtonAction(_ index: Int, action: TopButtonAction) {
        guard topButtons.indices.contains(index) else { return }
        let previousDefault = topButtons[index].action.defaultLabel
        topButtons[index].action = action
        // If user hasn't given a custom name, update label to match the newly chosen action.
        let trimmed = topButtons[index].label.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == previousDefault {
            topButtons[index].label = action.defaultLabel
        }
    }

    private struct RawTopButtonConfig: Decodable {
        let index: Int
        let label: String
        let action: String
    }

    /// Migrates saved `showDesktop` entries to `missionControl` while preserving all other custom labels/actions.
    private static func decodeAndMigrateTopButtons(from data: Data) -> (buttons: [TopButtonConfig], didMigrate: Bool)? {
        guard let rawButtons = try? JSONDecoder().decode([RawTopButtonConfig].self, from: data),
              rawButtons.count == PadZones.topButtonCount else {
            return nil
        }

        var didMigrate = false
        var result: [TopButtonConfig] = []
        result.reserveCapacity(rawButtons.count)

        for (offset, raw) in rawButtons.enumerated() {
            let trimmedLabel = raw.label.trimmingCharacters(in: .whitespacesAndNewlines)
            if raw.action == "showDesktop" {
                didMigrate = true
                let isDefaultShowDesktopLabel = trimmedLabel.isEmpty
                    || trimmedLabel.caseInsensitiveCompare("Show Desktop") == .orderedSame
                let label = isDefaultShowDesktopLabel ? TopButtonAction.missionControl.defaultLabel : raw.label
                result.append(TopButtonConfig(index: raw.index, label: label, action: .missionControl))
            } else if let action = TopButtonAction(rawValue: raw.action) {
                result.append(TopButtonConfig(index: raw.index, label: raw.label, action: action))
            } else {
                didMigrate = true
                let fallback = TopButtonConfig.defaults[min(max(0, offset), TopButtonConfig.defaults.count - 1)]
                result.append(TopButtonConfig(index: raw.index, label: fallback.label, action: fallback.action))
            }
        }
        return (result, didMigrate)
    }

    private func saveTopButtons() {
        if let data = try? JSONEncoder().encode(topButtons) {
            UserDefaults.standard.set(data, forKey: Keys.topButtons)
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            launchAtLoginError = error.localizedDescription
        }
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        launchAtLoginRequiresApproval = status == .requiresApproval
    }

    func refreshLaunchAtLoginStatus() {
        let status = SMAppService.mainApp.status
        launchAtLogin = status == .enabled
        launchAtLoginRequiresApproval = status == .requiresApproval
        syncToRouter()
    }

    /// OS-version-aware System Settings pane label for Accessibility permission.
    static var accessibilitySettingLabel: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        if v.majorVersion >= 28 || (v.majorVersion == 27 && v.minorVersion >= 3) {
            return "System & App Protection Override"
        }
        if v.majorVersion == 27 {
            return "Device Control and Data Access"
        }
        return "Accessibility"
    }
}
