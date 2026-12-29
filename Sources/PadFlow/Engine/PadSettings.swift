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

enum BottomEdgeMode: String, CaseIterable, Identifiable, Sendable {
    case seekArrows
    case skipTrack

    var id: String { rawValue }

    var label: String {
        switch self {
        case .seekArrows: return "Seek ←/→"
        case .skipTrack: return "Skip ⏮/⏭"
        }
    }
}

/// Built-in actions assignable to the 5 top-row buttons.
enum TopButtonAction: String, Codable, CaseIterable, Identifiable, Sendable {
    case notes
    case screenshot
    case showDesktop
    case playPause
    case mute
    case missionControl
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
        case .showDesktop: return "Show Desktop"
        case .playPause: return "Play/Pause"
        case .mute: return "Mute"
        case .missionControl: return "Mission Ctrl"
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
        case .screenshot: return "viewfinder"
        case .showDesktop: return "menubar.dock.rectangle"
        case .playPause: return "playpause.fill"
        case .mute: return "speaker.slash.fill"
        case .missionControl: return "rectangle.3.group"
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
        TopButtonConfig(index: 2, label: "Show Desktop", action: .showDesktop),
        TopButtonConfig(index: 3, label: "Play/Pause", action: .playPause),
        TopButtonConfig(index: 4, label: "Mute", action: .mute),
    ]
}

/// Geometry constants for the lean 4-zone default layout.
enum PadZones {
    static let edgeWidth: Float = 0.08
    static let topRowHeight: Float = 0.16            // y >= 0.84
    static let defaultBottomEdgeHeight: Float = 0.13 // y < 0.13 (easy reach away from bezel)
    static let topButtonCount = 5

    static func isReserved(x: Float, y: Float, bottomEdgeHeight: Float = defaultBottomEdgeHeight) -> Bool {
        y >= (1.0 - topRowHeight) || x < edgeWidth || x > (1.0 - edgeWidth) || y < bottomEdgeHeight
    }
}

@MainActor
final class PadSettings: ObservableObject {
    static let shared = PadSettings()

    private enum Keys {
        static let hudMode = "hudMode"
        static let bottomEdgeMode = "bottomEdgeMode"
        static let bottomEdgeHeight = "bottomEdgeHeight"
        static let sliderSensitivity = "sliderSensitivity"
        static let topButtons = "topButtonsConfig"
    }

    @Published var hudMode: HUDMode {
        didSet { UserDefaults.standard.set(hudMode.rawValue, forKey: Keys.hudMode) }
    }

    @Published var bottomEdgeMode: BottomEdgeMode {
        didSet { UserDefaults.standard.set(bottomEdgeMode.rawValue, forKey: Keys.bottomEdgeMode) }
    }

    @Published var bottomEdgeHeight: Float {
        didSet {
            let clamped = max(0.08, min(0.22, bottomEdgeHeight))
            if clamped != bottomEdgeHeight { bottomEdgeHeight = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.bottomEdgeHeight)
            SessionStateMachine.shared.bottomEdgeHeight = clamped
        }
    }

    @Published var sliderSensitivity: Float {
        didSet {
            let clamped = max(0.5, min(2.5, sliderSensitivity))
            if clamped != sliderSensitivity { sliderSensitivity = clamped; return }
            UserDefaults.standard.set(clamped, forKey: Keys.sliderSensitivity)
        }
    }

    @Published var topButtons: [TopButtonConfig] {
        didSet { saveTopButtons() }
    }

    @Published var launchAtLogin: Bool
    @Published var launchAtLoginError: String?

    private init() {
        let defaults = UserDefaults.standard
        hudMode = defaults.string(forKey: Keys.hudMode).flatMap(HUDMode.init(rawValue:)) ?? .full
        bottomEdgeMode = defaults.string(forKey: Keys.bottomEdgeMode).flatMap(BottomEdgeMode.init(rawValue:)) ?? .seekArrows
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

        if let data = defaults.data(forKey: Keys.topButtons),
           let decoded = try? JSONDecoder().decode([TopButtonConfig].self, from: data),
           decoded.count == PadZones.topButtonCount {
            topButtons = decoded
        } else {
            topButtons = TopButtonConfig.defaults
        }

        launchAtLogin = SMAppService.mainApp.status == .enabled
        SessionStateMachine.shared.bottomEdgeHeight = bottomEdgeHeight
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
            launchAtLogin = SMAppService.mainApp.status == .enabled
        } catch {
            launchAtLogin = SMAppService.mainApp.status == .enabled
            launchAtLoginError = error.localizedDescription
        }
    }

    func refreshLaunchAtLoginStatus() {
        launchAtLogin = SMAppService.mainApp.status == .enabled
        SessionStateMachine.shared.bottomEdgeHeight = bottomEdgeHeight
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
