import AppKit
import ApplicationServices
import IOKit.hidsystem

@MainActor
final class BrightnessKeyRouter {
    enum Status: Equatable {
        case off, needsAccessibility, unavailable, active
    }

    @MainActor
    struct System {
        let trusted: @MainActor () -> Bool
        let focusedDisplay: @MainActor () -> CGDirectDisplayID?
        let install: @MainActor (BrightnessKeyRouter) -> (@MainActor () -> Void)?

        static let live = System(
            trusted: { AXIsProcessTrusted() },
            focusedDisplay: EvniaWindowFocus.focusedDisplay,
            install: MediaTap.install
        )
    }

    private(set) var status = Status.off
    private let target: @MainActor () -> CGDirectDisplayID?
    private let adjust: @MainActor (CGDirectDisplayID, Int) -> Bool
    private let system: System
    private var removeTap: (@MainActor () -> Void)?
    private var held: [Int: CGDirectDisplayID] = [:]

    init(
        target: @escaping @MainActor () -> CGDirectDisplayID?,
        adjust: @escaping @MainActor (CGDirectDisplayID, Int) -> Bool,
        system: System = .live
    ) {
        self.target = target
        self.adjust = adjust
        self.system = system
    }

    isolated deinit {
        removeTap?()
    }

    @discardableResult
    func setEnabled(_ enabled: Bool) -> Status {
        if !enabled {
            stop(.off)
        } else if !system.trusted() {
            stop(.needsAccessibility)
        } else if removeTap == nil {
            removeTap = system.install(self)
            status = removeTap == nil ? .unavailable : .active
        }
        return status
    }

    private func stop(_ reason: Status) {
        status = reason
        held.removeAll()
        removeTap?()
        removeTap = nil
    }

    func consume(_ type: CGEventType, event raw: CGEvent) -> Bool {
        guard status == .active else { return false }
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            stop(.unavailable)
            return false
        }
        guard type.rawValue == NSEvent.EventType.systemDefined.rawValue,
            let event = NSEvent(cgEvent: raw), event.type == .systemDefined,
            event.subtype.rawValue == NX_SUBTYPE_AUX_CONTROL_BUTTONS
        else { return false }

        let step: Int
        switch event.data1 >> 16 {
        case Int(NX_KEYTYPE_BRIGHTNESS_UP): step = 1
        case Int(NX_KEYTYPE_BRIGHTNESS_DOWN): step = -1
        default: return false
        }

        // A hold cannot migrate between displays or start halfway through a system-owned press.
        let previous = held.removeValue(forKey: step)
        guard event.modifierFlags.isDisjoint(with: [.shift, .control, .option, .command]) else {
            return false
        }
        let flags = event.data1 & 0xFFFF
        let phase = flags & ~1
        let down = Int(NX_KEYDOWN) << 8
        let up = Int(NX_KEYUP) << 8
        guard phase == down || phase == up else { return false }
        guard system.trusted() else {
            stop(.needsAccessibility)
            return false
        }
        guard let display = target(), display != kCGNullDirectDisplay,
            flags == down || previous == display,
            system.focusedDisplay() == display, status == .active
        else { return false }

        // After a run-loop stall, macOS may already have handled this event.
        let now = DispatchTime.now().uptimeNanoseconds
        guard raw.timestamp <= now, now - raw.timestamp < 150_000_000 else { return false }
        if phase == up { return true }
        guard adjust(display, step) else { return false }
        if status == .active { held[step] = display }
        return true
    }
}

@MainActor
private final class MediaTap {
    weak var router: BrightnessKeyRouter?

    static func install(_ router: BrightnessKeyRouter) -> (@MainActor () -> Void)? {
        let context = MediaTap()
        context.router = router
        guard
            let port = CGEvent.tapCreate(
                tap: .cgSessionEventTap,
                place: .headInsertEventTap,
                options: .defaultTap,
                eventsOfInterest: CGEventMask(NSEvent.EventTypeMask.systemDefined.rawValue),
                callback: { _, type, event, pointer in
                    guard let pointer else { return .passUnretained(event) }
                    let context = Unmanaged<MediaTap>.fromOpaque(pointer).takeUnretainedValue()
                    let consumed = MainActor.assumeIsolated {
                        context.router?.consume(type, event: event) ?? false
                    }
                    return consumed ? nil : .passUnretained(event)
                },
                userInfo: Unmanaged.passUnretained(context).toOpaque()
            )
        else { return nil }
        guard let source = CFMachPortCreateRunLoopSource(nil, port, 0),
            CGEvent.tapIsEnabled(tap: port)
        else {
            CFMachPortInvalidate(port)
            return nil
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        return {
            // Quartz borrows the callback pointer until the main-loop source is removed.
            withExtendedLifetime(context) {
                CFRunLoopSourceInvalidate(source)
                CFMachPortInvalidate(port)
            }
        }
    }
}
