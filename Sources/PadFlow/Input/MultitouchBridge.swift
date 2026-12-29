import AppKit
import CMultitouch
import Darwin
import Foundation

/// Immutable Swift snapshot of a single finger contact.
public struct TouchSample: Sendable, Hashable {
    public let id: Int32
    public let state: Int32
    public let x: Float            // 0.0 (left) ... 1.0 (right)
    public let y: Float            // 0.0 (bottom) ... 1.0 (top)
    public let vx: Float
    public let vy: Float
    public let majorAxis: Float    // Used for palm rejection
    public let minorAxis: Float
    public let size: Float         // zTotal

    /// True when the finger is physically making contact with the glass.
    public var isTouching: Bool { state == 4 }
}

public struct TouchFrame: Sendable {
    public let deviceID: UInt64
    public let timestamp: Double
    public let touches: [TouchSample]
}

/// Dynamically binds Apple's private MultitouchSupport.framework via dlopen,
/// attaches to all connected trackpads (built-in + Magic Trackpad),
/// and re-binds cleanly after sleep/wake.
public final class MultitouchBridge: @unchecked Sendable {
    public static let shared = MultitouchBridge()

    private typealias CreateListFn = @convention(c) () -> Unmanaged<CFArray>?
    private typealias RegisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallbackFunction) -> Void
    private typealias UnregisterCallbackFn = @convention(c) (MTDeviceRef, MTContactCallbackFunction) -> Void
    private typealias DeviceStartFn = @convention(c) (MTDeviceRef, Int32) -> Void
    private typealias DeviceStopFn = @convention(c) (MTDeviceRef) -> Void
    private typealias GetDeviceIDFn = @convention(c) (MTDeviceRef, UnsafeMutablePointer<UInt64>) -> Int32
    private typealias IsBuiltInFn = @convention(c) (MTDeviceRef) -> Bool

    private var handle: UnsafeMutableRawPointer?
    private var fnCreateList: CreateListFn?
    private var fnRegister: RegisterCallbackFn?
    private var fnUnregister: UnregisterCallbackFn?
    private var fnStart: DeviceStartFn?
    private var fnStop: DeviceStopFn?
    private var fnGetDeviceID: GetDeviceIDFn?
    private var fnIsBuiltIn: IsBuiltInFn?

    private let lock = NSLock()
    private var activeDevices: [MTDeviceRef] = []
    private var deviceIDMap: [UInt: UInt64] = [:]
    private var wakeObserver: NSObjectProtocol?
    private var onFrameHandler: ((TouchFrame) -> Void)?

    private init() {
        loadFramework()
    }

    deinit {
        stop()
        if let handle { dlclose(handle) }
    }

    private func loadFramework() {
        let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"
        guard let h = dlopen(path, RTLD_LAZY) else {
            NSLog("[MultitouchBridge] Failed to dlopen MultitouchSupport.framework")
            return
        }
        handle = h

        func sym<T>(_ name: String, as type: T.Type) -> T? {
            guard let ptr = dlsym(h, name) else { return nil }
            return unsafeBitCast(ptr, to: type)
        }

        fnCreateList = sym("MTDeviceCreateList", as: CreateListFn.self)
        fnRegister = sym("MTRegisterContactFrameCallback", as: RegisterCallbackFn.self)
        fnUnregister = sym("MTUnregisterContactFrameCallback", as: UnregisterCallbackFn.self)
        fnStart = sym("MTDeviceStart", as: DeviceStartFn.self)
        fnStop = sym("MTDeviceStop", as: DeviceStopFn.self)
        fnGetDeviceID = sym("MTDeviceGetDeviceID", as: GetDeviceIDFn.self)
        fnIsBuiltIn = sym("MTDeviceIsBuiltIn", as: IsBuiltInFn.self)
    }

    public func start(onFrame: @escaping (TouchFrame) -> Void) {
        lock.lock()
        onFrameHandler = onFrame
        lock.unlock()

        attachAllDevices()

        if wakeObserver == nil {
            wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didWakeNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                // Give macOS HID stack a short beat to re-enumerate trackpads after wake.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self?.restartDevices()
                }
            }
        }
    }

    public func stop() {
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        detachAllDevices()
        lock.lock()
        onFrameHandler = nil
        lock.unlock()
    }

    public func restartDevices() {
        detachAllDevices()
        attachAllDevices()
    }

    /// Returns currently attached hardware device IDs (pass to MTActuatorCreateFromDeviceID).
    public var connectedDeviceIDs: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return Array(deviceIDMap.values)
    }

    private func attachAllDevices() {
        guard let fnCreateList, let fnRegister, let fnStart else { return }
        guard let list = fnCreateList()?.takeRetainedValue() else { return }

        let count = CFArrayGetCount(list)
        lock.lock()
        defer { lock.unlock() }

        for i in 0..<count {
            guard let rawPtr = CFArrayGetValueAtIndex(list, i) else { continue }
            let device = UnsafeMutableRawPointer(mutating: rawPtr)
            var devID: UInt64 = 0
            _ = fnGetDeviceID?(device, &devID)

            // Store pointer key -> deviceID for fast lookup inside real-time C callback.
            deviceIDMap[UInt(bitPattern: device)] = devID
            activeDevices.append(device)

            fnRegister(device, mtContactCallback)
            fnStart(device, 0)
        }
    }

    private func detachAllDevices() {
        lock.lock()
        let devices = activeDevices
        activeDevices.removeAll()
        deviceIDMap.removeAll()
        lock.unlock()

        for device in devices {
            fnUnregister?(device, mtContactCallback)
            fnStop?(device)
        }
    }

    fileprivate func handleCallback(
        device: MTDeviceRef?,
        touches: UnsafeMutablePointer<MTTouch>?,
        numTouches: Int32,
        timestamp: Double
    ) {
        lock.lock()
        let handler = onFrameHandler
        let devID = device.flatMap { deviceIDMap[UInt(bitPattern: $0)] } ?? 0
        lock.unlock()

        guard let handler else { return }

        var samples: [TouchSample] = []
        if let touches, numTouches > 0 {
            samples.reserveCapacity(Int(numTouches))
            for i in 0..<Int(numTouches) {
                let t = touches[i]
                samples.append(TouchSample(
                    id: t.pathIndex,
                    state: t.state,
                    x: t.normalizedVector.position.x,
                    y: t.normalizedVector.position.y,
                    vx: t.normalizedVector.velocity.x,
                    vy: t.normalizedVector.velocity.y,
                    majorAxis: t.majorAxis,
                    minorAxis: t.minorAxis,
                    size: t.zTotal
                ))
            }
        }

        handler(TouchFrame(deviceID: devID, timestamp: timestamp, touches: samples))
    }
}

private let mtContactCallback: MTContactCallbackFunction = { device, touches, numTouches, timestamp, _ in
    MultitouchBridge.shared.handleCallback(
        device: device,
        touches: touches,
        numTouches: numTouches,
        timestamp: timestamp
    )
    return 0
}
