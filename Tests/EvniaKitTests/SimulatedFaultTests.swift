import Testing
@testable import EvniaKit

private let staticModeReply: [UInt8] = SimulatedMonitor.reply(to: 0xE2A019, echo: 0xE2,
                                                               setting: .init(current: 7, maximum: 5))

@Test func waitsShorterThanTheMonitorsLatencyGetStaleReplies() async throws {
    let ready = SimulatedMonitor()
    ready.latency = .milliseconds(60)
    let values = try await Evnia(simulating: ready).snapshot()
    #expect(values.allSatisfy { (try? $0.value.get()) != nil })

    let slow = SimulatedMonitor()
    slow.latency = .milliseconds(61)
    let late = try await Evnia(simulating: slow).snapshot()
    #expect(late.allSatisfy { (try? $0.value.get()) == nil })
}

@Test func strayReplyBeforeAReadIsRefused() async throws {
    let monitor = SimulatedMonitor()
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    monitor.leaveStrayReply(SimulatedMonitor.reply(to: 0x10, echo: 0x10, setting: .init(current: 100, maximum: 100)))
    await #expect(throws: MonitorError.invalidReply) { try await evnia.details(.gaming, on: panel) }
    #expect(monitor.sets.isEmpty)
}

@Test func strayAmbiglowReplyStopsAnEffectChangeBeforeWriting() async throws {
    let monitor = SimulatedMonitor()
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    let baseline = try #require(try await evnia.details(.lighting, on: panel).lighting)
    monitor.leaveStrayReply(staticModeReply)
    await #expect(throws: ChangeFailure.refused(.unreadable(.invalidReply))) {
        try await evnia.setRear(.effect(.starryNight), baseline: baseline, on: panel)
    }
    #expect(monitor.sets.isEmpty)
}
