import Foundation
import os
import Testing
@testable import EvniaKit

private final class SimulatedDisplay: Adjustable {
    var brightness: UInt8 = 100
    var reads = 0
    var writes: [DDC.Brightness] = []
    var failDip = false
    var loseConnection = false
    var ignoredRestores = 0
    var failRead: Int?
    var overrides: [Int: UInt8] = [:]
    var changed: [Level] = []

    func set(_ level: Level, to value: Int) throws {
        changed.append(level)
        brightness = UInt8(value)
    }

    func validate() throws {
        if loseConnection && !writes.isEmpty { throw MonitorError.connectionChanged }
    }

    func read(_ feature: Feature) throws(MonitorError) -> Reading {
        reads += 1
        if reads == failRead { throw .invalidReply }
        let current = overrides[reads] ?? brightness
        let data: [UInt8] = [0x6E, 0x88, 2, 0, feature.rawValue, 0, 0, 100, 0, current]
        return try DDC.decode(data + [data.reduce(0x50, ^)], for: feature)
    }

    func brightness(_ level: DDC.Brightness) throws {
        writes.append(level)
        if level == .original && ignoredRestores > 0 {
            ignoredRestores -= 1
            throw MonitorError.transport(-1)
        }
        brightness = level.rawValue
        if level == .dip && failDip { throw MonitorError.transport(-1) }
    }
}

@Test(arguments: Level.allCases)
func changesOnlySelectedLevel(_ level: Level) throws {
    let display = SimulatedDisplay()
    #expect(try level.apply(.absolute(63), on: display) == 63)
    #expect(display.changed == [level])
    #expect(display.reads == 2)
    #expect(try DDC.adjustment(level, to: 63)[2] == level.feature.rawValue)
    #expect(throws: MonitorError.outOfRange) { try level.apply(.absolute(101), on: display) }
    #expect(throws: MonitorError.outOfRange) { try DDC.adjustment(level, to: -1) }
    #expect(display.changed == [level])
}

@Test func boundedRelativeUpdatesAndFailedVerification() throws {
    let display = SimulatedDisplay()
    #expect(try Level.brightness.apply(.delta(5), on: display) == 100)
    #expect(display.changed.isEmpty)
    display.brightness = 3
    #expect(try Level.brightness.apply(.delta(-5), on: display) == 0)
    display.overrides[5] = 3
    #expect(throws: MonitorError.updateNotConfirmed) {
        try Level.brightness.apply(.absolute(75), on: display)
    }
}

@Test func validZeroAndUnavailableAreDifferent() async throws {
    let display = SimulatedDisplay()
    display.brightness = 0
    display.failRead = 2
    let values = try await Evnia.shared.snapshot(on: display)
    #expect(values.map(\.feature) == [.brightness, .contrast, .volume, .input])
    #expect(try values[0].value.get().current == 0)
    #expect(values[1].value == .failure(.invalidReply))
    #expect(try values[2].value.get().current == 0)
}

@Test func dipAndVerify() throws {
    let display = SimulatedDisplay()
    let check = try BrightnessCheck.run(on: display) { false }
    #expect([check.before, check.dimmed, check.restored, check.confirmed].map(\.current) == [100, 95, 100, 100])
    #expect(display.reads == 5)
    #expect(display.writes == [.dip, .original])
    #expect(check.restoreAttempts == 1)
}

@Test(arguments: [1, 2])
func refusesUnstableOrUnexpectedOriginal(index: Int) {
    let display = SimulatedDisplay()
    display.overrides[index] = 98
    #expect(throws: MonitorError.unsafeBaseline) { try BrightnessCheck.run(on: display) { false } }
    #expect(display.writes.isEmpty)
}

@Test(arguments: [false, true])
func cancellation(afterSend: Bool) {
    let display = SimulatedDisplay()
    #expect(throws: CancellationError.self) {
        try BrightnessCheck.run(on: display) { !afterSend || !display.writes.isEmpty }
    }
    #expect(display.writes == (afterSend ? [.dip, .original] : []))
    #expect(display.brightness == 100)
}

@Test func failedSendCanStillChangeBrightness() {
    let display = SimulatedDisplay()
    display.failDip = true
    #expect(throws: MonitorError.transport(-1)) { try BrightnessCheck.run(on: display) { false } }
    #expect(display.brightness == 100)
    #expect(display.writes == [.dip, .original])
    #expect(display.reads == 4)
}

@Test(arguments: [false, true])
func failedDimReadStillRestores(malformed: Bool) {
    let display = SimulatedDisplay()
    if malformed { display.failRead = 3 } else { display.overrides[3] = 100 }
    #expect(throws: malformed ? MonitorError.invalidReply : .dimNotConfirmed) {
        try BrightnessCheck.run(on: display) { false }
    }
    #expect(display.writes == [.dip, .original])
    #expect(display.brightness == 100)
}

@Test func retryOnlyRestoration() throws {
    let display = SimulatedDisplay()
    display.ignoredRestores = 1
    let result = try BrightnessCheck.run(on: display) { false }
    #expect(result.restoreAttempts == 2)
    #expect(display.writes == [.dip, .original, .original])
    #expect(result.confirmed.current == 100)
}

private struct TraceDisplay: Connection, Sendable {
    let trace: OSAllocatedUnfairLock<[Int]>
    let caller: Int

    func validate() throws {}

    func read(_ feature: Feature) throws(MonitorError) -> Reading {
        trace.withLock { $0.append(caller) }
        Thread.sleep(forTimeInterval: 0.001)
        throw .unsupported
    }

    func brightness(_ level: DDC.Brightness) throws {
        Issue.record("Read-only snapshots must never change brightness")
    }
}

@Test func concurrentSnapshotsDoNotInterleave() async throws {
    let trace = OSAllocatedUnfairLock(initialState: [Int]())
    async let first = Evnia.shared.snapshot(on: TraceDisplay(trace: trace, caller: 1))
    async let second = Evnia.shared.snapshot(on: TraceDisplay(trace: trace, caller: 2))
    _ = try await (first, second)
    let actual = trace.withLock { $0 }
    #expect(actual == [1, 1, 1, 1, 2, 2, 2, 2] || actual == [2, 2, 2, 2, 1, 1, 1, 1])
}

@Test func lostConfirmationRetriesRecovery() throws {
    let display = SimulatedDisplay()
    display.failRead = 5
    let result = try BrightnessCheck.run(on: display) { false }
    #expect(display.writes == [.dip, .original, .original])
    #expect(result.confirmed.current == 100)
}

@Test(arguments: [false, true])
func failedRecoveryTakesPriority(disconnected: Bool) {
    let display = SimulatedDisplay()
    display.failDip = true
    display.loseConnection = disconnected
    display.ignoredRestores = 2
    #expect(throws: MonitorError.restoreUnconfirmed) { try BrightnessCheck.run(on: display) { false } }
    #expect(display.writes == (disconnected ? [.dip] : [.dip, .original, .original]))
}
