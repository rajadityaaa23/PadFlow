import AppKit
import ApplicationServices
import IOKit
import SwiftUI

@MainActor
private enum PadFlowAssets {
    static let menuBarTemplate: NSImage? = loadMenuBarTemplate()
    static let logoImage: NSImage? = loadImage(named: "PadFlowLogo", ext: "png")

    private static func resourceURL(named name: String, ext: String) -> URL? {
        if let bundleURL = Bundle.main.url(forResource: name, withExtension: ext) {
            return bundleURL
        }

        let fm = FileManager.default
        let fileName = "\(name).\(ext)"
        var candidates: [URL] = []

        // Search relative to Bundle.main.bundleURL (covers .app bundle and `swift run` under .build/*).
        var dir = Bundle.main.bundleURL.standardizedFileURL
        for _ in 0..<5 {
            candidates.append(dir.appendingPathComponent("Assets/\(fileName)"))
            candidates.append(dir.appendingPathComponent("Contents/Resources/\(fileName)"))
            let parent = dir.deletingLastPathComponent()
            if parent.path == dir.path { break }
            dir = parent
        }

        // Search relative to current working directory for local `swift run`.
        let cwd = URL(fileURLWithPath: fm.currentDirectoryPath, isDirectory: true)
        candidates.append(cwd.appendingPathComponent("Assets/\(fileName)"))

        return candidates.first { fm.fileExists(atPath: $0.path) }
    }

    private static func loadImage(named name: String, ext: String) -> NSImage? {
        guard let url = resourceURL(named: name, ext: ext) else { return nil }
        return NSImage(contentsOf: url)
    }

    private static func loadMenuBarTemplate() -> NSImage? {
        guard let image = loadImage(named: "MenuBarIconTemplate", ext: "pdf") else {
            return nil
        }
        image.isTemplate = true
        image.size = NSSize(width: 18, height: 18)
        return image
    }
}

@main
struct PadFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(settings: PadSettings.shared, router: ZoneRouter.shared)
        } label: {
            MenuBarIconLabel(settings: PadSettings.shared, router: ZoneRouter.shared)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIconLabel: View {
    @ObservedObject var settings: PadSettings
    @ObservedObject var router: ZoneRouter

    private var transientSymbol: String? {
        guard settings.isEnabled else { return nil }
        return router.transientMenuIcon
    }

    private var fallbackSymbol: String {
        settings.isEnabled ? "rectangle.and.hand.point.up.left.fill" : "hand.raised.slash"
    }

    var body: some View {
        Group {
            if let symbol = transientSymbol {
                Image(systemName: symbol)
                    .symbolRenderingMode(.monochrome)
                    .contentTransition(.symbolEffect(.replace))
            } else if let template = PadFlowAssets.menuBarTemplate {
                Image(nsImage: template)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
                    .frame(width: 18, height: 18)
                    .opacity(settings.isEnabled ? 1.0 : 0.42)
            } else {
                Image(systemName: fallbackSymbol)
                    .symbolRenderingMode(.monochrome)
                    .contentTransition(.symbolEffect(.replace))
                    .opacity(settings.isEnabled ? 1.0 : 0.42)
            }
        }
        .animation(.easeInOut(duration: 0.16), value: transientSymbol)
        .animation(.easeInOut(duration: 0.16), value: settings.isEnabled)
        .accessibilityLabel(settings.isEnabled ? "PadFlow On" : "PadFlow Off")
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let interceptor = EventTapInterceptor.shared
    private let settings = PadSettings.shared
    private var retry: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var hotPlugPort: IONotificationPortRef?
    private var hotPlugIterators: [io_iterator_t] = []
    private var recoveryWorkItem: DispatchWorkItem?
    private var engineRunning = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)

        // Fire from didSet (via onEnabledChange), not @Published's willSet,
        // so settings.isEnabled already holds the new value when startEngine()/stopEngine() run.
        settings.onEnabledChange = { [weak self] enabled in
            if enabled {
                self?.startEngine()
            } else {
                self?.stopEngine()
            }
        }

        if settings.isEnabled {
            startEngine()
        } else {
            stopEngine()
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        settings.onEnabledChange = nil
        stopEngine()
        HapticEngine.shared.shutdown()
        DisplayBrightness.shared.shutdown()
    }

    private func startEngine() {
        guard settings.isEnabled else {
            stopEngine()
            return
        }
        if engineRunning { return }
        engineRunning = true

        // Use the string constant directly to avoid Swift 6 concurrency warning on kAXTrustedCheckOptionPrompt.
        let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        settings.syncToRouter()
        RouterOwner.shared.setEnabled(true)
        AudioController.shared.start()
        DisplayBrightness.shared.start()
        MultitouchBridge.shared.start { RouterOwner.shared.handle($0) }
        HapticEngine.shared.rebuild()
        _ = ZoneRouter.shared
        watchHotPlug()

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.scheduleRecovery()
                }
            }
        }

        if !interceptor.start() {
            retry?.invalidate()
            retry = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.settings.isEnabled, self.engineRunning else {
                        self?.retry?.invalidate()
                        self?.retry = nil
                        return
                    }
                    if self.interceptor.start() {
                        self.retry?.invalidate()
                        self.retry = nil
                    }
                }
            }
        }
    }

    private func stopEngine() {
        engineRunning = false
        recoveryWorkItem?.cancel()
        recoveryWorkItem = nil
        retry?.invalidate()
        retry = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        stopHotPlug()
        RouterOwner.shared.setEnabled(false)
        MultitouchBridge.shared.stop()
        interceptor.shutdown()
        ZoneRouter.shared.reset()
        Task {
            await MediaRemoteController.shared.cancelInFlight()
        }
        FloatingHUDPanel.shared.hide()
        HapticEngine.shared.stop()
        DisplayBrightness.shared.stop()
        AudioController.shared.shutdown()
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    /// Single owner for wake and Magic Trackpad hot-plug recovery.
    private func scheduleRecovery() {
        guard settings.isEnabled, engineRunning else { return }
        recoveryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.settings.isEnabled, self.engineRunning else { return }
                MultitouchBridge.shared.restartDevices()
                HapticEngine.shared.rebuild()
                DisplayBrightness.shared.refreshDisplays()
                AudioController.shared.refreshDefaultDevice()
                self.interceptor.recoverAfterDeviceChange()
            }
        }
        recoveryWorkItem = work
        // Give macOS HID stack a short beat to re-enumerate trackpads.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Re-attach when a Magic Trackpad connects or disconnects.
    private func watchHotPlug() {
        guard hotPlugPort == nil else { return }
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        hotPlugPort = port
        IONotificationPortSetDispatchQueue(port, .main)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        let changed: IOServiceMatchingCallback = { refcon, iterator in
            var found = false
            while case let service = IOIteratorNext(iterator), service != 0 {
                IOObjectRelease(service)
                found = true
            }
            guard found, let refcon else { return }
            MainActor.assumeIsolated {
                let me = Unmanaged<AppDelegate>.fromOpaque(refcon).takeUnretainedValue()
                me.scheduleRecovery()
            }
        }
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            IOServiceAddMatchingNotification(
                port,
                kind,
                IOServiceMatching("AppleMultitouchDevice"),
                changed,
                refcon,
                &iterator
            )
            // Drain to arm the notification, without restarting at launch.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            if iterator != 0 { hotPlugIterators.append(iterator) }
        }
    }

    private func stopHotPlug() {
        for iterator in hotPlugIterators {
            IOObjectRelease(iterator)
        }
        hotPlugIterators.removeAll()
        if let port = hotPlugPort {
            IONotificationPortDestroy(port)
            hotPlugPort = nil
        }
    }
}

struct PopoverView: View {
    @Environment(\.colorScheme) private var colorScheme
    @ObservedObject var settings: PadSettings
    @ObservedObject var router: ZoneRouter
    @State private var showButtonEditor = false
    @State private var showEdgeSizes = false
    @State private var showDiagnostics = false
    @State private var isTrusted = AXIsProcessTrusted()
    @State private var trackpadCount = MultitouchBridge.shared.connectedDeviceIDs.count
    @State private var isWindowVisible = true
    @State private var brightnessDragDisplayID: CGDirectDisplayID?
    // Memory-only calibration values (majorAxis scalars only, never coordinates).
    @State private var recordedFingertip: Float?
    @State private var recordedPalm: Float?

    private var isOutsideApplications: Bool {
        !Bundle.main.bundleURL.path.hasPrefix("/Applications/")
    }

    private var statusInfo: (text: String, color: Color) {
        if !settings.isEnabled {
            return ("Paused", .secondary)
        }
        if !isTrusted {
            return ("Permission Needed", .orange)
        }
        return ("Active", .green)
    }

    private var footerCaption: String {
        let version = (Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String)
            .map { "v\($0)" } ?? "Local"
        return "PadFlow \(version) · \(statusInfo.text)"
    }

    var body: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 10) {
                    popoverContent
                }
                .containerBackground(.clear, for: .window)
            } else {
                popoverContent
                    .background(PopoverVisualEffectBackground())
            }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: settings.isEnabled)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isTrusted)
    }

    private var popoverContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerCard
            liveControlCard
            quickControlsCard
            collapsibleSectionsCard
            footerRow
        }
        .padding(12)
        .frame(width: 332, alignment: .leading)
        .background(
            WindowVisibilityObserver(
                onBecomeKey: { refreshStatus() },
                onVisibilityChange: { visible in
                    isWindowVisible = visible
                    if visible { refreshStatus() }
                }
            )
            .frame(width: 0, height: 0)
        )
        .onAppear {
            isWindowVisible = true
            refreshStatus()
        }
        .onDisappear {
            brightnessDragDisplayID = nil
        }
        .onChange(of: settings.isEnabled) { _, _ in
            refreshStatus()
        }
    }

    // MARK: - Header Card

    private var headerCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    headerLogoBadge

                    VStack(alignment: .leading, spacing: 2) {
                        Text("PadFlow")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(statusInfo.color)
                                    .frame(width: 6.5, height: 6.5)
                                    .shadow(color: statusInfo.color.opacity(settings.isEnabled ? 0.85 : 0.0), radius: 3.5)
                                Text(statusInfo.text)
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(.secondary)
                            }
                            trackpadBadge
                        }
                    }

                    Spacer(minLength: 4)

                    Toggle("Enable PadFlow", isOn: $settings.isEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.small)
                }

                if settings.isEnabled && !isTrusted {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(.orange)
                        Text("Allow \(PadSettings.accessibilitySettingLabel)")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer()
                        Button("Settings") {
                            openAccessibilitySettings()
                        }
                        .font(.system(size: 10.5, weight: .semibold))
                        .controlSize(.mini)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.orange.opacity(0.14))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75)
                    )
                }
            }
        }
    }

    @ViewBuilder
    private var headerLogoBadge: some View {
        let logoShape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        if let logo = PadFlowAssets.logoImage {
            Image(nsImage: logo)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: 34, height: 34)
                .clipShape(logoShape)
                .overlay(
                    logoShape
                        .strokeBorder(
                            LinearGradient(
                                colors: [Color.white.opacity(0.35), Color.white.opacity(0.06)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            lineWidth: 0.75
                        )
                )
                .shadow(color: Color.black.opacity(0.22), radius: 3, y: 1.5)
                .opacity(settings.isEnabled ? 1.0 : 0.65)
        } else if !isOutsideApplications, let appIcon = NSApp.applicationIconImage {
            Image(nsImage: appIcon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fill)
                .frame(width: 34, height: 34)
                .clipShape(logoShape)
                .opacity(settings.isEnabled ? 1.0 : 0.65)
        } else {
            ZStack {
                logoShape
                    .fill(statusInfo.color.opacity(0.16))
                    .frame(width: 34, height: 34)
                Image(systemName: settings.isEnabled ? "rectangle.and.hand.point.up.left.fill" : "hand.raised.slash")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(statusInfo.color)
            }
        }
    }

    private var trackpadBadge: some View {
        let label = trackpadCount == 1 ? "1 Trackpad" : "\(trackpadCount) Trackpads"
        return Text(label)
            .font(.system(size: 9.5, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.5))
    }

    // MARK: - Live Interactive Control Card

    private var brtAccent: Color {
        colorScheme == .dark ? .yellow : Color(red: 0.80, green: 0.56, blue: 0.0)
    }

    private var brtHighlight: Color {
        colorScheme == .dark ? Color(red: 1.0, green: 0.94, blue: 0.55) : Color(red: 0.98, green: 0.78, blue: 0.16)
    }

    private var volAccent: Color {
        colorScheme == .dark ? .cyan : Color(red: 0.0, green: 0.56, blue: 0.74)
    }

    private var volHighlight: Color {
        colorScheme == .dark ? Color(red: 0.58, green: 0.95, blue: 1.0) : Color(red: 0.18, green: 0.78, blue: 0.94)
    }

    private var volumeButtonSymbol: String {
        if router.isMuted { return "speaker.slash.fill" }
        let lvl = router.volumeLevel ?? 0.5
        if lvl <= 0.005 { return "speaker.fill" }
        if lvl < 0.34 { return "speaker.wave.1.fill" }
        if lvl < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var liveControlCard: some View {
        CardContainer(padding: 11) {
            VStack(spacing: 10) {
                // 1. Live Brightness Bar
                HStack(alignment: .center, spacing: 9) {
                    Image(systemName: "sun.max.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(brtAccent)
                        .frame(width: 24, height: 24)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(Color.yellow.opacity(colorScheme == .dark ? 0.18 : 0.22))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(brtAccent.opacity(0.26), lineWidth: 0.6)
                        )

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Brightness")
                                .font(.system(size: 11.5, weight: .semibold))
                            if router.brightnessTarget == .external {
                                Text(router.brightnessDisplayName ?? "External")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(brtAccent)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule().fill(Color.yellow.opacity(colorScheme == .dark ? 0.16 : 0.22))
                                    )
                                    .overlay(
                                        Capsule().strokeBorder(brtAccent.opacity(0.35), lineWidth: 0.5)
                                    )
                            }
                            Spacer(minLength: 4)
                            Text(router.brightnessLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "N/A")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(.secondary)
                        }

                        InteractiveLevelBar(
                            value: router.brightnessLevel ?? 0,
                            accent: brtAccent,
                            highlight: brtHighlight,
                            trackColor: Color.yellow.opacity(colorScheme == .dark ? 0.16 : 0.20),
                            isEnabled: router.brightnessTarget != .unsupported,
                            accessibilityLabel: "Brightness",
                            accessibilityValue: router.brightnessLevel.map { "\(Int(($0 * 100).rounded())) percent" } ?? "Unavailable",
                            onChanged: { frac in
                                let targetID = brightnessDragDisplayID ?? DisplayBrightness.shared.currentBrightnessInfo.displayID
                                brightnessDragDisplayID = targetID
                                router.setBrightnessFromUI(frac, on: targetID)
                            },
                            onEnded: {
                                brightnessDragDisplayID = nil
                            }
                        )
                    }
                }

                Divider().opacity(0.45)

                // 2. Live Volume Bar (with clickable Mute button)
                HStack(alignment: .center, spacing: 9) {
                    Button {
                        router.toggleMuteFromUI()
                    } label: {
                        Image(systemName: volumeButtonSymbol)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(router.isMuted ? .secondary : volAccent)
                            .frame(width: 24, height: 24)
                            .background(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(router.isMuted
                                          ? Color.primary.opacity(0.08)
                                          : Color.cyan.opacity(colorScheme == .dark ? 0.18 : 0.20))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .strokeBorder((router.isMuted ? Color.primary : volAccent).opacity(0.24), lineWidth: 0.6)
                            )
                    }
                    .buttonStyle(.plain)
                    .help(router.isMuted ? "Unmute" : "Mute")
                    .accessibilityLabel(router.isMuted ? "Unmute" : "Mute")

                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text("Volume")
                                .font(.system(size: 11.5, weight: .semibold))
                            Spacer(minLength: 4)
                            Text(router.isMuted ? "Muted" : (router.volumeLevel.map { "\(Int(($0 * 100).rounded()))%" } ?? "N/A"))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(router.isMuted ? .primary : .secondary)
                        }

                        InteractiveLevelBar(
                            value: router.isMuted ? 0 : (router.volumeLevel ?? 0),
                            accent: router.isMuted ? .secondary : volAccent,
                            highlight: router.isMuted ? .secondary.opacity(0.6) : volHighlight,
                            trackColor: Color.cyan.opacity(colorScheme == .dark ? 0.16 : 0.18),
                            isEnabled: router.volumeLevel != nil,
                            accessibilityLabel: "Volume",
                            accessibilityValue: router.isMuted ? "Muted" : (router.volumeLevel.map { "\(Int(($0 * 100).rounded())) percent" } ?? "Unavailable"),
                            onChanged: { frac in
                                router.setVolumeFromUI(frac)
                            }
                        )
                    }
                }

                // 3. Live Action & Media Activity Pill
                liveActivityPill
            }
        }
    }

    private var liveActivityPill: some View {
        let isActive = router.liveActivityText != nil
        let displayText = router.liveActivityText ?? (settings.isEnabled ? "Ready" : "Paused")
        let tint: Color = {
            guard isActive else { return .secondary }
            switch router.liveActivityKind {
            case .brightness:
                return brtAccent
            case .volume:
                return volAccent
            case .media:
                return colorScheme == .dark ? .green : Color(red: 0.12, green: 0.56, blue: 0.24)
            case .action, .warning:
                return .orange
            }
        }()

        let pillContent = HStack(spacing: 6) {
            if isActive {
                Image(systemName: router.liveActivityIcon ?? "sparkles")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(tint)
                    .contentTransition(.symbolEffect(.replace))
            } else {
                Circle()
                    .fill(settings.isEnabled ? Color.green.opacity(0.75) : Color.secondary.opacity(0.45))
                    .frame(width: 6, height: 6)
            }
            Text(displayText)
                .font(.system(size: 10.5, weight: isActive ? .semibold : .medium))
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5.5)
        .frame(maxWidth: .infinity)

        return Group {
            if #available(macOS 26.0, *) {
                pillContent
                    .glassEffect(isActive ? .regular.tint(tint.opacity(0.30)) : .regular, in: Capsule())
                    .overlay(
                        Capsule()
                            .strokeBorder(
                                isActive ? tint.opacity(0.42) : Color.white.opacity(colorScheme == .dark ? 0.14 : 0.26),
                                lineWidth: 0.65
                            )
                    )
            } else {
                pillContent
                    .background(
                        Capsule()
                            .fill(isActive ? tint.opacity(colorScheme == .dark ? 0.18 : 0.13) : Color.primary.opacity(0.05))
                    )
                    .overlay(
                        Capsule()
                            .strokeBorder(isActive ? tint.opacity(0.38) : Color.primary.opacity(0.08), lineWidth: 0.65)
                    )
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: router.liveActivityText)
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: router.liveActivityIcon)
    }

    // MARK: - Quick Controls Card

    private var quickControlsCard: some View {
        CardContainer {
            VStack(spacing: 9) {
                HStack(spacing: 8) {
                    RowIconBadge(symbol: "macwindow.on.rectangle", tint: .blue)
                    Text("HUD Mode")
                        .font(.system(size: 12, weight: .medium))
                    Spacer()
                    Picker("HUD Mode", selection: $settings.hudMode) {
                        ForEach(HUDMode.allCases) { mode in
                            Text(mode.label).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.segmented)
                    .controlSize(.small)
                    .frame(width: 176)
                }

                Divider().opacity(0.6)

                HStack(spacing: 8) {
                    RowIconBadge(symbol: "forward.frame.fill", tint: .green)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Double-tap to seek")
                            .font(.system(size: 12, weight: .medium))
                        Text(settings.doubleTapToSeek ? "0, 5, 10, 15s (tap 1 arms)" : "5, 10, 15, 20s from tap 1")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Double-tap to seek", isOn: $settings.doubleTapToSeek)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.mini)
                }

                Divider().opacity(0.6)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        RowIconBadge(symbol: "power", tint: .indigo)
                        Text("Launch at Login")
                            .font(.system(size: 12, weight: .medium))
                        Spacer()
                        Toggle("Launch at Login", isOn: Binding(
                            get: { settings.launchAtLogin },
                            set: { settings.setLaunchAtLogin($0) }
                        ))
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.mini)
                    }

                    if let err = settings.launchAtLoginError {
                        Text(err)
                            .font(.system(size: 10))
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 30)
                    } else if settings.launchAtLoginRequiresApproval {
                        Text("Approve PadFlow in System Settings → General → Login Items.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 30)
                    } else if isOutsideApplications {
                        Text("Move PadFlow.app to /Applications for reliable login launch.")
                            .font(.system(size: 9.5))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 30)
                    }
                }
            }
        }
    }

    // MARK: - Collapsible Sections

    private var collapsibleSectionsCard: some View {
        CardContainer(padding: 0) {
            VStack(spacing: 0) {
                DisclosureRow(
                    title: "Customize Top Buttons",
                    symbol: "square.grid.3x1.below.line.grid.1x2",
                    tint: .orange,
                    isExpanded: $showButtonEditor
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(settings.topButtons.indices, id: \.self) { idx in
                            HStack(spacing: 6) {
                                Text("\(idx + 1)")
                                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 12, alignment: .trailing)
                                TextField("Label", text: Binding(
                                    get: { settings.topButtons[idx].label },
                                    set: { settings.setTopButtonLabel(idx, label: $0) }
                                ))
                                .textFieldStyle(.roundedBorder)
                                .controlSize(.small)
                                .font(.system(size: 11))
                                Picker("Action", selection: Binding(
                                    get: { settings.topButtons[idx].action },
                                    set: { settings.setTopButtonAction(idx, action: $0) }
                                )) {
                                    ForEach(TopButtonAction.allCases) { action in
                                        Text(action.defaultLabel).tag(action)
                                    }
                                }
                                .labelsHidden()
                                .controlSize(.small)
                                .frame(width: 122)
                            }
                        }
                        HStack {
                            Spacer()
                            Button("Reset Defaults") {
                                settings.resetTopButtons()
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                Divider().opacity(0.6).padding(.horizontal, 10)

                DisclosureRow(
                    title: "Edge Sizes",
                    symbol: "arrow.up.left.and.arrow.down.right",
                    tint: .cyan,
                    isExpanded: $showEdgeSizes
                ) {
                    VStack(alignment: .leading, spacing: 6) {
                        edgeSliderRow(label: "Sides", value: $settings.sideEdgeWidth, range: 0.04...0.16)
                        edgeSliderRow(label: "Top", value: $settings.topEdgeHeight, range: 0.08...0.24)
                        edgeSliderRow(label: "Bottom", value: $settings.bottomEdgeHeight, range: 0.08...0.22)
                        HStack {
                            Text("Top & bottom rows own the corners.")
                                .font(.system(size: 9.5))
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("Reset") {
                                settings.resetEdgeSizes()
                            }
                            .controlSize(.mini)
                        }
                    }
                }

                Divider().opacity(0.6).padding(.horizontal, 10)

                DisclosureRow(
                    title: "Palm Calibration & Diagnostics",
                    symbol: "hand.raised.fingers.spread",
                    tint: .purple,
                    isExpanded: $showDiagnostics
                ) {
                    // Instantiate the 30 Hz TimelineView strictly while expanded (0% CPU when collapsed/closed).
                    if showDiagnostics {
                        diagnosticsContent
                    }
                }
            }
        }
    }

    private func edgeSliderRow(label: String, value: Binding<Float>, range: ClosedRange<Float>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 10.5, weight: .medium))
                .frame(width: 44, alignment: .leading)
            Text(String(format: "%.0f%%", value.wrappedValue * 100))
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(.secondary)
                .frame(width: 30, alignment: .trailing)
            Slider(value: value, in: range, step: 0.01)
                .controlSize(.small)
        }
    }

    private var diagnosticsContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            if isWindowVisible {
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                    diagnosticsLiveBody
                }
            } else {
                diagnosticsLiveBody
            }

            Text(String(format: "Recorded  Fingertip: %@   Palm: %@",
                        recordedFingertip.map { String(format: "%.1f", $0) } ?? "--",
                        recordedPalm.map { String(format: "%.1f", $0) } ?? "--"))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                Text(String(format: "Palm ≥ %.1f", settings.palmMajorAxisThreshold))
                    .font(.system(size: 10.5, design: .monospaced))
                    .frame(width: 78, alignment: .leading)
                Slider(value: $settings.palmMajorAxisThreshold, in: 5.0...40.0, step: 0.5)
                    .controlSize(.small)
                Button("Reset") {
                    settings.palmMajorAxisThreshold = RouterOwner.defaultPalmMajorAxisThreshold
                }
                .controlSize(.mini)
            }
        }
    }

    private var diagnosticsLiveBody: some View {
        let s = RouterOwner.shared.snapshot
        let trusted = AXIsProcessTrusted()
        let devices = MultitouchBridge.shared.connectedDeviceIDs.count
        let liveMajor = s.touches.first?.majorAxis

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(s.phaseLabel)
                    .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(Color.primary.opacity(0.08)))
                Spacer()
                Text("Devices: \(devices)  ·  Fingers: \(s.fingers)")
                    .font(.system(size: 10, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(trusted ? Color.green : Color.orange)
                    .frame(width: 7, height: 7)
                Text("\(PadSettings.accessibilitySettingLabel): \(trusted ? "Granted" : "Missing")")
                    .font(.system(size: 10.5))
                Spacer()
                Button("Open Settings") {
                    openAccessibilitySettings()
                }
                .controlSize(.mini)
            }

            Text(String(format: "majorAxis  Live: %@   Min: %@   Max: %@",
                        liveMajor.map { String(format: "%.1f", $0) } ?? "--",
                        s.sessionMinMajorAxis.map { String(format: "%.1f", $0) } ?? "--",
                        s.sessionMaxMajorAxis.map { String(format: "%.1f", $0) } ?? "--"))
                .font(.system(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                Button("Record Fingertip") {
                    recordedFingertip = liveMajor ?? s.lastMajorAxis
                }
                .disabled(liveMajor == nil && s.lastMajorAxis == nil)
                Button("Record Palm") {
                    recordedPalm = liveMajor ?? s.lastMajorAxis
                }
                .disabled(liveMajor == nil && s.lastMajorAxis == nil)
                Button("Clear") {
                    recordedFingertip = nil
                    recordedPalm = nil
                    RouterOwner.shared.resetCalibrationStats()
                }
            }
            .controlSize(.mini)
        }
    }

    // MARK: - Footer

    private var footerRow: some View {
        HStack {
            Text(footerCaption)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.secondary)
            Spacer()
            Button("Quit PadFlow") {
                NSApp.terminate(nil)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 2)
    }

    private func refreshStatus() {
        isTrusted = AXIsProcessTrusted()
        trackpadCount = MultitouchBridge.shared.connectedDeviceIDs.count
        settings.refreshLaunchAtLoginStatus()
        router.refreshLevels()
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct InteractiveLevelBar: View {
    let value: Float
    let accent: Color
    let highlight: Color
    let trackColor: Color
    let isEnabled: Bool
    let accessibilityLabel: String
    let accessibilityValue: String
    let onChanged: (Float) -> Void
    var onEnded: (() -> Void)?

    @State private var isDragging = false
    @State private var lastSent: Float = -1

    var body: some View {
        let clamped = CGFloat(max(0, min(1, value)))
        GeometryReader { geo in
            let width = max(1, geo.size.width)
            let thumbSize: CGFloat = isDragging ? 13 : 11
            let fillWidth = max(0, min(width, width * clamped))
            let activeFillWidth = max(fillWidth, clamped > 0 ? 8 : 0)
            let thumbOffset = max(0, min(width - thumbSize, fillWidth - thumbSize * 0.5))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .overlay(
                        Capsule()
                            .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.5)
                    )
                    .frame(height: 8.5)

                ZStack(alignment: .top) {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [
                                    accent.opacity(isEnabled ? 0.90 : 0.35),
                                    highlight.opacity(isEnabled ? 0.98 : 0.42),
                                ],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [Color.white.opacity(isEnabled ? 0.55 : 0.15), Color.white.opacity(0.0)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .frame(height: 3.5)
                        .padding(.horizontal, 1.5)
                        .padding(.top, 0.75)
                }
                .frame(width: activeFillWidth, height: 8.5)

                Circle()
                    .fill(Color.white)
                    .frame(width: thumbSize, height: thumbSize)
                    .shadow(color: Color.black.opacity(0.24), radius: isDragging ? 3 : 1.5, y: 0.75)
                    .overlay(
                        Circle().strokeBorder(accent.opacity(isEnabled ? 0.55 : 0.2), lineWidth: 0.85)
                    )
                    .offset(x: thumbOffset)
            }
            .animation(isDragging ? nil : .spring(response: 0.24, dampingFraction: 0.84), value: clamped)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard isEnabled else { return }
                        let frac = Float(max(0, min(1, gesture.location.x / width)))
                        let shouldEmit = !isDragging
                            || abs(frac - lastSent) >= 0.004
                            || (frac == 0 && lastSent != 0)
                            || (frac == 1 && lastSent != 1)
                        isDragging = true
                        if shouldEmit {
                            lastSent = frac
                            onChanged(frac)
                        }
                    }
                    .onEnded { _ in
                        isDragging = false
                        lastSent = -1
                        onEnded?()
                    }
            )
        }
        .frame(height: 16)
        .opacity(isEnabled ? 1.0 : 0.55)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(accessibilityValue)
        .accessibilityAdjustableAction { direction in
            guard isEnabled else { return }
            switch direction {
            case .increment:
                onChanged(min(1, value + 0.05))
                onEnded?()
            case .decrement:
                onChanged(max(0, value - 0.05))
                onEnded?()
            @unknown default:
                break
            }
        }
    }
}

private struct CardContainer<Content: View>: View {
    @Environment(\.colorScheme) private var colorScheme
    var padding: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let rimGradient = LinearGradient(
            colors: [
                Color.white.opacity(colorScheme == .dark ? 0.24 : 0.55),
                Color.white.opacity(colorScheme == .dark ? 0.04 : 0.12),
                Color.primary.opacity(0.08),
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        if #available(macOS 26.0, *) {
            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassEffect(.regular.interactive(), in: shape)
                .overlay(
                    shape.strokeBorder(rimGradient, lineWidth: 0.65)
                )
        } else {
            content
                .padding(padding)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    ZStack {
                        shape.fill(.ultraThinMaterial)
                        shape.fill(Color(nsColor: .controlBackgroundColor).opacity(colorScheme == .dark ? 0.34 : 0.52))
                    }
                )
                .overlay(
                    shape.strokeBorder(rimGradient, lineWidth: 0.8)
                )
        }
    }
}

private struct PopoverVisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        nsView.material = .popover
        nsView.blendingMode = .behindWindow
        nsView.state = .active
    }
}

private struct RowIconBadge: View {
    let symbol: String
    let tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 22, height: 22)
            .background(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(tint.opacity(0.15))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(tint.opacity(0.22), lineWidth: 0.5)
            )
    }
}

private struct DisclosureRow<Content: View>: View {
    let title: String
    let symbol: String
    let tint: Color
    @Binding var isExpanded: Bool
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    isExpanded.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    RowIconBadge(symbol: symbol, tint: tint)
                    Text(title)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                content
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                    .padding(.top, 2)
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }
}

/// Zero-polling observer attached exclusively to the popover's own NSWindow.
/// Refreshes status on window open/focus and tracks occlusion visibility so the
/// 30 Hz Diagnostics TimelineView stops whenever the popover is dismissed.
private struct WindowVisibilityObserver: NSViewRepresentable {
    let onBecomeKey: () -> Void
    let onVisibilityChange: (Bool) -> Void

    final class ObserverView: NSView {
        var onBecomeKey: (() -> Void)?
        var onVisibilityChange: ((Bool) -> Void)?
        private var tokens: [NSObjectProtocol] = []
        private weak var observedWindow: NSWindow?

        func clearObservers() {
            for token in tokens {
                NotificationCenter.default.removeObserver(token)
            }
            tokens.removeAll()
            observedWindow = nil
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard window !== observedWindow else { return }
            clearObservers()
            guard let window else { return }
            observedWindow = window

            let keyToken = NotificationCenter.default.addObserver(
                forName: NSWindow.didBecomeKeyNotification,
                object: window,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onVisibilityChange?(true)
                    self?.onBecomeKey?()
                }
            }

            let occlusionToken = NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification,
                object: window,
                queue: .main
            ) { [weak self, weak window] _ in
                MainActor.assumeIsolated {
                    guard let window else { return }
                    self?.onVisibilityChange?(window.occlusionState.contains(.visible))
                }
            }

            tokens = [keyToken, occlusionToken]
        }
    }

    func makeNSView(context: Context) -> ObserverView {
        let view = ObserverView()
        view.onBecomeKey = onBecomeKey
        view.onVisibilityChange = onVisibilityChange
        return view
    }

    func updateNSView(_ nsView: ObserverView, context: Context) {
        nsView.onBecomeKey = onBecomeKey
        nsView.onVisibilityChange = onVisibilityChange
    }

    static func dismantleNSView(_ nsView: ObserverView, coordinator: ()) {
        nsView.clearObservers()
    }
}
