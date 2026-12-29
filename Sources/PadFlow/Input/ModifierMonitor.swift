import CoreGraphics

/// Tracks the trigger key by hardware keycode and device-specific flag bit.
struct ModifierMonitor {
    struct Key { let code: Int64; let deviceMask: UInt64; let sibling: UInt64; let flag: CGEventFlags }

    static let rightCommand = Key(code: 0x36, deviceMask: 0x10, sibling: 0x08, flag: .maskCommand)

    var key = rightCommand
    private(set) var isDown = false

    /// Returns the new state if the trigger changed.
    mutating func update(_ event: CGEvent) -> Bool? {
        guard event.getIntegerValueField(.keyboardEventKeycode) == key.code else { return nil }
        return set(event.flags)
    }

    /// Re-read after the tap was disabled or the Mac slept, so a missed key-up cannot stick.
    /// Falls back to hardware keyState when flagsState omits device-specific modifier bits.
    mutating func resync() -> Bool? {
        let flags = CGEventSource.flagsState(.hidSystemState)
        let down = (flags.rawValue & key.deviceMask != 0)
            || CGEventSource.keyState(.hidSystemState, key: CGKeyCode(key.code))
        guard down != isDown else { return nil }
        isDown = down
        return down
    }

    private mutating func set(_ flags: CGEventFlags) -> Bool? {
        let down = flags.rawValue & key.deviceMask != 0
        guard down != isDown else { return nil }
        isDown = down
        return down
    }

    /// Removes the trigger's modifier so passed-through clicks and scrolls act normally.
    func strip(_ event: CGEvent) {
        var raw = event.flags.rawValue & ~key.deviceMask
        if raw & key.sibling == 0 { raw &= ~key.flag.rawValue }
        event.flags = CGEventFlags(rawValue: raw)
    }
}
