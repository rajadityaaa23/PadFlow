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

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let interceptor = EventTapInterceptor()
    private var retry: Timer?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        let prompt = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([prompt: true] as CFDictionary)

        MultitouchBridge.shared.start { SessionStateMachine.shared.handle($0) }
        watchHotPlug()

        if !interceptor.start() {
            retry = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
                if self?.interceptor.start() == true { timer.invalidate() }
            }
        }
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            SessionStateMachine.shared.reset()
            self?.interceptor.recover()
        }
    }

    /// Re-attach when a Magic Trackpad connects or disconnects.
    private func watchHotPlug() {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { return }
        IONotificationPortSetDispatchQueue(port, .main)
        let changed: IOServiceMatchingCallback = { _, iterator in
            var found = false
            while case let service = IOIteratorNext(iterator), service != 0 {
                IOObjectRelease(service)
                found = true
            }
            guard found else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                SessionStateMachine.shared.reset()
                MultitouchBridge.shared.restartDevices()
            }
        }
        for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
            var iterator: io_iterator_t = 0
            IOServiceAddMatchingNotification(port, kind, IOServiceMatching("AppleMultitouchDevice"),
                                             changed, nil, &iterator)
            // Drain to arm the notification, without restarting at launch.
            while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }
        }
    }
}

struct DebugView: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1.0 / 30)) { _ in
            let s = SessionStateMachine.shared.snapshot
            VStack(alignment: .leading, spacing: 6) {
                Text(s.state.rawValue).font(.title2.bold())
                Text("Fingers: \(s.fingers)   Contacts: \(s.touches.count)")
                Text("Devices: \(MultitouchBridge.shared.connectedDeviceIDs.count)")
                Text("Accessibility: \(AXIsProcessTrusted() ? "granted" : "NOT granted")")
                ForEach(s.touches, id: \.self) { t in
                    Text(String(format: "x %.3f  y %.3f  major %.1f", t.x, t.y, t.majorAxis))
                }
                Divider()
                Button("Quit PadFlow") { NSApp.terminate(nil) }
            }
            .font(.system(.body, design: .monospaced))
            .padding()
            .frame(width: 320, alignment: .leading)
        }
    }
}
