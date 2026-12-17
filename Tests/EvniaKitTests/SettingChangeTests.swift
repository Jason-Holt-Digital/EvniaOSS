import Testing
import os

@testable import EvniaKit

extension SimulatedMonitor {
    fileprivate subscript(item: Item) -> Setting? {
        get { self[code: item.rawValue] }
        set { self[code: item.rawValue] = newValue }
    }
}

private func connected(_ setup: (SimulatedMonitor) -> Void = { _ in }) async throws
    -> (SimulatedMonitor, Evnia, PanelSnapshot)
{
    let monitor = SimulatedMonitor()
    setup(monitor)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    monitor.forgetSteps()
    return (monitor, evnia, panel)
}

/// Runs `action` once, right after the monitor receives `frame` for the first time.
private func once(_ monitor: SimulatedMonitor, after frame: [UInt8], _ action: @escaping @Sendable () -> Void) {
    let done = OSAllocatedUnfairLock(initialState: false)
    monitor.onStep = { step in
        guard case .write(let written, _) = step, written == frame else { return }
        if done.withLock({
            let first = !$0
            $0 = true
            return first
        }) {
            action()
        }
    }
}

/// The All controls page that reads the change's Setting and every Guard read it needs.
private func page(for change: DetailChange) -> DetailPage? {
    DetailPage.allCases.first { Set([change.item] + change.guards).isSubset(of: $0.items) }
}

private let mbrQuery: [UInt8] = [0x84, 1, 0xE2, 0xA0, 0x02, 0xFA]

@Test func smartImageUsesOnlyKnownSDRChoices() async throws {
    let modes = [0, 1, 3, 4, 5, 6, 7, 8, 11, 14, 31]
    #expect(Item.sdrProfiles.keys.sorted() == modes)
    #expect(
        modes.compactMap { Item.sdrProfiles[$0] } == [
            "Standard", "FPS", "Movie", "Game 1", "Game 2", "Racing", "RTS", "Economy", "LowBlue", "EasyRead", "Smart Uniformity",
        ])
    for mode in modes {
        let previous: UInt16 = mode == 31 ? 0 : 31
        let (monitor, evnia, panel) = try await connected { $0[.profile]?.current = previous }
        let result = try await evnia.selectProfile(mode, on: panel)
        #expect(result.profile == mode)
        #expect(monitor.sets == [[0x84, 3, 0xDC, 0, UInt8(mode), 0x64 ^ UInt8(mode)]])
    }
    for mode in -1...256 where !modes.contains(mode) {
        #expect(throws: MonitorError.unsupported) { try DDC.profile(mode) }
    }
}

@Test func smartImageRefusesUnknownHDRStaleAndFailedReplies() async throws {
    for previous: UInt16? in [nil, 32, 33, 34, 35, 36, 38, 0xE2, 0xFF, 1] {
        let (monitor, evnia, panel) = try await connected {
            if let previous { $0[.profile]?.current = previous } else { $0[.profile] = nil }
        }
        await #expect(throws: ChangeFailure.refused(.notAllowed)) { try await evnia.selectProfile(1, on: panel) }
        #expect(monitor.sets.isEmpty)
    }
    for stale in [
        SimulatedMonitor.Setting(current: 14, maximum: 31), .init(current: 31, maximum: 255),
        .init(current: 32, maximum: 31),
    ] {
        let (monitor, evnia, panel) = try await connected()
        monitor[.profile] = stale
        await #expect(throws: ChangeFailure.refused(.staleBaseline)) { try await evnia.selectProfile(1, on: panel) }
        #expect(monitor.sets.isEmpty)
    }
    let (monitor, evnia, panel) = try await connected()
    monitor.ignoresSets = true
    await #expect(throws: ChangeFailure.unconfirmed(.updateNotConfirmed)) { try await evnia.selectProfile(1, on: panel) }
    #expect(monitor.sets.count == 1)
}

@Test func guardReadsSurroundAStandardReadingAndCatchADriftingReply() async throws {
    let (monitor, evnia, _) = try await connected {
        $0[.profile]?.current = 14
        $0[.mbr]?.current = 3
    }
    let panel = try await evnia.poll()
    #expect(panel.levelAvailability == [.brightness: .locked(.smartMBR), .contrast: .locked(.easyRead)])
    let guardWrites = monitor.transcript.filter { $0.hasPrefix("write") }.suffix(5)
    #expect(
        Array(guardWrites) == [
            "write 84 01 E2 A0 02 FA", "write 84 01 E2 A0 03 FB", "write 82 01 DC 60",
            "write 84 01 E2 A0 03 FB", "write 84 01 E2 A0 02 FA",
        ])

    once(monitor, after: mbrQuery) { monitor[.mbr]?.current = 0 }
    await #expect(throws: MonitorError.invalidReply) { try await evnia.details(.gaming, on: panel) }

    let sample = { (item: Item, value: UInt16, max: UInt16) in
        let reply = SimulatedMonitor.reply(
            to: item.rawValue, echo: item.extended ? 0xE2 : item.code,
            setting: .init(current: value, maximum: max))
        return Reading(current: value, maximum: max, reply: reply)
    }
    #expect(!Item.kvm.accepts(sample(.kvm, 3, 2)))
    #expect(!Item.horizontal.accepts(sample(.horizontal, 8, 7)))
    #expect(Item.sniper.accepts(sample(.sniper, 3, 2)))
    #expect(Item.colorSpace.accepts(sample(.colorSpace, 2, 1)))
    #expect(Item.size.accepts(sample(.size, 7, 0x107)))
    #expect(!Item.size.accepts(sample(.size, 8, 0x107)))
    #expect(Item.input.accepts(sample(.input, 0x2215, 0x2F12)))
    #expect(!Item.input.accepts(sample(.input, 0xFF15, 0x2F12)))
}

private let typedChanges: [(DetailChange, UInt16, UInt16, UInt8)] = [
    (.mute(true), 2, 2, 1), (.mute(false), 1, 2, 2), (.sharpness(6), 5, 10, 6),
    (.indicator(0), 2, 4, 0), (.resolutionNotice(true), 0, 2, 2), (.response(3), 0, 3, 3),
    (.transparency(2), 0, 4, 2), (.timeout(4), 2, 4, 4), (.smartContrast(true), 0, 255, 1),
    (.sRGB(true), 0, 1, 2), (.temperature(4), 5, 13, 4), (.crosshair(1), 0, 2, 1), (.shadowBoost(3), 0, 3, 3),
]

@Test(arguments: typedChanges.indices)
func settingChangesSendOneTypedFrameAndConfirm(_ index: Int) async throws {
    let (change, previous, max, expected) = typedChanges[index]
    let item = change.item
    let page = try #require(page(for: change))
    func prepared() async throws -> (SimulatedMonitor, Evnia, PanelSnapshot, Readouts) {
        let (monitor, evnia, panel) = try await connected { $0[item] = .init(current: previous, maximum: max) }
        return (monitor, evnia, panel, try await evnia.details(page, on: panel))
    }

    let (monitor, evnia, panel, baseline) = try await prepared()
    let result = try await evnia.apply(change, baseline: baseline, on: panel)
    #expect(result.current == UInt16(expected))
    #expect(monitor[item]?.current == UInt16(expected))
    let frame = try #require(monitor.sets.first)
    #expect(monitor.sets.count == 1)
    let payload: [UInt8] = item.extended ? [0x86, 3, 0xE2, 0xA0, item.code, 0, expected] : [0x84, 3, item.code, 0, expected]
    #expect(Array(frame.dropLast()) == payload)
    #expect(frame.reduce(0x6E ^ 0x51, ^) == 0)

    let (ignoring, ignoringEvnia, ignoringPanel, ignoringBaseline) = try await prepared()
    ignoring.ignoresSets = true
    await #expect(throws: ChangeFailure.unconfirmed(.updateNotConfirmed)) {
        try await ignoringEvnia.apply(change, baseline: ignoringBaseline, on: ignoringPanel)
    }
    #expect(ignoring.sets.count == 1)

    // A reply still pending from before the Set: extension Readbacks catch it as two reads that
    // disagree. A standard Readback reads again, and the next reply names the Setting and shows the new value.
    let (lagging, laggingEvnia, laggingPanel, laggingBaseline) = try await prepared()
    let stale = SimulatedMonitor.reply(
        to: item.rawValue, echo: item.extended ? 0xE2 : item.code,
        setting: .init(current: previous, maximum: max))
    once(lagging, after: frame) { lagging.leaveStrayReply(stale) }
    if item.extended {
        await #expect(throws: ChangeFailure.unconfirmed(.invalidReply)) {
            try await laggingEvnia.apply(change, baseline: laggingBaseline, on: laggingPanel)
        }
    } else {
        let lagged = try await laggingEvnia.apply(change, baseline: laggingBaseline, on: laggingPanel)
        #expect(lagged.current == UInt16(expected))
    }
    #expect(lagging.sets.count == 1)
}

/// The wire steps after the first Set frame.
private func afterSet(_ monitor: SimulatedMonitor) -> [String] {
    Array(monitor.transcript.drop { !$0.hasPrefix("write 84 03") }.dropFirst())
}

private let responseQuery = "write " + hex(DDC.query(detail: .response))

@Test func aStandardSettingThatReportsItsNewValueLateIsConfirmedWithOneSet() async throws {
    let (monitor, evnia, panel) = try await connected()
    let baseline = try await evnia.details(try #require(page(for: .response(3))), on: panel)
    monitor.ignoresSets = true
    let setSeen = OSAllocatedUnfairLock(initialState: false)
    monitor.onStep = { step in
        switch step {
        case .write(let frame, _) where frame.count > 1 && frame[1] == 0x03: setSeen.withLock { $0 = true }
        case .read where setSeen.withLock({ $0 }): monitor[.response]?.current = 3
        default: break
        }
    }
    let result = try await evnia.apply(.response(3), baseline: baseline, on: panel)
    #expect(result.current == 3)
    #expect(monitor.sets.count == 1)
    #expect(
        afterSet(monitor) == [
            "wait 100ms", "locate", responseQuery, "wait 60ms", "read",
            "locate", responseQuery, "wait 150ms", "read", "locate",
        ])
}

@Test func aStandardSettingThatNeverReportsItsNewValueIsUnconfirmedAfterThreeReads() async throws {
    let (monitor, evnia, panel) = try await connected()
    let baseline = try await evnia.details(try #require(page(for: .response(3))), on: panel)
    monitor.ignoresSets = true
    await #expect(throws: ChangeFailure.unconfirmed(.updateNotConfirmed)) {
        try await evnia.apply(.response(3), baseline: baseline, on: panel)
    }
    #expect(monitor.sets.count == 1)
    #expect(afterSet(monitor).filter { $0 == responseQuery }.count == DetailChange.standardReadbackReads)
    #expect(afterSet(monitor).filter { $0.hasPrefix("write") }.allSatisfy { $0 == responseQuery })
}

@Test func settingChangesRefuseLockedPresetsUnknownValuesAndChangesElsewhere() async throws {
    let refused: [(DetailChange, [Item: UInt16], Refusal)] = [
        (.sRGB(true), [.profile: 14], .notAllowed),
        (.temperature(4), [.profile: 11], .notAllowed),
        (.temperature(11), [:], .unsupported),
        (.temperature(9), [:], .unsupported),
        (.smartContrast(true), [.profile: 32], .notAllowed),
        (.smartContrast(true), [.multiView: 0x100], .notAllowed),
        (.smartContrast(true), [.sniper: 1], .notAllowed),
        (.smartContrast(true), [.mbr: 5], .notAllowed),
        (.shadowBoost(1), [.profile: 32], .notAllowed),
        (.crosshair(1), [.multiView: 0x200], .notAllowed),
        (.crosshair(3), [:], .outOfRange),
        (.transparency(5), [:], .outOfRange),
        (.timeout(-1), [:], .outOfRange),
    ]
    for (change, overrides, refusal) in refused {
        let (monitor, evnia, panel) = try await connected { monitor in
            for (item, value) in overrides { monitor[item]?.current = value }
        }
        let baseline = try await evnia.details(try #require(page(for: change)), on: panel)
        await #expect(throws: ChangeFailure.refused(refusal), "\(change)") { try await evnia.apply(change, baseline: baseline, on: panel) }
        #expect(monitor.sets.isEmpty, "\(change)")
    }
    for (change, item, elsewhere): (DetailChange, Item, UInt16) in [(.transparency(1), .transparency, 3), (.mute(true), .mute, 1)] {
        let (monitor, evnia, panel) = try await connected()
        let baseline = try await evnia.details(try #require(page(for: change)), on: panel)
        monitor[item]?.current = elsewhere
        await #expect(throws: ChangeFailure.refused(.staleBaseline)) { try await evnia.apply(change, baseline: baseline, on: panel) }
        #expect(monitor.sets.isEmpty)
    }
}
