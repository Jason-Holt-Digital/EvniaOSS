import Testing

@testable import EvniaKit

@MainActor
struct ChangeNoticeTests {
    private func settle(_ model: PanelModel) async throws {
        let deadline = ContinuousClock.now + .seconds(5)
        while MonitorOperation.allCases.contains(where: model.isRunning) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    private func ready(_ monitor: SimulatedMonitor) async throws -> PanelModel {
        let model = PanelModel(device: Evnia(simulating: monitor))
        model.refresh()
        try await settle(model)
        try #require(model.value(.contrast) != nil)
        return model
    }

    @Test(arguments: [SimulatedMonitor.FailedSet.reached, .lost])
    func aSetWriteThatThrowsCannotBeConfirmed(_ failure: SimulatedMonitor.FailedSet) async throws {
        let monitor = SimulatedMonitor()
        let model = try await ready(monitor)
        monitor.failNextSets(failure)
        model.set(.contrast, to: 40)
        try await settle(model)
        #expect(monitor.sets.count == 1)
        #expect(model.notice(.level(.contrast)) == .couldNotConfirm)
        #expect(model.value(.contrast) == nil && model.snapshot != nil)
    }

    @Test func aStrayReplyBeforeTheSetWriteLeavesTheLevelNotChanged() async throws {
        let monitor = SimulatedMonitor()
        let model = try await ready(monitor)
        let shown = model.value(.contrast)
        monitor.leaveStrayReply(SimulatedMonitor.reply(to: 0x10, echo: 0x10, setting: .init(current: 100, maximum: 100)))
        model.set(.contrast, to: 40)
        try await settle(model)
        #expect(monitor.sets.isEmpty)
        #expect(model.notice(.level(.contrast)) == .notChanged)
        #expect(model.value(.contrast) == shown)
    }
}
