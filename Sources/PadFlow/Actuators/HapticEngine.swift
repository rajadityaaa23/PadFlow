import AppKit
import Darwin
import Foundation
import IOKit
import PadFlowCore

/// Trackpad haptic feedback via MultitouchSupport's private MTActuator* API,
/// loaded dynamically via dlopen/dlsym, with NSHapticFeedbackManager fallback.
@MainActor
final class HapticEngine {
    static let shared = HapticEngine()

    private typealias CreateFromDeviceIDFn = @convention(c) (UInt64) -> Unmanaged<CFTypeRef>?
    private typealias OpenFn = @convention(c) (CFTypeRef) -> IOReturn
    private typealias CloseFn = @convention(c) (CFTypeRef) -> IOReturn
    private typealias ActuateFn = @convention(c) (CFTypeRef, Int32, UInt32, Float, Float) -> IOReturn

    private var handle: UnsafeMutableRawPointer?
    private var fnCreate: CreateFromDeviceIDFn?
    private var fnOpen: OpenFn?
    private var fnClose: CloseFn?
    private var fnActuate: ActuateFn?

    private var actuators: [UInt64: CFTypeRef] = [:]
    private var burstGeneration: UInt64 = 0
    private var pendingBurstTask: Task<Void, Never>?

    private init() {
        loadFramework()
    }

    func rebuild() {
        closeAll()
        guard let fnCreate, let fnOpen else { return }
        for deviceID in MultitouchBridge.shared.connectedDeviceIDs where deviceID != 0 {
            guard let ref = fnCreate(deviceID)?.takeRetainedValue() else { continue }
            if fnOpen(ref) == KERN_SUCCESS {
                actuators[deviceID] = ref
            } else {
                _ = fnClose?(ref)
            }
        }
    }

    func stop() {
        cancelPendingPulses()
        closeAll()
    }

    func shutdown() {
        cancelPendingPulses()
        closeAll()
        if let handle {
            dlclose(handle)
            self.handle = nil
        }
    }

    func cancelPendingPulses() {
        burstGeneration &+= 1
        pendingBurstTask?.cancel()
        pendingBurstTask = nil
    }

    /// Plays a haptic pattern. The first pulse fires synchronously for instant feel;
    /// any follow-up pulses are scheduled with cancellation on new patterns, stop, or cancel.
    func play(_ pattern: HapticPattern, deviceID: UInt64? = nil) {
        cancelPendingPulses()
        guard let first = pattern.pulses.first else { return }
        let orderedRemaining = pattern.pulses.dropFirst().sorted { $0.delayMs < $1.delayMs }
        fireSingle(actuationID: first.actuationID, deviceID: deviceID)
        guard !orderedRemaining.isEmpty else { return }

        let generation = burstGeneration
        pendingBurstTask = Task { @MainActor [weak self] in
            var elapsedMs = max(0, first.delayMs)
            for pulse in orderedRemaining {
                let targetMs = max(elapsedMs, pulse.delayMs)
                let waitMs = targetMs - elapsedMs
                elapsedMs = targetMs
                if waitMs > 0 {
                    do {
                        try await Task.sleep(for: .milliseconds(waitMs))
                    } catch {
                        return
                    }
                }
                guard !Task.isCancelled, let self, self.burstGeneration == generation else { return }
                self.fireSingle(actuationID: pulse.actuationID, deviceID: deviceID)
            }
            if let self, self.burstGeneration == generation {
                self.pendingBurstTask = nil
            }
        }
    }

    /// Fires a single crisp haptic tick (IDs 3...6; default 3).
    func tick(deviceID: UInt64? = nil, actuationID: Int32 = 3) {
        play(HapticPattern(pulses: [HapticPulse(actuationID: actuationID)]), deviceID: deviceID)
    }

    private func fireSingle(actuationID: Int32, deviceID: UInt64?) {
        let id = max(3, min(6, actuationID))
        if let fnActuate {
            let ref = deviceID.flatMap { actuators[$0] } ?? actuators.values.first
            if let ref, fnActuate(ref, id, 0, 0, 0) == KERN_SUCCESS {
                return
            }
        }
        let fallbackPattern: NSHapticFeedbackManager.FeedbackPattern
        switch id {
        case 6:
            fallbackPattern = .generic
        case 4, 5:
            fallbackPattern = .alignment
        default:
            fallbackPattern = .levelChange
        }
        NSHapticFeedbackManager.defaultPerformer.perform(fallbackPattern, performanceTime: .now)
    }

    private func closeAll() {
        guard let fnClose else {
            actuators.removeAll()
            return
        }
        for ref in actuators.values {
            _ = fnClose(ref)
        }
        actuators.removeAll()
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_LAZY) else { return }
        handle = h
        if let p = dlsym(h, "MTActuatorCreateFromDeviceID") {
            fnCreate = unsafeBitCast(p, to: CreateFromDeviceIDFn.self)
        }
        if let p = dlsym(h, "MTActuatorOpen") {
            fnOpen = unsafeBitCast(p, to: OpenFn.self)
        }
        if let p = dlsym(h, "MTActuatorClose") {
            fnClose = unsafeBitCast(p, to: CloseFn.self)
        }
        if let p = dlsym(h, "MTActuatorActuate") {
            fnActuate = unsafeBitCast(p, to: ActuateFn.self)
        }
    }
}
