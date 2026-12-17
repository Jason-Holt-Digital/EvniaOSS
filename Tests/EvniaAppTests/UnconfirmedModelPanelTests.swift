import Testing

@testable import EvniaApp
@testable import EvniaKit

@MainActor @Test func anUnconfirmedModelOffersOnlyLevels() async throws {
    let model = PanelModel(device: Evnia(simulating: SimulatedMonitor(model: .qdOLED34)))
    model.refresh()
    for _ in 0..<100 where model.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
    let snapshot = try #require(model.snapshot)
    #expect(model.isUnconfirmedModel && snapshot.model == "34M2C8600")
    #expect(!model.canSelectProfile && !model.supportsLightingEdits)
    #expect(Level.allCases.allSatisfy { snapshot.availability($0) == .editable })
    model.set(.brightness, to: 40)
    for _ in 0..<100 where model.pending(.brightness) { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.value(.brightness) == 40 && model.notice(.level(.brightness)) == nil)
}

@MainActor @Test func theConfirmedModelIsNotMarkedExperimental() async throws {
    let model = PanelModel(device: Evnia(simulating: SimulatedMonitor()))
    model.refresh()
    for _ in 0..<100 where model.snapshot == nil { try await Task.sleep(for: .milliseconds(10)) }
    #expect(model.snapshot?.model == "34M2C5601QA" && !model.isUnconfirmedModel && model.supportsLightingEdits)
}
