import AppKit

final class EventTapInterceptor {
    private var tap: CFMachPort?
    private var monitor = ModifierMonitor()
    private let machine = SessionStateMachine.shared
    private var anchor: CGPoint?
    private var swallowedButtons: Set<Int64> = []

    /// Fails until Accessibility is granted.
    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.flagsChanged, .mouseMoved, .scrollWheel,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            let me = Unmanaged<EventTapInterceptor>.fromOpaque(refcon!).takeUnretainedValue()
            return me.handle(type, event) ? Unmanaged.passUnretained(event) : nil
        }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        tap = port
        CFRunLoopAddSource(CFRunLoopGetMain(), CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func recover() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        if let down = monitor.resync() { machine.setTrigger(down); anchor = nil }
    }

    /// Returns false to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recover()
            return true
        }
        if type == .flagsChanged {
            if let down = monitor.update(event) { machine.setTrigger(down); anchor = nil }
            return true
        }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        // Always pair a swallowed mouse-down with its mouse-up.
        if (type == .leftMouseUp || type == .rightMouseUp), swallowedButtons.remove(button) != nil { return false }
        guard monitor.isDown else { return true }

        let state = machine.snapshot.state
        if state != .active { anchor = nil }

        switch type {
        case .mouseMoved, .scrollWheel:
            if state == .active {
                if type == .mouseMoved {
                    // Swallowing alone may not stop the pointer, so also pin it.
                    let point = anchor ?? event.location
                    anchor = point
                    CGWarpMouseCursorPosition(point)
                }
                return false
            }
        case .leftMouseDown, .rightMouseDown:
            if !machine.allowsClick { swallowedButtons.insert(button); return false }
        case .leftMouseDragged, .rightMouseDragged:
            if swallowedButtons.contains(button) { return false }
        default: break
        }
        monitor.strip(event)
        return true
    }
}
