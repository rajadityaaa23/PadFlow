import AppKit
import ApplicationServices
import IOKit
import SwiftUI

@main
struct PadFlowApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra("PadFlow", systemImage: "rectangle.and.hand.point.up.left") {
            DebugView()
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let interceptor = EventTapInterceptor.shared
    private var retry: Timer?
    private var wakeObserver: NSObjectProtocol?
    private var hotPlugPort: IONotificationPortRef?
    private var hotPlugIterators: [io_iterator_t] = []
    private var recoveryWorkItem: DispatchWorkItem?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        // Use the string constant directly to avoid Swift 6 concurrency warning on kAXTrustedCheckOptionPrompt.
        let options = ["AXTrustedCheckOptionPrompt" as CFString: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)

        MultitouchBridge.shared.start { SessionStateMachine.shared.handle($0) }
        watchHotPlug()

        if !interceptor.start() {
            retry = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    if self?.interceptor.start() == true {
                        self?.retry?.invalidate()
                        self?.retry = nil
                    }
                }
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.scheduleRecovery()
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        recoveryWorkItem?.cancel()
        recoveryWorkItem = nil
        retry?.invalidate()
        retry = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        for iterator in hotPlugIterators {
            IOObjectRelease(iterator)
        }
        hotPlugIterators.removeAll()
        if let port = hotPlugPort {
            IONotificationPortDestroy(port)
            hotPlugPort = nil
        }
        interceptor.shutdown()
        MultitouchBridge.shared.stop()
    }

    /// Single owner for wake and Magic Trackpad hot-plug recovery.
    private func scheduleRecovery() {
        recoveryWorkItem?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                MultitouchBridge.shared.restartDevices()
                self?.interceptor.recoverAfterDeviceChange()
            }
        }
        recoveryWorkItem = work
        // Give macOS HID stack a short beat to re-enumerate trackpads.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    /// Re-attach when a Magic Trackpad connects or disconnects.
    private func watchHotPlug() {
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
            IOServiceAddMatchingNotification(port, kind, IOServiceMatching("AppleMultitouchDevice"),
                                             changed, refcon, &iterator)
            // Drain to arm the notification, without restarting at launch.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
            if iterator != 0 { hotPlugIterators.append(iterator) }
        }
    }
}

struct DebugView: View {
    @State private var palmThreshold: Float = SessionStateMachine.shared.palmMajorAxisThreshold
    @State private var tapDeadzone: Float = SessionStateMachine.shared.tapDeadzone
    // Memory-only calibration values (majorAxis scalars only, never coordinates).
    @State private var recordedFingertip: Float?
    @State private var recordedPalm: Float?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let s = SessionStateMachine.shared.snapshot
            VStack(alignment: .leading, spacing: 8) {
                Text(s.state.rawValue).font(.title2.bold())
                Text("Fingers: \(s.fingers)   Contacts: \(s.touches.count)")
                Text("Devices: \(MultitouchBridge.shared.connectedDeviceIDs.count)")
                Text("Accessibility: \(AXIsProcessTrusted() ? "granted" : "NOT granted")")
                ForEach(s.touches, id: \.self) { t in
                    Text(String(format: "x %.3f  y %.3f  major %.1f", t.x, t.y, t.majorAxis))
                }

                Divider()

                VStack(alignment: .leading, spacing: 4) {
                    Text("Calibration (majorAxis, memory only)")
                        .font(.caption.bold())
                    let liveMajor = s.touches.first?.majorAxis
                    Text(String(format: "Live: %@   Min: %@   Max: %@",
                                liveMajor.map { String(format: "%.1f", $0) } ?? "--",
                                s.sessionMinMajorAxis.map { String(format: "%.1f", $0) } ?? "--",
                                s.sessionMaxMajorAxis.map { String(format: "%.1f", $0) } ?? "--"))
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
                            SessionStateMachine.shared.resetCalibrationStats()
                        }
                    }
                    Text(String(format: "Fingertip: %@   Palm: %@",
                                recordedFingertip.map { String(format: "%.1f", $0) } ?? "--",
                                recordedPalm.map { String(format: "%.1f", $0) } ?? "--"))

                    HStack {
                        Text(String(format: "Palm ≥ %.1f", palmThreshold))
                            .frame(width: 96, alignment: .leading)
                        Slider(value: $palmThreshold, in: 5.0...40.0, step: 0.5)
                            .onChange(of: palmThreshold) { _, newValue in
                                SessionStateMachine.shared.palmMajorAxisThreshold = newValue
                            }
                    }
                    HStack {
                        Text(String(format: "Deadzone %.3f", tapDeadzone))
                            .frame(width: 112, alignment: .leading)
                        Slider(value: $tapDeadzone, in: 0.005...0.050, step: 0.001)
                            .onChange(of: tapDeadzone) { _, newValue in
                                SessionStateMachine.shared.tapDeadzone = newValue
                            }
                    }
                    Button("Reset thresholds") {
                        palmThreshold = SessionStateMachine.defaultPalmMajorAxisThreshold
                        tapDeadzone = SessionStateMachine.defaultTapDeadzone
                        SessionStateMachine.shared.palmMajorAxisThreshold = palmThreshold
                        SessionStateMachine.shared.tapDeadzone = tapDeadzone
                    }
                    .font(.caption)
                }

                Divider()
                Button("Quit PadFlow") { NSApp.terminate(nil) }
            }
            .font(.system(.body, design: .monospaced))
            .padding()
            .frame(width: 340, alignment: .leading)
        }
    }
}
