import Synchronization
import Testing
@testable import EvniaKit

private let effectCode: UInt32 = 0xE2A019, colorCode: UInt32 = 0xE2A01A
private let rearCode: UInt32 = 0xE2A01C, speedCode: UInt32 = 0xE2A01D

/// A Simulated monitor showing one Effect with the given stored settings.
private func monitor(_ effect: AmbiglowMode = .starryNight, color: AmbiglowColor = .blue,
                     brightness: AmbiglowBrightness = .brightest, speed: AmbiglowSpeed = .low) -> SimulatedMonitor {
    let monitor = SimulatedMonitor()
    monitor[code: effectCode]?.current = UInt16(effect.rawValue)
    monitor[code: colorCode]?.current = UInt16(color.rawValue)
    monitor[code: rearCode]?.current = UInt16(brightness.rawValue)
    monitor[code: speedCode]?.current = UInt16(speed.rawValue)
    return monitor
}

private func ambiglow(_ monitor: SimulatedMonitor) throws -> Ambiglow {
    Ambiglow(monitor: try ConnectedMonitor(over: monitor))
}

/// Reads the Baseline the user would see, then forgets those wire steps.
private func baseline(_ monitor: SimulatedMonitor) throws -> AmbiglowSnapshot {
    let snapshot = try ambiglow(monitor).read()
    monitor.forgetSteps()
    return snapshot
}

private func isRead(_ step: SimulatedMonitor.Step) -> Bool {
    if case .read = step { true } else { false }
}

private func isSet(_ step: SimulatedMonitor.Step) -> Bool {
    if case .write(let frame, _) = step { frame.count > 1 && frame[1] == 0x03 } else { false }
}

/// Reads an Operation makes before its Set, and in total, on a well-behaved monitor.
private func readCounts(_ change: LightingChange, _ setup: () -> SimulatedMonitor) throws -> (beforeSet: Int, total: Int) {
    let monitor = setup()
    let base = try baseline(monitor)
    _ = try ambiglow(monitor).apply(change, from: base)
    let steps = monitor.steps
    let firstSet = try #require(steps.firstIndex(where: isSet))
    return (steps[..<firstSet].filter(isRead).count, steps.filter(isRead).count)
}

private let strayReply = SimulatedMonitor.reply(to: effectCode, echo: 0xE2, setting: .init(current: 7, maximum: 5))

private final class Counter: Sendable {
    private let value = Mutex(0)
    func next() -> Int { value.withLock { $0 += 1; return $0 } }
}

/// Leaves `lag` stray replies so the read at `index` (0-based, within the next Operation) and every
/// read after it gets the reply meant for an earlier request.
private func leaveStrayReplies(_ monitor: SimulatedMonitor, atRead index: Int, lag: Int = 1) {
    guard index > 0 else {
        for _ in 0..<lag { monitor.leaveStrayReply(strayReply) }
        return
    }
    let reads = Counter()
    monitor.onStep = { [weak monitor] step in
        guard isRead(step), reads.next() == index else { return }
        for _ in 0..<lag { monitor?.leaveStrayReply(strayReply) }
    }
}

/// Runs `action` once, the first time the monitor sees a write of `frame`.
private func onFirstWrite(of frame: [UInt8], _ monitor: SimulatedMonitor,
                          _ action: @escaping @Sendable (SimulatedMonitor) -> Void) {
    let seen = Counter()
    monitor.onStep = { [weak monitor] step in
        guard case .write(let written, _) = step, written == frame, seen.next() == 1, let monitor else { return }
        action(monitor)
    }
}

@Test(arguments: AmbiglowMode.allCases)
func readsOnlyTheSettingsTheEffectUses(effect: AmbiglowMode) throws {
    let snapshot = try ambiglow(monitor(effect, color: .azure, brightness: .brighter, speed: .high)).read()
    #expect(snapshot.mode == effect)
    #expect(snapshot.color == (AmbiglowItem.color.isAvailable(in: effect) ? .azure : nil))
    #expect(snapshot.brightness == (AmbiglowItem.brightness.isAvailable(in: effect) ? .brighter : nil))
    #expect(snapshot.speed == (AmbiglowItem.speed.isAvailable(in: effect) ? .high : nil))
    #expect([.off, .followVideo].contains(effect) == (snapshot.color == nil))
    #expect([.colorShift, .colorWave, .colorBreathing, .starryNight].contains(effect) == (snapshot.speed != nil))
}

@Test func readRefusesUnknownAndDriftingValues() throws {
    let unknown = monitor()
    unknown[code: effectCode]?.current = 2
    #expect(throws: AmbiglowSnapshot.Failure.unknownValue) { try ambiglow(unknown).read() }

    let effectMoves = monitor()
    onFirstWrite(of: AmbiglowItem.mode.getFrame, effectMoves) { $0[code: effectCode]?.current = 3 }
    #expect(throws: AmbiglowSnapshot.Failure.unstable(.mode)) { try ambiglow(effectMoves).read() }

    // Bright and Low can both reply 0 of 2, so the two passes keep them apart.
    let rearMoves = monitor()
    onFirstWrite(of: AmbiglowItem.brightness.getFrame, rearMoves) { $0[code: rearCode]?.current = 0 }
    #expect(throws: AmbiglowSnapshot.Failure.unstable(.brightness)) { try ambiglow(rearMoves).read() }
}

/// 0.3.0 on the Monitor: Stored color Azure → Blue showed "Lights unavailable" about 2.6 s in, and an
/// independent read still showed Azure. A reply left over from another program's read shifts every
/// later reply by one. Wherever it lands before the Set, the Change stops and nothing is sent.
@Test func strayReplyBeforeTheSetLeavesTheColorAlone() throws {
    let setup = { monitor(color: .azure) }
    let change = LightingChange.color(.blue)
    let counts = try readCounts(change, setup)
    #expect(counts.beforeSet == 10)
    for index in 0..<counts.beforeSet {
        let monitor = setup()
        let base = try baseline(monitor)
        leaveStrayReplies(monitor, atRead: index)
        #expect(throws: (any Error).self) { try ambiglow(monitor).apply(change, from: base) }
        #expect(monitor.sets.isEmpty)
        #expect(monitor[code: colorCode]?.current == UInt16(AmbiglowColor.azure.rawValue))
    }
}

@Test(arguments: [1, 2])
func laggedRepliesAnywhereFailWithoutASecondSet(lag: Int) throws {
    let cases: [(LightingChange, AmbiglowMode)] = [
        (.color(.blue), .starryNight), (.speed(.high), .starryNight), (.effect(.starryNight), .staticMode),
    ]
    for (change, effect) in cases {
        let setup = { monitor(effect, color: .azure) }
        let counts = try readCounts(change, setup)
        for index in 0..<counts.total {
            let monitor = setup()
            let base = try baseline(monitor)
            leaveStrayReplies(monitor, atRead: index, lag: lag)
            #expect(throws: (any Error).self, "\(change) lag \(lag) at read \(index)") {
                try ambiglow(monitor).apply(change, from: base)
            }
            #expect(monitor.sets.count == (index < counts.beforeSet ? 0 : 1), "\(change) lag \(lag) at read \(index)")
        }
    }
}

@Test(arguments: [SimulatedMonitor.FailedSet.reached, .lost])
func setThatReportsAnErrorIsNotRetried(outcome: SimulatedMonitor.FailedSet) throws {
    for change in [LightingChange.color(.azure), .effect(.colorShift)] {
        let monitor = monitor()
        let base = try baseline(monitor)
        monitor.failNextSets(outcome)
        #expect(throws: MonitorError.transport(-1)) { try ambiglow(monitor).apply(change, from: base) }
        #expect(monitor.sets.count == 1)
        let changed: Bool = switch change {
        case .color: monitor[code: colorCode]?.current == UInt16(AmbiglowColor.azure.rawValue)
        default: monitor[code: effectCode]?.current == UInt16(AmbiglowMode.colorShift.rawValue)
        }
        #expect(changed == (outcome == .reached))
    }
}

@Test func readbackMustShowTheChangeAndNothingElse() throws {
    for change in [LightingChange.color(.azure), .effect(.colorShift)] {
        let ignored = monitor()
        let base = try baseline(ignored)
        ignored.ignoresSets = true
        #expect(throws: MonitorError.updateNotConfirmed) { try ambiglow(ignored).apply(change, from: base) }
        #expect(ignored.sets.count == 1)
    }

    let sideEffect = monitor()
    let base = try baseline(sideEffect)
    onFirstWrite(of: LightingChange.color(.azure).setFrame, sideEffect) { $0[code: speedCode]?.current = 2 }
    #expect(throws: MonitorError.updateNotConfirmed) { try ambiglow(sideEffect).apply(.color(.azure), from: base) }
    #expect(sideEffect.sets.count == 1)
}

@Test func changeFromAStaleBaselineIsNotSent() throws {
    let monitor = monitor()
    let base = try baseline(monitor)
    monitor[code: colorCode]?.current = UInt16(AmbiglowColor.azure.rawValue)
    #expect(throws: MonitorError.unsafeBaseline) { try ambiglow(monitor).apply(.color(.red), from: base) }
    #expect(monitor.sets.isEmpty)
}

@Test func effectChangeKeepsTheNewEffectsOwnSettings() throws {
    let monitor = monitor()
    let base = try baseline(monitor)
    onFirstWrite(of: LightingChange.effect(.colorShift).setFrame, monitor) {
        $0[code: colorCode]?.current = UInt16(AmbiglowColor.azure.rawValue)
        $0[code: speedCode]?.current = UInt16(AmbiglowSpeed.high.rawValue)
    }
    let result = try ambiglow(monitor).apply(.effect(.colorShift), from: base)
    #expect(result.mode == .colorShift && result.color == .azure && result.speed == .high)
}

@Test func catalogueMatchesTheMonitor() {
    #expect(LightingChange.effects.map(\.rawValue) == [1, 3, 4, 5, 6, 7])
    #expect(AmbiglowMode(rawValue: 2) == nil)
    #expect(AmbiglowColor.allCases == [.rainbow, .white, .red, .rose, .magenta, .violet, .blue, .azure,
                                       .cyan, .aqua, .green, .pear, .yellow, .orange])
    #expect(AmbiglowBrightness.allCases == [.bright, .brighter, .brightest])
    #expect(AmbiglowSpeed.allCases == [.low, .normal, .high])
}

@Test(arguments: AmbiglowMode.allCases)
func everyEffectChangeSendsOneEffectFrame(from effect: AmbiglowMode) throws {
    for destination in AmbiglowMode.allCases where destination != effect {
        let monitor = monitor(effect)
        let base = try baseline(monitor)
        let result = try ambiglow(monitor).apply(.effect(destination), from: base)
        let code = destination.rawValue
        #expect(monitor.sets == [[0x86, 3, 0xE2, 0xA0, 0x19, 0, code, 0xE1 ^ code]])
        #expect(result.mode == destination)
    }
}

@Test(arguments: AmbiglowMode.allCases)
func parameterChangesSendExactFramesOnlyWhereTheEffectUsesThem(effect: AmbiglowMode) throws {
    func check(_ change: LightingChange, frame suffix: [UInt8], from setup: SimulatedMonitor,
               active: Bool) throws {
        let base = try baseline(setup)
        let ambiglow = try ambiglow(setup)
        setup.forgetSteps()
        let result = Result { try ambiglow.apply(change, from: base) }
        if active {
            _ = try result.get()
            #expect(setup.sets == [[0x86, 3, 0xE2, 0xA0] + suffix])
        } else {
            #expect(throws: MonitorError.unsupported) { try result.get() }
            #expect(setup.steps.isEmpty)
        }
    }
    for color in AmbiglowColor.allCases {
        let raw = color.rawValue
        try check(.color(color), frame: [0x1A, 0, raw, 0xE2 ^ raw],
                  from: monitor(effect, color: raw == 0 ? .white : .rainbow),
                  active: AmbiglowItem.color.isAvailable(in: effect))
    }
    for level in AmbiglowBrightness.allCases {
        let raw = level.rawValue
        try check(.brightness(level), frame: [0x1C, 0, raw, 0xE4 ^ raw],
                  from: monitor(effect, brightness: raw == 0 ? .brighter : .bright),
                  active: AmbiglowItem.brightness.isAvailable(in: effect))
    }
    for speed in AmbiglowSpeed.allCases {
        let raw = speed.rawValue
        try check(.speed(speed), frame: [0x1D, 0, raw, 0xE5 ^ raw],
                  from: monitor(effect, speed: raw == 0 ? .normal : .low),
                  active: AmbiglowItem.speed.isAvailable(in: effect))
    }
}
