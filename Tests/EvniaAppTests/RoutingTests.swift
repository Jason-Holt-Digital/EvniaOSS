import AppKit
import EvniaKit
import Testing

@testable import EvniaApp

@MainActor
private final class Fixture {
    var permitted = true
    var installs = 0
    var removals = 0
    var available = true
    var focus: CGDirectDisplayID? = 27
    var focusReads = 0
    var target: CGDirectDisplayID? = 27
    var accepts = true
    var steps: [Int] = []
    var destinations: [CGDirectDisplayID] = []

    func router(enabled: Bool = true) -> BrightnessKeyRouter {
        let router = BrightnessKeyRouter(
            target: { self.target },
            adjust: { id, step in
                self.steps.append(step)
                self.destinations.append(id)
                return self.accepts
            },
            system: .init(
                trusted: { self.permitted },
                focusedDisplay: {
                    self.focusReads += 1
                    return self.focus
                },
                install: { _ in
                    self.installs += 1
                    guard self.available else { return nil }
                    return { self.removals += 1 }
                }
            )
        )
        if enabled { router.setEnabled(true) }
        return router
    }
}

@MainActor
extension BrightnessKeyRouter {
    func send(
        _ packed: Int, subtype: Int16 = 8, flags: NSEvent.ModifierFlags = [], stale: Bool = false
    ) throws -> Bool {
        let event = try #require(
            NSEvent.otherEvent(
                with: .systemDefined, location: .zero, modifierFlags: flags, timestamp: 0,
                windowNumber: 0, context: nil, subtype: subtype, data1: packed, data2: -1
            )?.cgEvent)
        event.timestamp = stale ? 1 : DispatchTime.now().uptimeNanoseconds
        return consume(event.type, event: event)
    }
}

@MainActor
struct RoutingTests {
    @Test func optInIsRequiredAndRemovable() throws {
        let f = Fixture()
        let router = f.router(enabled: false)
        #expect(router.status == .off)
        #expect(try !router.send(0x020A00))
        #expect(f.installs == 0)
        #expect(router.setEnabled(true) == .active)
        #expect(router.setEnabled(true) == .active)
        #expect(f.installs == 1)
        #expect(try router.send(0x020A00))
        #expect(router.setEnabled(false) == .off)
        #expect(try !router.send(0x020A01))
        #expect(router.setEnabled(false) == .off)
        #expect(f.removals == 1)
        #expect(router.setEnabled(true) == .active)
        #expect(try !router.send(0x020A01))
        #expect(try !router.send(0x020B00))
        #expect(f.steps == [1])
    }

    @Test func releasingRouterRemovesFilter() {
        let f = Fixture()
        var router: BrightnessKeyRouter? = f.router()
        #expect(router?.status == .active)
        router = nil
        #expect(f.removals == 1)
    }

    @Test func authorizationDenialAndRevocation() throws {
        let f = Fixture()
        f.permitted = false
        let router = f.router()
        #expect(router.status == .needsAccessibility)
        #expect(f.installs == 0)
        #expect(try !router.send(0x030A00))
        f.permitted = true
        #expect(router.setEnabled(true) == .active)
        #expect(try router.send(0x030A00))
        f.permitted = false
        #expect(try !router.send(0x030A01))
        #expect(router.status == .needsAccessibility)
        #expect(f.removals == 1)
        #expect(f.steps == [-1])
    }

    @Test func refusedFilterDoesNotCapture() throws {
        let f = Fixture()
        f.available = false
        let router = f.router()
        #expect(router.status == .unavailable)
        #expect(try !router.send(0x030A00))
        #expect(f.focusReads == 0)
        f.available = true
        #expect(router.setEnabled(true) == .active)
        #expect(try !router.send(0x030A01))
    }

    @Test func disabledTapCancelsHeldKey() throws {
        for reason in [CGEventType.tapDisabledByTimeout, .tapDisabledByUserInput] {
            let f = Fixture()
            let router = f.router()
            #expect(try router.send(0x020A00))
            let event = try #require(CGEvent(source: nil))
            #expect(!router.consume(reason, event: event))
            #expect(router.status == .unavailable)
            #expect(f.removals == 1)
            #expect(router.setEnabled(true) == .active)
            #expect(try !router.send(0x020A01))
            #expect(f.steps == [1])
        }
    }

    @Test func bothDirectionsRepeatIndependentlyAndReleaseOnce() throws {
        let f = Fixture()
        let router = f.router()
        #expect(try router.send(0x020A00))
        #expect(try router.send(0x020A01))
        #expect(try router.send(0x030A00))
        #expect(try router.send(0x020B00))
        #expect(try !router.send(0x020B00))
        #expect(try router.send(0x030A01))
        #expect(try router.send(0x030B01))
        #expect(f.steps == [1, 1, -1, -1])
        #expect(f.destinations == [27, 27, 27, 27])
    }

    @Test func noFocusWrongDisplayAndUnreadyHardware() throws {
        let f = Fixture()
        let router = f.router()
        f.focus = nil
        #expect(try !router.send(0x020A00))
        f.focus = 99
        #expect(try !router.send(0x020A00))
        f.focus = 27
        #expect(try !router.send(0x020A01))
        #expect(try !router.send(0x020B00))
        f.target = nil
        #expect(try !router.send(0x020A00))
        f.target = 0
        f.focus = 0
        #expect(try !router.send(0x020A00))
        #expect(f.steps.isEmpty)
    }

    @Test func holdCancelsAtFocusLossDisconnectOrReplacement() throws {
        let f = Fixture()
        let router = f.router()
        #expect(try router.send(0x020A00))
        f.focus = 42
        #expect(try !router.send(0x020A01))
        f.focus = 27
        #expect(try !router.send(0x020A01))
        #expect(try router.send(0x020A00))
        f.target = nil
        #expect(try !router.send(0x020A01))
        f.target = 27
        #expect(try !router.send(0x020A01))
        #expect(try router.send(0x030A00))
        f.target = 28
        f.focus = 28
        #expect(try !router.send(0x030A01))
        #expect(try !router.send(0x030B00))
        #expect(f.steps == [1, 1, -1])
    }

    @Test func rejectedAdjustmentIsNotClaimed() throws {
        let f = Fixture()
        f.accepts = false
        let router = f.router()
        #expect(try !router.send(0x020A00))
        f.accepts = true
        #expect(try !router.send(0x020A01))
        #expect(try !router.send(0x020B00))
        #expect(f.steps == [1])
    }

    @Test func stalledEventCannotTriggerALateAdjustment() throws {
        let f = Fixture()
        let router = f.router()
        #expect(try !router.send(0x020A00, stale: true))
        #expect(try !router.send(0x020A01))
        #expect(try router.send(0x020A00))
        #expect(try !router.send(0x020A01, stale: true))
        #expect(try !router.send(0x020B00))
        #expect(f.steps == [1])
    }

    @Test func shortcutsPassThroughAndCancelRepeat() throws {
        let f = Fixture()
        let router = f.router()
        let shortcuts: [NSEvent.ModifierFlags] = [.option, .shift, .control, .command, [.shift, .option]]
        for modifiers in shortcuts {
            #expect(try !router.send(0x020A00, flags: modifiers))
        }
        #expect(f.focusReads == 0)
        #expect(try router.send(0x020A00, flags: .capsLock))
        #expect(try !router.send(0x020A01, flags: .option))
        #expect(try !router.send(0x020A01))
        #expect(f.steps == [1])
    }

    @Test func normalFunctionKeysOtherMediaAndMalformedEventsNeverReadFocus() throws {
        let f = Fixture()
        let router = f.router()
        for code: CGKeyCode in [122, 120] {
            let event = try #require(CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true))
            #expect(!router.consume(event.type, event: event))
        }
        #expect(try !router.send(0x020A00, subtype: 7))
        for packed in [0x000A00, 0x010A00, 0x100A00, 0x150A00, 0x020A03, 0x020900, 0x020000] {
            #expect(try !router.send(packed))
        }
        #expect(f.focusReads == 0)
        #expect(f.steps.isEmpty)
    }
}

@MainActor
struct FocusTests {
    typealias Display = EvniaWindowFocus.Display
    let screens = [
        Display(id: 1, bounds: CGRect(x: 0, y: 0, width: 1440, height: 900)),
        Display(id: 27, bounds: CGRect(x: -3440, y: -300, width: 3440, height: 1440)),
    ]

    @Test func largestAreaUsesGlobalPointsIncludingNegativeOrigins() {
        let spanning = CGRect(x: -800, y: -50, width: 1200, height: 700)
        #expect(EvniaWindowFocus.largestIntersection(window: spanning, displays: screens) == 27)
        let opposite = CGRect(x: -100, y: 50, width: 1000, height: 700)
        #expect(EvniaWindowFocus.largestIntersection(window: opposite, displays: screens) == 1)
        let above = CGRect(x: -500, y: -280, width: 200, height: 100)
        #expect(EvniaWindowFocus.largestIntersection(window: above, displays: screens) == 27)
    }

    @Test func ambiguousEmptyAndInvalidGeometryHasNoOwner() {
        let tie = CGRect(x: -300, y: 100, width: 600, height: 200)
        let offscreen = CGRect(x: -200, y: 1200, width: 600, height: 200)
        let invalid = CGRect(x: -1000, y: 0, width: -300, height: 200)
        for frame in [tie, offscreen, invalid, .zero, .null, .infinite] {
            #expect(EvniaWindowFocus.largestIntersection(window: frame, displays: screens) == nil)
        }
        let window = CGRect(x: 10, y: 20, width: 100, height: 200)
        let mirrored = screens + [Display(id: 33, bounds: screens[0].bounds)]
        #expect(EvniaWindowFocus.largestIntersection(window: window, displays: mirrored) == nil)
        #expect(EvniaWindowFocus.largestIntersection(window: window, displays: []) == nil)
        let incomplete = screens + [Display(id: 33, bounds: .zero)]
        #expect(EvniaWindowFocus.largestIntersection(window: window, displays: incomplete) == nil)
    }
}
