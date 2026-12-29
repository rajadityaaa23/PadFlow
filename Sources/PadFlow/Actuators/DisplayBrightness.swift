import AppKit
import CoreGraphics
import Darwin
import Foundation
import IOKit

/// Brightness control for the display under the pointer:
/// - Built-in panel via dynamically loaded DisplayServices.framework.
/// - External USB-C / DisplayPort displays via dynamic IOAVService DDC/CI (VCP 0x10),
///   modeled on m1ddc / AppleSiliconDDC, running off the main thread with rate-limiting
///   and coalescing. Skips silently when no DDC-capable external monitor is present.
@MainActor
final class DisplayBrightness {
    static let shared = DisplayBrightness()

    enum TargetKind: String, Sendable {
        case builtIn = "Built-in"
        case external = "External"
        case unsupported = "DDC N/A"
    }

    struct BrightnessResult: Sendable {
        let value: Float?
        let didChange: Bool
        let target: TargetKind
    }

    private typealias GetBrightnessFn = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightnessFn = @convention(c) (CGDirectDisplayID, Float) -> Int32

    private var dsHandle: UnsafeMutableRawPointer?
    private var fnGetBrightness: GetBrightnessFn?
    private var fnSetBrightness: SetBrightnessFn?
    private let ddc = ExternalDDCWorker()
    private var reconfigRegistered = false
    private var isRunning = false

    private init() {
        loadDisplayServices()
    }

    func start() {
        isRunning = true
        if !reconfigRegistered {
            registerDisplayReconfig()
        }
        ddc.setRunning(true)
        ddc.refreshServices()
    }

    func stop() {
        isRunning = false
        if reconfigRegistered {
            CGDisplayRemoveReconfigurationCallback(displayReconfigCallback, nil)
            reconfigRegistered = false
        }
        ddc.setRunning(false)
        ddc.cancelPendingWrites()
    }

    func shutdown() {
        stop()
        if let dsHandle {
            dlclose(dsHandle)
            self.dsHandle = nil
        }
    }

    func refreshDisplays() {
        guard isRunning else { return }
        ddc.refreshServices()
    }

    fileprivate func refreshDisplaysIfRunning() {
        guard isRunning else { return }
        ddc.refreshServices()
    }

    /// Reads the cached/current brightness and display ID for the display currently under the pointer.
    var currentBrightnessInfo: (displayID: CGDirectDisplayID, value: Float?, target: TargetKind) {
        let displayID = displayUnderPointer()
        if CGDisplayIsBuiltin(displayID) != 0 {
            return (displayID, getBuiltInBrightness(displayID), .builtIn)
        }
        if let v = ddc.cachedBrightness(for: displayID) {
            return (displayID, v, .external)
        }
        return (displayID, nil, ddc.hasService(for: displayID) ? .external : .unsupported)
    }

    /// Reads the cached/current brightness for the display currently under the pointer.
    var currentBrightness: (value: Float?, target: TargetKind) {
        let info = currentBrightnessInfo
        return (info.value, info.target)
    }

    @discardableResult
    func setBrightness(target: Float, on explicitDisplayID: CGDirectDisplayID? = nil) -> BrightnessResult {
        let displayID = explicitDisplayID ?? displayUnderPointer()
        let clamped = max(0.0, min(1.0, target))
        if CGDisplayIsBuiltin(displayID) != 0 {
            guard let current = getBuiltInBrightness(displayID) else {
                return BrightnessResult(value: nil, didChange: false, target: .unsupported)
            }
            let changed = abs(clamped - current) > 0.0005
            guard changed else {
                return BrightnessResult(value: current, didChange: false, target: .builtIn)
            }
            let ok = setBuiltInBrightness(displayID, value: clamped)
            return BrightnessResult(value: ok ? clamped : current, didChange: ok, target: .builtIn)
        }

        guard ddc.hasService(for: displayID) else {
            return BrightnessResult(value: nil, didChange: false, target: .unsupported)
        }
        return ddc.set(displayID: displayID, value: clamped)
    }

    @discardableResult
    func stepBrightness(delta: Float, on explicitDisplayID: CGDirectDisplayID? = nil) -> BrightnessResult {
        let displayID = explicitDisplayID ?? displayUnderPointer()
        if CGDisplayIsBuiltin(displayID) != 0 {
            guard let current = getBuiltInBrightness(displayID) else {
                return BrightnessResult(value: nil, didChange: false, target: .unsupported)
            }
            let target = max(0.0, min(1.0, current + delta))
            let changed = abs(target - current) > 0.0005
            guard changed else {
                return BrightnessResult(value: current, didChange: false, target: .builtIn)
            }
            let ok = setBuiltInBrightness(displayID, value: target)
            return BrightnessResult(value: ok ? target : current, didChange: ok, target: .builtIn)
        }

        // External display: DDC/CI VCP 0x10 via IOAVService, off the main thread.
        guard ddc.hasService(for: displayID) else {
            return BrightnessResult(value: nil, didChange: false, target: .unsupported)
        }
        return ddc.step(displayID: displayID, delta: delta)
    }

    // MARK: - DisplayServices (Built-in)

    private func loadDisplayServices() {
        let path = "/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices"
        guard let h = dlopen(path, RTLD_LAZY) else { return }
        dsHandle = h
        if let getPtr = dlsym(h, "DisplayServicesGetBrightness") {
            fnGetBrightness = unsafeBitCast(getPtr, to: GetBrightnessFn.self)
        }
        if let setPtr = dlsym(h, "DisplayServicesSetBrightness") {
            fnSetBrightness = unsafeBitCast(setPtr, to: SetBrightnessFn.self)
        }
    }

    private func getBuiltInBrightness(_ displayID: CGDirectDisplayID) -> Float? {
        guard let fnGetBrightness else { return nil }
        var level: Float = 0
        return fnGetBrightness(displayID, &level) == 0 ? level : nil
    }

    private func setBuiltInBrightness(_ displayID: CGDirectDisplayID, value: Float) -> Bool {
        guard let fnSetBrightness else { return false }
        return fnSetBrightness(displayID, max(0.0, min(1.0, value))) == 0
    }

    private func registerDisplayReconfig() {
        let err = CGDisplayRegisterReconfigurationCallback(displayReconfigCallback, nil)
        reconfigRegistered = (err == .success)
    }

    private func displayUnderPointer() -> CGDirectDisplayID {
        let nsPoint = NSEvent.mouseLocation
        let mainHeight = CGDisplayBounds(CGMainDisplayID()).height
        let cgPoint = CGPoint(x: nsPoint.x, y: mainHeight - nsPoint.y)

        var displayID: CGDirectDisplayID = CGMainDisplayID()
        var count: UInt32 = 0
        if CGGetDisplaysWithPoint(cgPoint, 1, &displayID, &count) == .success, count > 0 {
            return displayID
        }
        return CGMainDisplayID()
    }
}

private let displayReconfigCallback: CGDisplayReconfigurationCallBack = { _, flags, _ in
    let interesting: CGDisplayChangeSummaryFlags = [
        .addFlag, .removeFlag, .enabledFlag, .disabledFlag, .movedFlag, .desktopShapeChangedFlag
    ]
    guard !flags.intersection(interesting).isEmpty else { return }
    Task { @MainActor in
        DisplayBrightness.shared.refreshDisplaysIfRunning()
    }
}

// MARK: - Dynamic Apple Silicon DDC/CI (zero external dependencies)

/// Handles dynamic IOAVService DDC/CI communication off the main thread with
/// write coalescing and a 45 ms minimum interval between I2C transactions.
/// `lock` protects `services`, `brightnessCache`, `maxValues`, `pendingWrites`, and `writeScheduled`.
private final class ExternalDDCWorker: @unchecked Sendable {
    private typealias DisplayInfoFn = @convention(c) (CGDirectDisplayID) -> Unmanaged<CFDictionary>?
    private typealias AVCreateFn = @convention(c) (CFAllocator?, io_service_t) -> Unmanaged<CFTypeRef>?
    private typealias AVWriteI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn
    private typealias AVReadI2CFn = @convention(c) (CFTypeRef, UInt32, UInt32, UnsafeMutableRawPointer, UInt32) -> IOReturn

    private static let ddcChipAddress: UInt32 = 0x37
    private static let ddcDataAddress: UInt32 = 0x51
    private static let vcpLuminance: UInt8 = 0x10
    private static let minWriteInterval: TimeInterval = 0.045

    private var coreDisplayHandle: UnsafeMutableRawPointer?
    private var ioKitHandle: UnsafeMutableRawPointer?
    private var fnDisplayInfo: DisplayInfoFn?
    private var fnAVCreate: AVCreateFn?
    private var fnAVWriteI2C: AVWriteI2CFn?
    private var fnAVReadI2C: AVReadI2CFn?

    private let queue = DispatchQueue(label: "local.padflow.ddc", qos: .userInteractive)
    private let lock = NSLock()
    private var services: [CGDirectDisplayID: CFTypeRef] = [:]
    private var brightnessCache: [CGDirectDisplayID: Float] = [:]
    private var maxValues: [CGDirectDisplayID: Int] = [:]
    private var pendingWrites: [CGDirectDisplayID: Int] = [:]
    private var lastWriteTime: CFAbsoluteTime = 0
    private var writeScheduled = false
    private var isRunning = false

    init() {
        loadSymbols()
    }

    deinit {
        if let coreDisplayHandle { dlclose(coreDisplayHandle) }
        if let ioKitHandle { dlclose(ioKitHandle) }
    }

    private func loadSymbols() {
        if let cd = dlopen("/System/Library/Frameworks/CoreDisplay.framework/CoreDisplay", RTLD_LAZY) {
            coreDisplayHandle = cd
            if let p = dlsym(cd, "CoreDisplay_DisplayCreateInfoDictionary") {
                fnDisplayInfo = unsafeBitCast(p, to: DisplayInfoFn.self)
            }
        }
        if let ik = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) {
            ioKitHandle = ik
            if let p = dlsym(ik, "IOAVServiceCreateWithService") {
                fnAVCreate = unsafeBitCast(p, to: AVCreateFn.self)
            }
            if let p = dlsym(ik, "IOAVServiceWriteI2C") {
                fnAVWriteI2C = unsafeBitCast(p, to: AVWriteI2CFn.self)
            }
            if let p = dlsym(ik, "IOAVServiceReadI2C") {
                fnAVReadI2C = unsafeBitCast(p, to: AVReadI2CFn.self)
            }
        }
    }

    func hasService(for displayID: CGDirectDisplayID) -> Bool {
        lock.withLock { services[displayID] != nil }
    }

    func cachedBrightness(for displayID: CGDirectDisplayID) -> Float? {
        lock.withLock { brightnessCache[displayID] }
    }

    func setRunning(_ running: Bool) {
        lock.withLock {
            isRunning = running
        }
    }

    func refreshServices() {
        guard let fnAVCreate, fnAVWriteI2C != nil else { return }
        queue.async { [weak self] in
            guard let self, self.lock.withLock({ self.isRunning }) else { return }
            self.scanAndMatch(fnAVCreate: fnAVCreate)
        }
    }

    func cancelPendingWrites() {
        lock.withLock {
            pendingWrites.removeAll()
        }
    }

    func set(displayID: CGDirectDisplayID, value: Float) -> DisplayBrightness.BrightnessResult {
        var didChange = false
        let clamped = max(0.0, min(1.0, value))
        var resolvedValue: Float?

        lock.withLock {
            guard services[displayID] != nil else { return }
            let maxVal = maxValues[displayID] ?? 100
            let current = brightnessCache[displayID]
            didChange = current.map { abs(clamped - $0) > 0.0005 } ?? true
            if didChange {
                brightnessCache[displayID] = clamped
                pendingWrites[displayID] = Int((clamped * Float(maxVal)).rounded())
                scheduleFlushLocked()
                resolvedValue = clamped
            } else {
                resolvedValue = current
            }
        }

        return DisplayBrightness.BrightnessResult(value: resolvedValue, didChange: didChange, target: .external)
    }

    func step(displayID: CGDirectDisplayID, delta: Float) -> DisplayBrightness.BrightnessResult {
        var nextValue: Float?
        var nextRaw: Int?
        var didChange = false

        lock.withLock {
            guard services[displayID] != nil else { return }
            let maxVal = maxValues[displayID] ?? 100
            let current = brightnessCache[displayID] ?? 0.5
            let target = max(0.0, min(1.0, current + delta))
            didChange = abs(target - current) > 0.0005
            if didChange {
                brightnessCache[displayID] = target
                nextValue = target
                nextRaw = Int((target * Float(maxVal)).rounded())
                pendingWrites[displayID] = nextRaw
                scheduleFlushLocked()
            } else {
                nextValue = current
            }
        }

        if nextRaw == nil {
            return DisplayBrightness.BrightnessResult(value: nextValue, didChange: false, target: .external)
        }
        return DisplayBrightness.BrightnessResult(value: nextValue, didChange: didChange, target: .external)
    }

    private func scheduleFlushLocked() {
        guard !writeScheduled else { return }
        writeScheduled = true
        let elapsed = CFAbsoluteTimeGetCurrent() - lastWriteTime
        let delay = max(0.0, Self.minWriteInterval - elapsed)
        queue.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.flushPendingWrites()
        }
    }

    private func flushPendingWrites() {
        let batch: [(CGDirectDisplayID, CFTypeRef, Int)] = lock.withLock {
            var out: [(CGDirectDisplayID, CFTypeRef, Int)] = []
            for (displayID, raw) in pendingWrites {
                if let svc = services[displayID] {
                    out.append((displayID, svc, raw))
                }
            }
            pendingWrites.removeAll()
            writeScheduled = false
            lastWriteTime = CFAbsoluteTimeGetCurrent()
            return out
        }

        for (_, service, rawValue) in batch {
            _ = writeLuminance(service: service, value: rawValue)
        }
    }

    private func scanAndMatch(fnAVCreate: AVCreateFn) {
        // 1. Collect online external CGDirectDisplayIDs.
        var count: UInt32 = 0
        guard CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 else {
            lock.withLock { services.removeAll(); brightnessCache.removeAll(); maxValues.removeAll() }
            return
        }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
        guard CGGetOnlineDisplayList(count, &displays, &count) == .success else { return }
        let externals = displays.prefix(Int(count)).filter { CGDisplayIsBuiltin($0) == 0 }
        guard !externals.isEmpty else {
            lock.withLock { services.removeAll(); brightnessCache.removeAll(); maxValues.removeAll() }
            return
        }

        // 2. Discover external DCPAVServiceProxy entries in IORegistry.
        struct Candidate {
            let service: CFTypeRef
            let location: String
            let productName: String?
        }
        var candidates: [Candidate] = []
        guard let matching = IOServiceMatching("DCPAVServiceProxy") else { return }
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matching, &iterator) == KERN_SUCCESS else {
            return
        }
        defer { IOObjectRelease(iterator) }

        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            var propsUnmanaged: Unmanaged<CFMutableDictionary>?
            guard IORegistryEntryCreateCFProperties(entry, &propsUnmanaged, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                  let props = propsUnmanaged?.takeRetainedValue() as? [String: Any] else {
                continue
            }
            let location = (props["Location"] as? String) ?? ""
            guard location == "External" else { continue }
            guard let avService = fnAVCreate(kCFAllocatorDefault, entry)?.takeRetainedValue() else { continue }

            var pathBuf = [CChar](repeating: 0, count: 512)
            _ = IORegistryEntryGetPath(entry, kIOServicePlane, &pathBuf)
            let regPath = String(cString: pathBuf)

            var productName: String?
            if let displayAttrs = props["DisplayAttributes"] as? [String: Any],
               let productAttrs = displayAttrs["ProductAttributes"] as? [String: Any] {
                productName = productAttrs["ProductName"] as? String
            }
            candidates.append(Candidate(service: avService, location: regPath, productName: productName))
        }

        // 3. Match external displays to DCPAVServiceProxy entries.
        var matched: [CGDirectDisplayID: CFTypeRef] = [:]
        var usedIndices: Set<Int> = []

        for displayID in externals {
            if let info = fnDisplayInfo?(displayID)?.takeRetainedValue() as? [String: Any] {
                let ioLocation = info["IODisplayLocation"] as? String
                let names = (info["DisplayProductName"] as? [String: String]).map { Array($0.values) } ?? []

                if let ioLocation,
                   let idx = candidates.indices.first(where: { !usedIndices.contains($0) && ioLocation.contains(candidates[$0].location) }) {
                    matched[displayID] = candidates[idx].service
                    usedIndices.insert(idx)
                    continue
                }
                if let idx = candidates.indices.first(where: { idx in
                    guard !usedIndices.contains(idx), let pName = candidates[idx].productName else { return false }
                    return names.contains(where: { $0.localizedCaseInsensitiveContains(pName) || pName.localizedCaseInsensitiveContains($0) })
                }) {
                    matched[displayID] = candidates[idx].service
                    usedIndices.insert(idx)
                    continue
                }
            }
        }

        // Simple single-external fallback when only 1 external display and 1 unmatched external service exist.
        let unmatchedDisplays = externals.filter { matched[$0] == nil }
        let unmatchedCandidates = candidates.indices.filter { !usedIndices.contains($0) }
        if unmatchedDisplays.count == 1, unmatchedCandidates.count == 1 {
            matched[unmatchedDisplays[0]] = candidates[unmatchedCandidates[0]].service
        }

        // 4. Probe current/max luminance for newly matched displays.
        var initialCache: [CGDirectDisplayID: Float] = [:]
        var initialMax: [CGDirectDisplayID: Int] = [:]
        for (displayID, service) in matched {
            if let reading = readLuminance(service: service) {
                let maxVal = max(1, reading.max)
                initialMax[displayID] = maxVal
                initialCache[displayID] = max(0.0, min(1.0, Float(reading.current) / Float(maxVal)))
            } else {
                initialMax[displayID] = 100
                initialCache[displayID] = lock.withLock { brightnessCache[displayID] } ?? 0.5
            }
        }

        lock.withLock {
            services = matched
            maxValues = initialMax
            brightnessCache = initialCache
        }
    }

    private func writeLuminance(service: CFTypeRef, value: Int) -> Bool {
        guard let fnAVWriteI2C else { return false }
        let clamped = max(0, min(65535, value))
        let hi = UInt8((clamped >> 8) & 0xFF)
        let lo = UInt8(clamped & 0xFF)
        var packet: [UInt8] = [0x84, 0x03, Self.vcpLuminance, hi, lo, 0x00]
        packet[5] = 0x6E ^ 0x51 ^ packet[0] ^ packet[1] ^ packet[2] ^ packet[3] ^ packet[4]

        for _ in 0..<2 {
            let status = packet.withUnsafeMutableBytes { buf -> IOReturn in
                guard let base = buf.baseAddress else { return kIOReturnBadArgument }
                return fnAVWriteI2C(service, Self.ddcChipAddress, Self.ddcDataAddress, base, UInt32(buf.count))
            }
            if status == KERN_SUCCESS {
                return true
            }
            Thread.sleep(forTimeInterval: 0.01)
        }
        return false
    }

    private func readLuminance(service: CFTypeRef) -> (current: Int, max: Int)? {
        guard let fnAVWriteI2C, let fnAVReadI2C else { return nil }
        var request: [UInt8] = [0x82, 0x01, Self.vcpLuminance, 0x00]
        request[3] = 0x6E ^ 0x51 ^ request[0] ^ request[1] ^ request[2]

        let writeStatus = request.withUnsafeMutableBytes { buf -> IOReturn in
            guard let base = buf.baseAddress else { return kIOReturnBadArgument }
            return fnAVWriteI2C(service, Self.ddcChipAddress, Self.ddcDataAddress, base, UInt32(buf.count))
        }
        guard writeStatus == KERN_SUCCESS else { return nil }

        Thread.sleep(forTimeInterval: 0.04)

        var reply = [UInt8](repeating: 0, count: 12)
        let readStatus = reply.withUnsafeMutableBytes { buf -> IOReturn in
            guard let base = buf.baseAddress else { return kIOReturnBadArgument }
            return fnAVReadI2C(service, Self.ddcChipAddress, Self.ddcDataAddress, base, UInt32(buf.count))
        }
        guard readStatus == KERN_SUCCESS, reply.count >= 10, reply[4] == Self.vcpLuminance else {
            return nil
        }
        let maxVal = (Int(reply[6]) << 8) | Int(reply[7])
        let current = (Int(reply[8]) << 8) | Int(reply[9])
        guard maxVal > 0 else { return nil }
        return (current, maxVal)
    }
}
