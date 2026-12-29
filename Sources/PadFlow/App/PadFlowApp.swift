import AppKit
import ApplicationServices
import IOKit
import SwiftUI

@main
struct PadFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            PopoverView(settings: PadSettings.shared)
        } label: {
            MenuBarIconLabel(settings: PadSettings.shared)
        }
        .menuBarExtraStyle(.window)
    }
}

private struct MenuBarIconLabel: View {
    @ObservedObject var settings: PadSettings

    var body: some View {
        if settings.isEnabled {
            Image(systemName: "rectangle.and.hand.point.up.left.fill")
                .symbolRenderingMode(.monochrome)
                .accessibilityLabel("PadFlow On")
        } else {
            Image(systemName: "hand.raised.slash")
                .symbolRenderingMode(.monochrome)
                .opacity(0.6)
                .accessibilityLabel("PadFlow Off")
        }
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
    @State private var showButtonEditor = false
    @State private var showEdgeSizes = false
    @State private var showDiagnostics = false
    @State private var isTrusted = AXIsProcessTrusted()
    @State private var trackpadCount = MultitouchBridge.shared.connectedDeviceIDs.count
    @State private var isWindowVisible = true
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
        VStack(alignment: .leading, spacing: 10) {
            headerCard
            miniPadCard
            quickControlsCard
            collapsibleSectionsCard
            footerRow
        }
        .padding(12)
        .frame(width: 332, alignment: .leading)
        .background(Color(nsColor: .windowBackgroundColor))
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
        .onChange(of: settings.isEnabled) { _, _ in
            refreshStatus()
        }
    }

    // MARK: - Header Card

    private var headerCard: some View {
        CardContainer {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(statusInfo.color.opacity(0.16))
                            .frame(width: 32, height: 32)
                        Image(systemName: settings.isEnabled ? "rectangle.and.hand.point.up.left.fill" : "hand.raised.slash")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(statusInfo.color)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text("PadFlow")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                        HStack(spacing: 6) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(statusInfo.color)
                                    .frame(width: 6.5, height: 6.5)
                                    .shadow(color: statusInfo.color.opacity(settings.isEnabled ? 0.75 : 0.0), radius: 3)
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
                            .fill(Color.orange.opacity(0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.orange.opacity(0.28), lineWidth: 0.75)
                    )
                }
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
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
    }

    // MARK: - Visual Mini-Pad Card

    private var brtAccent: Color {
        colorScheme == .dark ? .yellow : Color(red: 0.72, green: 0.50, blue: 0.0)
    }

    private var volAccent: Color {
        colorScheme == .dark ? .cyan : Color(red: 0.0, green: 0.52, blue: 0.68)
    }

    private var mediaAccent: Color {
        colorScheme == .dark ? .green : Color(red: 0.12, green: 0.56, blue: 0.24)
    }

    private var topAccent: Color {
        colorScheme == .dark ? .orange : Color(red: 0.84, green: 0.42, blue: 0.02)
    }

    private var miniPadCard: some View {
        CardContainer(padding: 10) {
            VStack(spacing: 7) {
                // Top Row (Orange): 5 Buttons
                HStack(spacing: 3) {
                    ForEach(0..<PadZones.topButtonCount, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.orange.opacity(colorScheme == .dark ? 0.22 : 0.15))
                            .overlay(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .strokeBorder(Color.orange.opacity(0.45), lineWidth: 0.6)
                            )
                            .frame(height: 16)
                    }
                }
                .overlay(
                    Text("5 Top Buttons")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(topAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule()
                                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.88))
                        )
                )

                // Middle Row: Yellow BRT | Center Hint | Cyan VOL
                HStack(spacing: 6) {
                    VStack(spacing: 2) {
                        Image(systemName: "sun.max.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text("BRT")
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(brtAccent)
                    .frame(width: 34, height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.yellow.opacity(colorScheme == .dark ? 0.14 : 0.18))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(brtAccent.opacity(0.42), lineWidth: 0.7)
                    )

                    VStack(spacing: 3) {
                        Text("Native Trackpad")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.82))
                        Text("Applies on lift · veer off edge to cancel")
                            .font(.system(size: 9, weight: .medium))
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .padding(.horizontal, 6)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.primary.opacity(0.03))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.6)
                    )

                    VStack(spacing: 2) {
                        Image(systemName: "speaker.wave.2.fill")
                            .font(.system(size: 9, weight: .semibold))
                        Text("VOL")
                            .font(.system(size: 7.5, weight: .bold, design: .monospaced))
                    }
                    .foregroundStyle(volAccent)
                    .frame(width: 34, height: 50)
                    .background(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(Color.cyan.opacity(colorScheme == .dark ? 0.14 : 0.12))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .strokeBorder(volAccent.opacity(0.42), lineWidth: 0.7)
                    )
                }

                // Bottom Bar (Green): Double-Tap ±5s / Swipe Skip
                HStack(spacing: 6) {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 8.5, weight: .bold))
                    Spacer()
                    Text(settings.doubleTapToSeek ? "2× Tap ±5s  ·  Swipe Skip" : "Tap ±5s  ·  Swipe Skip")
                        .font(.system(size: 9.5, weight: .semibold))
                    Spacer()
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 8.5, weight: .bold))
                }
                .foregroundStyle(mediaAccent)
                .padding(.horizontal, 10)
                .frame(height: 20)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.green.opacity(colorScheme == .dark ? 0.14 : 0.12))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(mediaAccent.opacity(0.42), lineWidth: 0.7)
                )
            }
            .opacity(settings.isEnabled ? 1.0 : 0.55)
        }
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

                HStack(spacing: 8) {
                    RowIconBadge(symbol: "slider.vertical.3", tint: brtAccent)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Apply sliders on lift")
                            .font(.system(size: 12, weight: .medium))
                        Text(settings.applySlidersOnLift ? "Preview live · veer cancels" : "Live adjust · veer reverts")
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle("Apply sliders on lift", isOn: $settings.applySlidersOnLift)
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
                                .frame(width: 110)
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
    }

    private func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}

private struct CardContainer<Content: View>: View {
    var padding: CGFloat = 10
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
            )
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
                    .fill(tint.opacity(0.14))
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
                withAnimation(.easeInOut(duration: 0.18)) {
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
