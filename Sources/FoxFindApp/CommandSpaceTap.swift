import AppKit
import Carbon

/// Only a Space press that we actually handled owns its repeats and release.
struct CommandSpaceFilter {
    private var ownsSpace = false

    mutating func consume(key: Int64, flags: CGEventFlags, down: Bool, repeated: Bool,
                          activate: () -> Bool) -> Bool {
        guard key == kVK_Space else { return false }
        if !down {
            defer { ownsSpace = false }
            return ownsSpace
        }
        if repeated { return ownsSpace }
        let modifiers = flags.intersection([.maskCommand, .maskAlternate, .maskShift, .maskControl, .maskSecondaryFn])
        ownsSpace = modifiers == .maskCommand && activate()
        return ownsSpace
    }
}

enum SpotlightTapEvent { case pressed, timeout, disabled, permissionLost }

protocol SpotlightTap: AnyObject {
    var active: Bool { get }
    func invalidate()
}

/// Session scoped. Never changes the system shortcut, so process death releases it too.
final class CommandSpaceTap: SpotlightTap {
    private let port: CFMachPort
    private let lock = NSLock()
    private var loop: CFRunLoop?
    private var invalidated = false
    var active: Bool { CFMachPortIsValid(port) && CGEvent.tapIsEnabled(tap: port) }

    init?(_ deliver: @escaping (SpotlightTapEvent) -> Void) {
        let listener = Listener(deliver)
        let mask = (CGEventMask(1) << CGEventType.keyDown.rawValue) | (CGEventMask(1) << CGEventType.keyUp.rawValue)
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                                           options: .defaultTap, eventsOfInterest: mask, callback: { _, type, event, context in
            guard let context else { return Unmanaged.passUnretained(event) }
            let listener = Unmanaged<Listener>.fromOpaque(context).takeUnretainedValue()
            return listener.consume(type, event) ? nil : Unmanaged.passUnretained(event)
        }, userInfo: Unmanaged.passUnretained(listener).toOpaque()) else { return nil }
        self.port = port
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0) else { CFMachPortInvalidate(port); return nil }

        // A busy UI must never stall unrelated typing. The run loop sleeps between events.
        let thread = Thread { [weak self] in
            let loop = CFRunLoopGetCurrent()!
            CFRunLoopAddSource(loop, source, .defaultMode)
            let shouldRun: Bool = {
                guard let self else { return false }
                self.lock.lock()
                defer { self.lock.unlock() }
                guard !self.invalidated, CFMachPortIsValid(port) else { return false }
                self.loop = loop
                return true
            }()
            // CGEventTap does not retain its context. Keep it alive through the last callback.
            withExtendedLifetime(listener) {
                if shouldRun { CFRunLoopRun() }
            }
            CFRunLoopRemoveSource(loop, source, .defaultMode)
            if let self {
                self.lock.lock()
                if self.loop === loop { self.loop = nil }
                self.lock.unlock()
            }
        }
        thread.name = "Pinfind Command-Space"
        thread.qualityOfService = .userInitiated
        thread.start()
    }

    func invalidate() {
        lock.lock()
        invalidated = true
        let loop = self.loop
        self.loop = nil
        lock.unlock()
        CFMachPortInvalidate(port)
        if let loop { CFRunLoopStop(loop) }
    }

    deinit { invalidate() }

    private final class Listener {
        private var filter = CommandSpaceFilter()
        private let deliver: (SpotlightTapEvent) -> Void

        init(_ deliver: @escaping (SpotlightTapEvent) -> Void) { self.deliver = deliver }

        func consume(_ type: CGEventType, _ event: CGEvent) -> Bool {
            if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                DispatchQueue.main.async { [deliver] in deliver(type == .tapDisabledByTimeout ? .timeout : .disabled) }
                return false
            }
            guard type == .keyDown || type == .keyUp else { return false }
            let key = event.getIntegerValueField(.keyboardEventKeycode)
            guard key == kVK_Space else { return false }
            return filter.consume(key: key, flags: event.flags, down: type == .keyDown,
                                  repeated: event.getIntegerValueField(.keyboardEventAutorepeat) != 0) { [deliver] in
                guard !IsSecureEventInputEnabled() else { return false }
                guard AXIsProcessTrusted() else {
                    DispatchQueue.main.async { deliver(.permissionLost) }
                    return false
                }
                // Fail open if the UI is hung. Never replay a delayed press after it recovers.
                let ready = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { ready.signal() }
                guard ready.wait(timeout: .now() + .milliseconds(80)) == .success else { return false }
                DispatchQueue.main.async { deliver(.pressed) }
                return true
            }
        }
    }
}
