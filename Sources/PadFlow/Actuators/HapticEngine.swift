import AppKit
import Darwin
import Foundation
import IOKit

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
        closeAll()
    }

    func shutdown() {
        closeAll()
        if let handle {
            dlclose(handle)
            self.handle = nil
        }
    }

    /// Fires a single crisp haptic tick (IDs 3...6; default 3).
    func tick(deviceID: UInt64? = nil, actuationID: Int32 = 3) {
        let id = max(3, min(6, actuationID))
        if let fnActuate {
            let ref = deviceID.flatMap { actuators[$0] } ?? actuators.values.first
            if let ref, fnActuate(ref, id, 0, 0, 0) == KERN_SUCCESS {
                return
            }
        }
        NSHapticFeedbackManager.defaultPerformer.perform(.generic, performanceTime: .now)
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
