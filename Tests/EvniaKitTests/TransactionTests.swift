import CoreGraphics
import Foundation
import Testing
import os

@testable import EvniaKit

private let brightnessQuery: [UInt8] = [0x82, 1, 0x10, 0xAC]
private let contrastQuery: [UInt8] = [0x82, 1, 0x12, 0xAE]
private let dip: [UInt8] = [0x84, 3, 0x10, 0, 95, 0xF7]
private let original: [UInt8] = [0x84, 3, 0x10, 0, 100, 0xCC]

private let otherMonitor = Target(
    display: Display(
        name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C, product: 0xC461,
        edid: "another", port: 2),
    proxyID: 1, displayID: 0xE71A_0002)

private struct Trigger: Sendable {
    let frame: [UInt8]
    let number: Int
    let action: @Sendable () -> Void
}

/// Runs each action right after the monitor receives the given frame for the given time (1-based).
private func on(_ monitor: SimulatedMonitor, _ triggers: Trigger...) {
    let seen = OSAllocatedUnfairLock(initialState: [[UInt8]: Int]())
    monitor.onStep = { step in
        guard case .write(let frame, _) = step else { return }
        let count = seen.withLock {
            $0[frame, default: 0] += 1
            return $0[frame, default: 0]
        }
        for trigger in triggers where trigger.frame == frame && trigger.number == count { trigger.action() }
    }
}

private func cancelCurrentTask() {
    withUnsafeCurrentTask { $0?.cancel() }
}

private func connected(_ monitor: SimulatedMonitor) async throws -> (Evnia, PanelSnapshot) {
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    monitor.forgetSteps()
    return (evnia, panel)
}

private func verify(_ monitor: SimulatedMonitor) async -> Result<BrightnessCheck, any Error> {
    let evnia = Evnia(simulating: monitor)
    return await Task { try await evnia.verifyBrightness() }.result
}

private func brightness(_ monitor: SimulatedMonitor) -> UInt16? {
    monitor[code: 0x10]?.current
}

@Test(arguments: Level.allCases)
func changesOnlySelectedLevel(_ level: Level) async throws {
    let monitor = SimulatedMonitor()
    let (evnia, panel) = try await connected(monitor)
    #expect(try await evnia.change(level, by: .absolute(63), on: panel) == 63)
    let levels = [0x10, 0x12, 0x62].map { monitor[code: $0]?.current }
    #expect(levels == Level.allCases.map { $0 == level ? 63 : $0 == .brightness ? 100 : 50 })
    #expect(monitor.sets.count == 1)
    await #expect(throws: ChangeFailure.refused(.outOfRange)) { try await evnia.change(level, by: .absolute(101), on: panel) }
    #expect(monitor.sets.count == 1)
    #expect(throws: MonitorError.outOfRange) { try DDC.adjustment(level, to: -1) }
}

@Test func boundedRelativeUpdatesAndFailedVerification() async throws {
    let monitor = SimulatedMonitor()
    let (evnia, panel) = try await connected(monitor)
    #expect(try await evnia.change(.brightness, by: .delta(5), on: panel) == 100)
    #expect(monitor.sets.isEmpty)
    monitor[code: 0x10]?.current = 3
    #expect(try await evnia.change(.brightness, by: .delta(-5), on: panel) == 0)
    monitor.ignoresSets = true
    await #expect(throws: ChangeFailure.unconfirmed(.updateNotConfirmed)) {
        try await evnia.change(.brightness, by: .absolute(75), on: panel)
    }
}

@Test func validZeroAndUnavailableAreDifferent() async throws {
    let monitor = SimulatedMonitor()
    monitor[code: 0x10]?.current = 0
    monitor[code: 0x62]?.current = 0
    on(monitor, Trigger(frame: contrastQuery, number: 1) { monitor.corruptNextReply() })
    let values = try await Evnia(simulating: monitor).snapshot()
    #expect(values.map(\.feature) == [.brightness, .contrast, .volume, .input])
    #expect(try values[0].value.get().current == 0)
    #expect(values[1].value == .failure(.invalidReply))
    #expect(try values[2].value.get().current == 0)
}

@Test func dipAndVerify() async throws {
    let monitor = SimulatedMonitor()
    let check = try await verify(monitor).get()
    #expect([check.before, check.dimmed, check.restored, check.confirmed].map(\.current) == [100, 95, 100, 100])
    #expect(monitor.sets == [dip, original])
    #expect(check.restoreAttempts == 1)
}

// The snapshot reads brightness first; changing it after that query reaches the check's own reads.
@Test(arguments: [false, true])
func refusesUnstableOrUnexpectedOriginal(unstable: Bool) async {
    let monitor = SimulatedMonitor()
    on(monitor, Trigger(frame: brightnessQuery, number: unstable ? 2 : 1) { monitor[code: 0x10]?.current = 98 })
    await #expect(throws: MonitorError.unsafeBaseline) { try await verify(monitor).get() }
    #expect(monitor.sets.isEmpty)
}

@Test(arguments: [false, true])
func cancellation(afterSend: Bool) async {
    let monitor = SimulatedMonitor()
    on(
        monitor,
        afterSend
            ? Trigger(frame: dip, number: 1, action: cancelCurrentTask)
            : Trigger(frame: brightnessQuery, number: 3, action: cancelCurrentTask))
    await #expect(throws: CancellationError.self) { try await verify(monitor).get() }
    #expect(monitor.sets == (afterSend ? [dip, original] : []))
    #expect(brightness(monitor) == 100)
}

@Test func failedSendCanStillChangeBrightness() async {
    let monitor = SimulatedMonitor()
    monitor.failNextSets(.reached)
    await #expect(throws: MonitorError.transport(-1)) { try await verify(monitor).get() }
    #expect(brightness(monitor) == 100)
    #expect(monitor.sets == [dip, original])
}

@Test(arguments: [false, true])
func failedDimReadStillRestores(malformed: Bool) async {
    let monitor = SimulatedMonitor()
    on(
        monitor,
        Trigger(frame: dip, number: 1) {
            if malformed { monitor.corruptNextReply() } else { monitor[code: 0x10]?.current = 100 }
        })
    await #expect(throws: malformed ? MonitorError.invalidReply : .dimNotConfirmed) { try await verify(monitor).get() }
    #expect(monitor.sets == [dip, original])
    #expect(brightness(monitor) == 100)
}

@Test func retryOnlyRestoration() async throws {
    let monitor = SimulatedMonitor()
    on(monitor, Trigger(frame: dip, number: 1) { monitor.failNextSets(.lost) })
    let result = try await verify(monitor).get()
    #expect(result.restoreAttempts == 2)
    #expect(monitor.sets == [dip, original, original])
    #expect(result.confirmed.current == 100)
}

@Test func lostConfirmationRetriesRecovery() async throws {
    let monitor = SimulatedMonitor()
    // Brightness reads: snapshot, stable original twice, dimmed, restored, then the confirmation.
    on(monitor, Trigger(frame: brightnessQuery, number: 6) { monitor.corruptNextReply() })
    let result = try await verify(monitor).get()
    #expect(monitor.sets == [dip, original, original])
    #expect(result.confirmed.current == 100)
}

@Test(arguments: [false, true])
func failedRecoveryTakesPriority(disconnected: Bool) async {
    let monitor = SimulatedMonitor()
    monitor.failNextSets(.reached)
    on(
        monitor,
        Trigger(frame: dip, number: 1) {
            if disconnected { monitor.currentTarget = otherMonitor } else { monitor.failNextSets(.lost, count: 2) }
        })
    await #expect(throws: MonitorError.restoreUnconfirmed) { try await verify(monitor).get() }
    #expect(monitor.sets == (disconnected ? [dip] : [dip, original, original]))
}

@Test func concurrentSnapshotsDoNotInterleave() async throws {
    let monitor = SimulatedMonitor()
    monitor.onStep = { _ in Thread.sleep(forTimeInterval: 0.001) }
    let evnia = Evnia(simulating: monitor)
    async let first = evnia.snapshot()
    async let second = evnia.snapshot()
    _ = try await (first, second)
    let reads = ["write 82 01 10 AC", "write 82 01 12 AE", "write 82 01 62 DE", "write 82 01 60 DC"]
        .flatMap { [$0, "wait 60ms", "read"] }
    let one = ["locate", "open"] + reads + ["locate"]
    #expect(monitor.transcript == one + one)
}

@Test(arguments: [SimulatedMonitor.FailedSet.reached, .lost])
func aSendThatThrowsIsUnconfirmedNotRefused(_ failure: SimulatedMonitor.FailedSet) async throws {
    let monitor = SimulatedMonitor()
    let (evnia, panel) = try await connected(monitor)
    monitor.failNextSets(failure)
    await #expect(throws: ChangeFailure.unconfirmed(.transport(-1))) {
        try await evnia.change(.contrast, by: .absolute(40), on: panel)
    }
    #expect(monitor.sets.count == 1)
}

@Test func aDifferentTargetRefusesTheChangeBeforeAnyRequest() async throws {
    let monitor = SimulatedMonitor()
    let (evnia, panel) = try await connected(monitor)
    monitor.currentTarget = otherMonitor
    await #expect(throws: ChangeFailure.refused(.disconnected(.connectionChanged))) {
        try await evnia.change(.contrast, by: .absolute(40), on: panel)
    }
    #expect(monitor.transcript == ["locate", "open"])
}

@Test func simulatedDisplayIDMatchesNoRealDisplay() {
    var count: UInt32 = 0
    #expect(CGGetOnlineDisplayList(0, nil, &count) == .success)
    var online = [CGDirectDisplayID](repeating: 0, count: Int(count))
    #expect(CGGetOnlineDisplayList(count, &online, &count) == .success)
    #expect(!online.contains(SimulatedMonitor.target.displayID))
    #expect(PanelSnapshot(levels: [:], input: nil).displayID == SimulatedMonitor.target.displayID)
}

@Test func theFirstSetWriteDecidesRefusedOrUnconfirmed() {
    let checks: [(any Error, Bool, ChangeFailure)] = [
        (MonitorError.updateNotConfirmed, false, .refused(.staleBaseline)),
        (MonitorError.updateNotConfirmed, true, .unconfirmed(.updateNotConfirmed)),
        (Refusal.notAllowed, false, .refused(.notAllowed)),
        (MonitorError.invalidReply, false, .refused(.unreadable(.invalidReply))),
        (MonitorError.targetMissing, false, .refused(.disconnected(.targetMissing))),
        (CancellationError(), false, .refused(.cancelled)),
        (CancellationError(), true, .unconfirmed(nil)),
    ]
    for (error, sent, expected) in checks {
        #expect(ChangeFailure.classify(error, sent: sent) as? ChangeFailure == expected, "\(error) sent: \(sent)")
    }
}
