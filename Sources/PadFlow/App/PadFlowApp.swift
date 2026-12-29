import AppKit
import ApplicationServices
import IOKit
import os
import SwiftUI

private let mediaLog = Logger(subsystem: "local.padflow", category: "MediaBar")

@main
struct PadFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("PadFlow", systemImage: "rectangle.and.hand.point.up.left") {
            PopoverView(settings: PadSettings.shared)
        }
        .menuBarExtraStyle(.window)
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
    @ObservedObject var settings: PadSettings
    @State private var showButtonEditor = false
    // Memory-only calibration values (majorAxis scalars only, never coordinates).
    @State private var recordedFingertip: Float?
    @State private var recordedPalm: Float?
    @State private var mediaTestStatus: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Circle()
                    .fill(settings.isEnabled ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 8, height: 8)
                Toggle(settings.isEnabled ? "PadFlow: On" : "PadFlow: Off", isOn: $settings.isEnabled)
                    .toggleStyle(.switch)
                    .font(.headline)
            }

            Divider()

            // Only live telemetry & calibration stats refresh at 30 Hz so controls/TextFields stay crisp.
            TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                let s = RouterOwner.shared.snapshot
                let trusted = AXIsProcessTrusted()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(s.phaseLabel)
                            .font(.system(.subheadline, design: .monospaced).bold())
                        Spacer()
                        Text("Devices: \(MultitouchBridge.shared.connectedDeviceIDs.count)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        Circle()
                            .fill(trusted ? Color.green : Color.red)
                            .frame(width: 8, height: 8)
                        Text("\(PadSettings.accessibilitySettingLabel): \(trusted ? "granted" : "NOT granted")")
                            .font(.caption)
                    }

                    if !s.touches.isEmpty {
                        Text("Fingers: \(s.fingers)   Contacts: \(s.touches.count)")
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.secondary)
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Text("HUD Mode")
                    .font(.caption.bold())
                Picker("HUD Mode", selection: $settings.hudMode) {
                    ForEach(HUDMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)

                Text("Bottom Edge Mode")
                    .font(.caption.bold())
                Picker("Bottom Edge", selection: $settings.bottomEdgeMode) {
                    ForEach(BottomEdgeMode.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Edge Sizes")
                        .font(.caption.bold())
                    Spacer()
                    Button("Reset") {
                        settings.resetEdgeSizes()
                    }
                    .font(.caption2)
                }
                HStack {
                    Text(String(format: "Sides  %.0f%%", settings.sideEdgeWidth * 100))
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 84, alignment: .leading)
                    Slider(value: $settings.sideEdgeWidth, in: 0.04...0.16, step: 0.01)
                }
                HStack {
                    Text(String(format: "Top    %.0f%%", settings.topEdgeHeight * 100))
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 84, alignment: .leading)
                    Slider(value: $settings.topEdgeHeight, in: 0.08...0.24, step: 0.01)
                }
                HStack {
                    Text(String(format: "Bottom %.0f%%", settings.bottomEdgeHeight * 100))
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 84, alignment: .leading)
                    Slider(value: $settings.bottomEdgeHeight, in: 0.08...0.22, step: 0.01)
                }
                Text("Top and bottom rows own the corners.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("Media Bar Diagnostics (Temp)")
                    .font(.caption.bold())
                HStack(spacing: 6) {
                    Button("Test Previous") {
                        scheduleMediaTest(label: "Previous") { SyntheticEvents.previousTrack() }
                    }
                    Button("Test Next") {
                        scheduleMediaTest(label: "Next") { SyntheticEvents.nextTrack() }
                    }
                    Button("Test +5s") {
                        scheduleMediaTest(label: "+5s (Right Arrow)") { SyntheticEvents.seekRight() }
                    }
                }
                .font(.caption)
                Text(mediaTestStatus ?? "Arms 3s timer — click a media player after clicking.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Divider()

            DisclosureGroup("Customize Buttons", isExpanded: $showButtonEditor) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(settings.topButtons.indices, id: \.self) { idx in
                        HStack(spacing: 6) {
                            Text("\(idx + 1).")
                                .font(.system(.caption, design: .monospaced))
                                .frame(width: 16, alignment: .trailing)
                            TextField("Label", text: Binding(
                                get: { settings.topButtons[idx].label },
                                set: { settings.setTopButtonLabel(idx, label: $0) }
                            ))
                            .textFieldStyle(.roundedBorder)
                            .font(.caption)
                            Picker("Action", selection: Binding(
                                get: { settings.topButtons[idx].action },
                                set: { settings.setTopButtonAction(idx, action: $0) }
                            )) {
                                ForEach(TopButtonAction.allCases) { action in
                                    Text(action.defaultLabel).tag(action)
                                }
                            }
                            .labelsHidden()
                            .frame(width: 112)
                        }
                    }
                    HStack {
                        Spacer()
                        Button("Reset Defaults") {
                            settings.resetTopButtons()
                        }
                        .font(.caption2)
                    }
                }
                .padding(.top, 4)
            }
            .font(.caption.bold())

            Divider()

            VStack(alignment: .leading, spacing: 5) {
                Text("Calibration (majorAxis, memory only)")
                    .font(.caption.bold())
                TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
                    let s = RouterOwner.shared.snapshot
                    let liveMajor = s.touches.first?.majorAxis
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "Live: %@   Min: %@   Max: %@",
                                    liveMajor.map { String(format: "%.1f", $0) } ?? "--",
                                    s.sessionMinMajorAxis.map { String(format: "%.1f", $0) } ?? "--",
                                    s.sessionMaxMajorAxis.map { String(format: "%.1f", $0) } ?? "--"))
                            .font(.system(.caption, design: .monospaced))
                        HStack(spacing: 6) {
                            Button("Record fingertip") {
                                recordedFingertip = liveMajor ?? s.lastMajorAxis
                            }
                            .disabled(liveMajor == nil && s.lastMajorAxis == nil)
                            Button("Record palm") {
                                recordedPalm = liveMajor ?? s.lastMajorAxis
                            }
                            .disabled(liveMajor == nil && s.lastMajorAxis == nil)
                            Button("Clear") {
                                recordedFingertip = nil
                                recordedPalm = nil
                                RouterOwner.shared.resetCalibrationStats()
                            }
                        }
                        .font(.caption)
                    }
                }
                Text(String(format: "Fingertip: %@   Palm: %@",
                            recordedFingertip.map { String(format: "%.1f", $0) } ?? "--",
                            recordedPalm.map { String(format: "%.1f", $0) } ?? "--"))
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)

                HStack {
                    Text(String(format: "Palm ≥ %.1f", settings.palmMajorAxisThreshold))
                        .font(.system(.caption, design: .monospaced))
                        .frame(width: 84, alignment: .leading)
                    Slider(value: $settings.palmMajorAxisThreshold, in: 5.0...40.0, step: 0.5)
                }
                Button("Reset palm threshold") {
                    settings.palmMajorAxisThreshold = RouterOwner.defaultPalmMajorAxisThreshold
                }
                .font(.caption2)
            }

            Divider()

            Toggle("Launch at Login", isOn: Binding(
                get: { settings.launchAtLogin },
                set: { settings.setLaunchAtLogin($0) }
            ))
            .font(.caption)

            if let err = settings.launchAtLoginError {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                Spacer()
                Button("Quit PadFlow") { NSApp.terminate(nil) }
                    .font(.caption)
            }
        }
        .padding(12)
        .frame(width: 344, alignment: .leading)
        .onAppear {
            settings.refreshLaunchAtLoginStatus()
        }
    }

    private func scheduleMediaTest(label: String, action: @escaping @MainActor @Sendable () -> Void) {
        mediaTestStatus = "Waiting 3s for \(label)…"
        mediaLog.info("[c] popover-test-armed target=\(label, privacy: .public) delaySeconds=3")
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            mediaLog.info("[c] actuator-called target=\(label, privacy: .public) source=popoverTestButton")
            action()
            mediaTestStatus = "Fired \(label)"
        }
    }
}
