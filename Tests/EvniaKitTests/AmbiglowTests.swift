import Synchronization
import Testing

@testable import EvniaKit

private let effectCode: UInt32 = 0xE2A019
private let colorCode: UInt32 = 0xE2A01A
private let rearCode: UInt32 = 0xE2A01C
private let speedCode: UInt32 = 0xE2A01D

/// A Simulated monitor showing one Effect with the given stored settings.
private func monitor(
    _ effect: AmbiglowMode = .starryNight, color: AmbiglowColor = .blue,
    brightness: AmbiglowBrightness = .brightest, speed: AmbiglowSpeed = .low
) -> SimulatedMonitor {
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

/// The app's view of one Simulated monitor: the Panel snapshot and the Ambiglow Baseline the user saw.
/// Changes go through `Evnia.setRear`, so their failures come out as `ChangeFailure`.
private struct Bench {
    let monitor: SimulatedMonitor
    let evnia: Evnia
    let panel: PanelSnapshot
    let baseline: AmbiglowSnapshot

    init(_ monitor: SimulatedMonitor) async throws {
        self.monitor = monitor
        evnia = Evnia(simulating: monitor)
        panel = try await evnia.poll()
        baseline = try #require(try await evnia.details(.lighting, on: panel).lighting)
        monitor.forgetSteps()
    }

    func apply(_ change: LightingChange) async throws -> AmbiglowSnapshot {
        try await evnia.setRear(change, baseline: baseline, on: panel)
    }

    /// The failure of one Change, or nil if it was confirmed.
    func failure(of change: LightingChange) async -> ChangeFailure? {
        do {
            _ = try await apply(change)
            return nil
        } catch let failure as ChangeFailure {
            return failure
        } catch {
            Issue.record("Not sorted into refused or unconfirmed: \(error)")
            return nil
        }
    }
}

private func isRefused(_ failure: ChangeFailure?) -> Bool {
    if case .refused = failure { true } else { false }
}

private func isUnconfirmed(_ failure: ChangeFailure?) -> Bool {
    if case .unconfirmed = failure { true } else { false }
}

private func isRead(_ step: SimulatedMonitor.Step) -> Bool {
    if case .read = step { true } else { false }
}

private func isSet(_ step: SimulatedMonitor.Step) -> Bool {
    if case .write(let frame, _) = step { frame.count > 1 && frame[1] == 0x03 } else { false }
}

/// Reads a Change makes before its Set, and in total, on a well-behaved monitor.
private func readCounts(_ change: LightingChange, _ setup: () -> SimulatedMonitor) async throws -> (beforeSet: Int, total: Int) {
    let bench = try await Bench(setup())
    _ = try await bench.apply(change)
    let steps = bench.monitor.steps
    let firstSet = try #require(steps.firstIndex(where: isSet))
    return (steps[..<firstSet].filter(isRead).count, steps.filter(isRead).count)
}

private let strayReply = SimulatedMonitor.reply(to: effectCode, echo: 0xE2, setting: .init(current: 7, maximum: 5))

private final class Counter: Sendable {
    private let value = Mutex(0)
    func next() -> Int {
        value.withLock {
            $0 += 1
            return $0
        }
    }
}

/// Leaves `lag` stray replies so the read at `index` (0-based, within the next Change) and every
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
private func onFirstWrite(
    of frame: [UInt8], _ monitor: SimulatedMonitor,
    _ action: @escaping @Sendable (SimulatedMonitor) -> Void
) {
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
/// later reply by one. Wherever it lands before the Set, the Change is refused and nothing is sent.
@Test func strayReplyBeforeTheSetIsRefusedAndLeavesTheColorAlone() async throws {
    let setup = { monitor(color: .azure) }
    let change = LightingChange.color(.blue)
    let counts = try await readCounts(change, setup)
    #expect(counts.beforeSet == 10)
    for index in 0..<counts.beforeSet {
        let bench = try await Bench(setup())
        leaveStrayReplies(bench.monitor, atRead: index)
        #expect(isRefused(await bench.failure(of: change)), "stray reply at read \(index)")
        #expect(bench.monitor.sets.isEmpty)
        #expect(bench.monitor[code: colorCode]?.current == UInt16(AmbiglowColor.azure.rawValue))
    }
}

@Test(arguments: [1, 2])
func laggedRepliesAreRefusedBeforeTheSetAndUnconfirmedAfter(lag: Int) async throws {
    let cases: [(LightingChange, AmbiglowMode)] = [
        (.color(.blue), .starryNight), (.speed(.high), .starryNight), (.effect(.starryNight), .staticMode),
    ]
    for (change, effect) in cases {
        let setup = { monitor(effect, color: .azure) }
        let counts = try await readCounts(change, setup)
        for index in 0..<counts.total {
            let bench = try await Bench(setup())
            leaveStrayReplies(bench.monitor, atRead: index, lag: lag)
            let failure = await bench.failure(of: change)
            let label: Comment = "\(change) lag \(lag) at read \(index): \(String(describing: failure))"
            if index < counts.beforeSet {
                #expect(isRefused(failure), label)
                #expect(bench.monitor.sets.isEmpty, label)
            } else {
                #expect(isUnconfirmed(failure), label)
                #expect(bench.monitor.sets.count == 1, label)
            }
        }
    }
}

@Test(arguments: [SimulatedMonitor.FailedSet.reached, .lost])
func setThatReportsAnErrorIsUnconfirmedAndNotRetried(outcome: SimulatedMonitor.FailedSet) async throws {
    for change in [LightingChange.color(.azure), .effect(.colorShift)] {
        let bench = try await Bench(monitor())
        bench.monitor.failNextSets(outcome)
        #expect(await bench.failure(of: change) == .unconfirmed(.transport(-1)))
        #expect(bench.monitor.sets.count == 1)
        let changed: Bool =
            switch change {
            case .color: bench.monitor[code: colorCode]?.current == UInt16(AmbiglowColor.azure.rawValue)
            default: bench.monitor[code: effectCode]?.current == UInt16(AmbiglowMode.colorShift.rawValue)
            }
        #expect(changed == (outcome == .reached))
    }
}

@Test func readbackMustShowTheChangeAndNothingElse() async throws {
    for change in [LightingChange.color(.azure), .effect(.colorShift)] {
        let bench = try await Bench(monitor())
        bench.monitor.ignoresSets = true
        #expect(await bench.failure(of: change) == .unconfirmed(.updateNotConfirmed))
        #expect(bench.monitor.sets.count == 1)
    }

    let bench = try await Bench(monitor())
    onFirstWrite(of: LightingChange.color(.azure).setFrame, bench.monitor) { $0[code: speedCode]?.current = 2 }
    #expect(await bench.failure(of: .color(.azure)) == .unconfirmed(.updateNotConfirmed))
    #expect(bench.monitor.sets.count == 1)
}

@Test func corruptEffectReplyIsRefusedBeforeTheSetAndUnconfirmedAfter() async throws {
    // From Static Mode: the Pre-read takes 8 reads, so read 9 is the first Effect read of the
    // Effect confirmation before the Set. Read 21 is the first Effect read after it.
    for (index, sent) in [(9, false), (21, true)] {
        let bench = try await Bench(monitor(.staticMode))
        let reads = Counter()
        bench.monitor.onStep = { [weak monitor = bench.monitor] step in
            guard isRead(step), reads.next() == index else { return }
            monitor?.corruptNextReply()
        }
        let failure = await bench.failure(of: .effect(.starryNight))
        #expect(failure == (sent ? .unconfirmed(.invalidReply) : .refused(.unreadable(.invalidReply))))
        #expect(bench.monitor.sets.count == (sent ? 1 : 0))
    }
}

@Test func changeFromAStaleBaselineIsRefused() async throws {
    let bench = try await Bench(monitor())
    bench.monitor[code: colorCode]?.current = UInt16(AmbiglowColor.azure.rawValue)
    #expect(await bench.failure(of: .color(.red)) == .refused(.staleBaseline))
    #expect(bench.monitor.sets.isEmpty)
}

@Test func effectChangeKeepsTheNewEffectsOwnSettings() async throws {
    let bench = try await Bench(monitor())
    onFirstWrite(of: LightingChange.effect(.colorShift).setFrame, bench.monitor) {
        $0[code: colorCode]?.current = UInt16(AmbiglowColor.azure.rawValue)
        $0[code: speedCode]?.current = UInt16(AmbiglowSpeed.high.rawValue)
    }
    let result = try await bench.apply(.effect(.colorShift))
    #expect(result.mode == .colorShift && result.color == .azure && result.speed == .high)
}

@Test func catalogueMatchesTheMonitor() {
    #expect(LightingChange.effects.map(\.rawValue) == [1, 3, 4, 5, 6, 7])
    #expect(AmbiglowMode(rawValue: 2) == nil)
    #expect(
        AmbiglowColor.allCases == [
            .rainbow, .white, .red, .rose, .magenta, .violet, .blue, .azure,
            .cyan, .aqua, .green, .pear, .yellow, .orange,
        ])
    #expect(AmbiglowBrightness.allCases == [.bright, .brighter, .brightest])
    #expect(AmbiglowSpeed.allCases == [.low, .normal, .high])
}

@Test(arguments: AmbiglowMode.allCases)
func everyEffectChangeSendsOneEffectFrame(from effect: AmbiglowMode) async throws {
    for destination in AmbiglowMode.allCases where destination != effect {
        let bench = try await Bench(monitor(effect))
        let result = try await bench.apply(.effect(destination))
        let code = destination.rawValue
        #expect(bench.monitor.sets == [[0x86, 3, 0xE2, 0xA0, 0x19, 0, code, 0xE1 ^ code]])
        #expect(result.mode == destination)
    }
}

@Test(arguments: AmbiglowMode.allCases)
func parameterChangesSendExactFramesOnlyWhereTheEffectUsesThem(effect: AmbiglowMode) async throws {
    func check(
        _ change: LightingChange, frame suffix: [UInt8], from setup: SimulatedMonitor,
        active: Bool
    ) async throws {
        let bench = try await Bench(setup)
        if active {
            _ = try await bench.apply(change)
            #expect(bench.monitor.sets == [[0x86, 3, 0xE2, 0xA0] + suffix])
        } else {
            #expect(await bench.failure(of: change) == .refused(.unsupported))
            #expect(!bench.monitor.steps.contains(where: isRead))
            #expect(bench.monitor.sets.isEmpty)
        }
    }
    for color in AmbiglowColor.allCases {
        let raw = color.rawValue
        try await check(
            .color(color), frame: [0x1A, 0, raw, 0xE2 ^ raw],
            from: monitor(effect, color: raw == 0 ? .white : .rainbow),
            active: AmbiglowItem.color.isAvailable(in: effect))
    }
    for level in AmbiglowBrightness.allCases {
        let raw = level.rawValue
        try await check(
            .brightness(level), frame: [0x1C, 0, raw, 0xE4 ^ raw],
            from: monitor(effect, brightness: raw == 0 ? .brighter : .bright),
            active: AmbiglowItem.brightness.isAvailable(in: effect))
    }
    for speed in AmbiglowSpeed.allCases {
        let raw = speed.rawValue
        try await check(
            .speed(speed), frame: [0x1D, 0, raw, 0xE5 ^ raw],
            from: monitor(effect, speed: raw == 0 ? .normal : .low),
            active: AmbiglowItem.speed.isAvailable(in: effect))
    }
}
