import AppKit
@preconcurrency import CoreGraphics

@MainActor
final class EventTapInterceptor {
    static let shared = EventTapInterceptor()

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?
    private let owner = RouterOwner.shared
    private var enabled = false
    private var didAlterCursor = false
    private var swallowedLeftClick = false

    /// Subscribes only to mouseMoved, leftMouseDown, leftMouseUp, and leftMouseDragged
    /// (plus automatic tap-disabled recovery notifications). Never taps scrollWheel or gestures.
    /// Fails until Device Control and Data Access / Accessibility is granted.
    func start() -> Bool {
        guard PadSettings.shared.isEnabled else { return false }
        enabled = true
        if tap != nil {
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
            return true
        }
        let types: [CGEventType] = [
            .mouseMoved,
            .leftMouseDown,
            .leftMouseUp,
            .leftMouseDragged
        ]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << $1.rawValue) }
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            // Tap source is attached exclusively to CFRunLoopGetMain().
            return MainActor.assumeIsolated {
                let me = Unmanaged<EventTapInterceptor>.fromOpaque(refcon).takeUnretainedValue()
                return me.handle(type, event) ? Unmanaged.passUnretained(event) : nil
            }
        }
        guard let port = CGEvent.tapCreate(
            tap: .cghidEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: callback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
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
        guard enabled, PadSettings.shared.isEnabled else { return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
    }

    /// Re-enables the tap and resets transient state after wake or trackpad hot-plug.
    func recoverAfterDeviceChange() {
        guard enabled, PadSettings.shared.isEnabled else { return }
        if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        owner.reset()
        swallowedLeftClick = false
        restoreCursorAssociation()
    }

    func shutdown() {
        enabled = false
        swallowedLeftClick = false
        if let tap {
            CGEvent.tapEnable(tap: tap, enable: false)
        }
        if let source = runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes)
        }
        if let tap {
            CFMachPortInvalidate(tap)
        }
        runLoopSource = nil
        tap = nil
        didAlterCursor = false
        CGAssociateMouseAndMouseCursorPosition(1)
    }

    func warpToAnchorIfClaimed() {
        guard enabled, owner.pointerClaimed, let point = owner.currentAnchor else { return }
        CGWarpMouseCursorPosition(point)
        CGAssociateMouseAndMouseCursorPosition(1)
        didAlterCursor = true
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
            if enabled && PadSettings.shared.isEnabled {
                recover()
            }
            return true
        }
        guard enabled else { return true }

        switch type {
        case .mouseMoved:
            if owner.pointerClaimed {
                let point = owner.claimAnchor(fallback: event.location)
                CGWarpMouseCursorPosition(point)
                CGAssociateMouseAndMouseCursorPosition(1)
                didAlterCursor = true
                return false
            }
            restoreCursorAssociation()
            return true

        case .leftMouseDragged:
            if swallowedLeftClick { return false }
            if owner.pointerClaimed {
                let point = owner.claimAnchor(fallback: event.location)
                CGWarpMouseCursorPosition(point)
                CGAssociateMouseAndMouseCursorPosition(1)
                didAlterCursor = true
                return false
            }
            restoreCursorAssociation()
            return true

        case .leftMouseDown:
            if owner.shouldSwallowLeftMouseDown() {
                swallowedLeftClick = true
                return false
            }
            return true

        case .leftMouseUp:
            if swallowedLeftClick {
                swallowedLeftClick = false
                return false
            }
            return true

        default:
            return true
        }
    }
}
