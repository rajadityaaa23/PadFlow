import AppKit
@preconcurrency import CoreGraphics

@MainActor
final class EventTapInterceptor {
    static let shared = EventTapInterceptor()

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private var monitor = ModifierMonitor()
    private let machine = SessionStateMachine.shared
    private var anchor: CGPoint?
    private var didAlterCursor = false
    private var swallowedButtons: Set<Int64> = []

    /// Fails until Accessibility is granted.
    func start() -> Bool {
        if tap != nil { return true }
        let types: [CGEventType] = [.flagsChanged, .mouseMoved, .scrollWheel,
            .leftMouseDown, .leftMouseUp, .leftMouseDragged,
            .rightMouseDown, .rightMouseUp, .rightMouseDragged]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            // Tap source is attached exclusively to CFRunLoopGetMain().
            return MainActor.assumeIsolated {
                let me = Unmanaged<EventTapInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type, event) ? Unmanaged.passUnretained(event) : nil
            }
        }
        guard let port = CGEvent.tapCreate(tap: .cghidEventTap, place: .headInsertEventTap,
            options: .defaultTap, eventsOfInterest: mask, callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return false }
        let source = CFMachPortCreateRunLoopSource(nil, port, 0)
        tap = port
        runLoopSource = source
        if let source {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        }
        CGEvent.tapEnable(tap: port, enable: true)
        return true
    }

    func recover() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        if let down = monitor.resync() {
            machine.setTrigger(down)
            ZoneRouter.shared.setTrigger(down)
            anchor = nil
            if !down {
                swallowedButtons.removeAll()
                restoreCursorAssociation()
            }
        }
    }

    /// Re-enables the tap and resets transient device state while preserving the held trigger.
    func recoverAfterDeviceChange() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        _ = monitor.resync()
        let held = monitor.isDown
        machine.reset(triggerHeld: held)
        ZoneRouter.shared.setTrigger(held)
        anchor = nil
        if !held {
            swallowedButtons.removeAll()
            restoreCursorAssociation()
        }
    }

    func shutdown() {
        restoreCursorAssociation()
        swallowedButtons.removeAll()
        anchor = nil
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
            CFMachPortInvalidate(tap)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        runLoopSource = nil
        tap = nil
    }

    func restoreCursorAssociation() {
        if didAlterCursor {
            CGAssociateMouseAndMouseCursorPosition(1)
            didAlterCursor = false
        }
    }

    /// Returns false to swallow the event.
    private func handle(_ type: CGEventType, _ event: CGEvent) -> Bool {
        // Always let PadFlow's own synthesized events pass through untouched.
        if SyntheticEvents.isSynthetic(event) {
            return true
        }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            recover()
            return true
        }
        if type == .flagsChanged {
            let fine = event.flags.contains(.maskShift) && event.flags.contains(.maskAlternate)
            ZoneRouter.shared.setFineControl(fine)
            if let down = monitor.update(event) {
                machine.setTrigger(down)
                ZoneRouter.shared.setTrigger(down)
                anchor = nil
                if !down {
                    swallowedButtons.removeAll()
                    restoreCursorAssociation()
                }
            }
            return true
        }
        let button = event.getIntegerValueField(.mouseEventButtonNumber)
        // Always pair a swallowed mouse-down with its mouse-up.
        if (type == .leftMouseUp || type == .rightMouseUp), swallowedButtons.remove(button) != nil { return false }
        guard monitor.isDown else { return true }

        let state = machine.snapshot.state
        if state != .active {
            anchor = nil
            restoreCursorAssociation()
        }

        switch type {
        case .mouseMoved, .scrollWheel:
            if state == .active {
                if type == .mouseMoved {
                    // Phase 1.5 winner: Swallow + Warp + Reassociate.
                    let point = anchor ?? event.location
                    anchor = point
                    CGWarpMouseCursorPosition(point)
                    CGAssociateMouseAndMouseCursorPosition(1)
                    didAlterCursor = true
                }
                return false
            }
        case .leftMouseDown, .rightMouseDown:
            if !machine.allowsClick {
                if type == .leftMouseDown {
                    ZoneRouter.shared.handlePhysicalClick()
                }
                swallowedButtons.insert(button)
                return false
            }
        case .leftMouseDragged, .rightMouseDragged:
            if swallowedButtons.contains(button) { return false }
        default: break
        }
        monitor.strip(event)
        return true
    }
}
