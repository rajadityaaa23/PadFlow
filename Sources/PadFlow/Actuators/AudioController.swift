import CoreAudio
import Foundation

/// Controls default output device volume and mute via CoreAudio, following
/// default-device changes (speakers / headphones / AirPods) with media-key fallback.
@MainActor
final class AudioController {
    static let shared = AudioController()

    private var defaultDeviceID: AudioDeviceID = kAudioObjectUnknown
    private var deviceListenerBlock: AudioObjectPropertyListenerBlock?
    private let listenerQueue = DispatchQueue(label: "local.padflow.audio-listener")
    private var isRunning = false

    private init() {
        defaultDeviceID = Self.fetchDefaultOutputDevice()
    }

    func start() {
        isRunning = true
        defaultDeviceID = Self.fetchDefaultOutputDevice()
        if deviceListenerBlock == nil {
            installDefaultDeviceListener()
        }
    }

    func shutdown() {
        isRunning = false
        guard let block = deviceListenerBlock else { return }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        AudioObjectRemovePropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            listenerQueue,
            block
        )
        deviceListenerBlock = nil
    }

    func refreshDefaultDevice() {
        defaultDeviceID = Self.fetchDefaultOutputDevice()
    }

    fileprivate func refreshDefaultDeviceIfRunning() {
        guard isRunning else { return }
        refreshDefaultDevice()
    }

    var activeDeviceID: AudioDeviceID {
        defaultDeviceID != kAudioObjectUnknown ? defaultDeviceID : Self.fetchDefaultOutputDevice()
    }

    /// Current output volume in 0.0...1.0, or nil if the active device exposes no scalar volume.
    var volume: Float? {
        getVolume(device: defaultDeviceID)
    }

    /// Current mute state, or nil if unreadable.
    var isMuted: Bool? {
        getMute(device: defaultDeviceID)
    }

    /// Sets output volume directly to `value` on the specified (or current default) device.
    /// Optionally unmutes when raising volume, or restores an explicit mute state on revert.
    @discardableResult
    func applyVolume(
        _ value: Float,
        on explicitDeviceID: AudioDeviceID? = nil,
        unmuteIfRaising: Bool = false,
        explicitMute: Bool? = nil
    ) -> (value: Float?, didChange: Bool) {
        let device = explicitDeviceID.flatMap { $0 != kAudioObjectUnknown ? $0 : nil } ?? activeDeviceID
        guard device != kAudioObjectUnknown else {
            return (nil, false)
        }
        let target = max(0.0, min(1.0, value))
        let current = getVolume(device: device)
        let volumeChanged = current.map { abs(target - $0) > 0.0005 } ?? true
        var applied = false
        if volumeChanged {
            applied = setVolume(target, device: device)
        }
        if let explicitMute, getMute(device: device) != explicitMute {
            _ = setMute(explicitMute, device: device)
        } else if unmuteIfRaising, (applied || !volumeChanged), getMute(device: device) == true {
            _ = setMute(false, device: device)
        }
        return (applied ? target : current, applied)
    }

    /// Adjusts output volume by `delta` (positive or negative).
    /// Returns the resulting volume (when readable) and whether a change actually occurred.
    @discardableResult
    func stepVolume(delta: Float, on explicitDeviceID: AudioDeviceID? = nil) -> (value: Float?, didChange: Bool) {
        let device = explicitDeviceID.flatMap { $0 != kAudioObjectUnknown ? $0 : nil } ?? activeDeviceID
        guard device != kAudioObjectUnknown else {
            if delta > 0 { SyntheticEvents.soundUp() } else if delta < 0 { SyntheticEvents.soundDown() }
            return (nil, delta != 0)
        }

        if let current = getVolume(device: device) {
            let target = max(0.0, min(1.0, current + delta))
            let changed = abs(target - current) > 0.0005
            if !changed {
                return (current, false)
            }
            if setVolume(target, device: device) {
                // Unmute automatically when raising volume above zero from a muted state.
                if delta > 0, getMute(device: device) == true {
                    _ = setMute(false, device: device)
                }
                return (target, true)
            }
        }

        // Fallback to macOS system media keys when CoreAudio scalar volume isn't settable.
        if delta > 0 {
            SyntheticEvents.soundUp()
        } else if delta < 0 {
            SyntheticEvents.soundDown()
        }
        return (getVolume(device: device), delta != 0)
    }

    @discardableResult
    func toggleMute() -> Bool? {
        let device = defaultDeviceID != kAudioObjectUnknown ? defaultDeviceID : Self.fetchDefaultOutputDevice()
        if device != kAudioObjectUnknown, let muted = getMute(device: device) {
            let next = !muted
            if setMute(next, device: device) {
                return next
            }
        }
        SyntheticEvents.muteToggleKey()
        return nil
    }

    // MARK: - CoreAudio Helpers

    private func installDefaultDeviceListener() {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            Task { @MainActor in
                AudioController.shared.refreshDefaultDeviceIfRunning()
            }
        }
        let status = AudioObjectAddPropertyListenerBlock(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            listenerQueue,
            block
        )
        if status == noErr {
            deviceListenerBlock = block
        }
    }

    private static func fetchDefaultOutputDevice() -> AudioDeviceID {
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var deviceID = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        let status = AudioObjectGetPropertyData(
            AudioObjectID(kAudioObjectSystemObject),
            &addr,
            0,
            nil,
            &size,
            &deviceID
        )
        return status == noErr ? deviceID : kAudioObjectUnknown
    }

    private func volumeAddress(element: AudioObjectPropertyElement) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyVolumeScalar,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: element
        )
    }

    private func muteAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    private func isSettable(_ device: AudioDeviceID, address: inout AudioObjectPropertyAddress) -> Bool {
        guard AudioObjectHasProperty(device, &address) else { return false }
        var settable: DarwinBoolean = false
        let status = AudioObjectIsPropertySettable(device, &address, &settable)
        return status == noErr && settable.boolValue
    }

    private func readFloat(_ device: AudioDeviceID, address: inout AudioObjectPropertyAddress) -> Float? {
        guard AudioObjectHasProperty(device, &address) else { return nil }
        var value: Float32 = 0
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value)
        return status == noErr ? value : nil
    }

    private func writeFloat(_ device: AudioDeviceID, address: inout AudioObjectPropertyAddress, value: Float) -> Bool {
        var v: Float32 = max(0.0, min(1.0, value))
        let size = UInt32(MemoryLayout<Float32>.size)
        return AudioObjectSetPropertyData(device, &address, 0, nil, size, &v) == noErr
    }

    private func getVolume(device: AudioDeviceID) -> Float? {
        guard device != kAudioObjectUnknown else { return nil }
        var main = volumeAddress(element: kAudioObjectPropertyElementMain)
        if let v = readFloat(device, address: &main) { return v }
        var left = volumeAddress(element: 1)
        var right = volumeAddress(element: 2)
        let lv = readFloat(device, address: &left)
        let rv = readFloat(device, address: &right)
        switch (lv, rv) {
        case let (l?, r?): return 0.5 * (l + r)
        case let (l?, nil): return l
        case let (nil, r?): return r
        default: return nil
        }
    }

    private func setVolume(_ value: Float, device: AudioDeviceID) -> Bool {
        var main = volumeAddress(element: kAudioObjectPropertyElementMain)
        if isSettable(device, address: &main) {
            return writeFloat(device, address: &main, value: value)
        }
        var wroteAny = false
        for channel: AudioObjectPropertyElement in [1, 2] {
            var addr = volumeAddress(element: channel)
            if isSettable(device, address: &addr), writeFloat(device, address: &addr, value: value) {
                wroteAny = true
            }
        }
        return wroteAny
    }

    private func getMute(device: AudioDeviceID) -> Bool? {
        guard device != kAudioObjectUnknown else { return nil }
        var addr = muteAddress()
        guard AudioObjectHasProperty(device, &addr) else { return nil }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &muted)
        return status == noErr ? (muted != 0) : nil
    }

    private func setMute(_ muted: Bool, device: AudioDeviceID) -> Bool {
        var addr = muteAddress()
        guard isSettable(device, address: &addr) else { return false }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectSetPropertyData(device, &addr, 0, nil, size, &val) == noErr
    }
}
