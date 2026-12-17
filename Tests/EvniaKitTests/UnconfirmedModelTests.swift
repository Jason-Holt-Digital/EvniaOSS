import Testing

@testable import EvniaKit

private func gets(_ monitor: SimulatedMonitor) -> [UInt32] {
    monitor.steps.compactMap {
        guard case .write(let frame, _) = $0, frame.count > 2, frame[1] == 0x01 else { return nil }
        return frame.count == 6 ? 0xE2A000 | UInt32(frame[4]) : UInt32(frame[2])
    }
}

private func setCodes(_ monitor: SimulatedMonitor) -> [UInt32] {
    monitor.sets.compactMap(NeverWriteList.setCode)
}

private let allChanges: [DetailChange] = [
    .mute(true), .sharpness(6), .indicator(0), .resolutionNotice(true), .response(3), .transparency(2),
    .timeout(4), .smartContrast(true), .sRGB(true), .temperature(4), .crosshair(1), .shadowBoost(3),
]

@Test func recognisesEvniaModelsByEDIDName() {
    func display(_ name: String, manufacturer: String = "PHL", vendor: Int = 0x410C) -> Display {
        Display(name: name, manufacturer: manufacturer, vendor: vendor, product: 0x1234, edid: "e", port: 1)
    }
    let evnia = [
        "34M2C5601QA": "34M2C5601QA", "PHL 42M2N8900": "42M2N8900", "PHL 49M2C8900": "49M2C8900",
        "PHL 34M2C8600": "34M2C8600", "27M2N5500": "27M2N5500", "PHL 32M4N6801Z": "32M4N6801Z",
    ]
    for (name, model) in evnia {
        #expect(display(name).evniaModel == model, "\(name)")
    }
    // Philips Brilliance, Momentum and office displays, and other brands, are not Evnia.
    for name in ["PHL 272E1G", "PHL 346B1C", "PHL 558M1RY", "PHL 27B1U7903", "PHL 27M1N5500", "PHL 34M2C5601QA ", "", "PHL"] {
        #expect(display(name).evniaModel == nil, "\(name)")
    }
    #expect(display("34M2C5601QA", manufacturer: "DEL").evniaModel == nil)
    #expect(display("34M2C5601QA", vendor: 0x10AC).evniaModel == nil)
    #expect(SimulatedModel.allCases.allSatisfy { $0.target.display.evniaModel != nil && !$0.target.display.isMonitorModel })
}

@Test(arguments: SimulatedModel.allCases)
func readsOnlyListedCodesOnAnUnconfirmedModel(model: SimulatedModel) async throws {
    let monitor = SimulatedMonitor(model: model)
    let capabilities = try #require(Capabilities(parsing: model.capabilities))
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    #expect(panel.support == .unconfirmed(capabilities))
    #expect(panel.model == model.target.display.evniaModel)
    #expect(panel.levelAvailability.isEmpty)
    for page in DetailPage.allCases {
        _ = try? await evnia.details(page, on: panel)
    }
    #expect(monitor.sets.isEmpty)
    let read = Set(gets(monitor))
    #expect(!read.isEmpty)
    for code in read {
        #expect(capabilities.lists(code), "read \(String(code, radix: 16)), which the model doesn't list")
    }
    // Smart MBR and MBR Sync answer on the simulated monitor but neither model lists them.
    #expect(!read.contains(Item.mbr.rawValue) && !read.contains(Item.mbrSync.rawValue))
}

@Test func anUnlistedSettingIsHiddenAndListedOnesAreViewOnly() async throws {
    let monitor = SimulatedMonitor(model: .qdOLED34)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    let gaming = try await evnia.details(.gaming, on: panel)
    #expect(gaming.viewOnly)
    for item: Item in [.mbr, .mbrSync, .response] {
        #expect(gaming[item] == nil, "\(item) isn't in the 34M2C8600's string")
        #expect(gaming.availability(item) == .unavailable)
    }
    #expect(gaming[.crosshair] == 0 && gaming.availability(.crosshair) == .viewOnly)
    #expect(gaming[.profile] == 0 && gaming.availability(.profile) == .viewOnly)
    let picture = try await evnia.details(.picture, on: panel)
    #expect(picture[.sharpness] != nil && picture.availability(.sharpness) == .viewOnly)
    #expect(picture.levelAvailability.isEmpty)
}

@Test(arguments: SimulatedModel.allCases)
func refusesEveryChangeButLevelsOnAnUnconfirmedModel(model: SimulatedModel) async throws {
    let monitor = SimulatedMonitor(model: model)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    var baseline = try await evnia.details(.picture, on: panel)
    for page in [DetailPage.gaming, .audio, .menus] {
        baseline = Readouts(
            values: baseline.values.merging(try await evnia.details(page, on: panel).values) { $1 }, lighting: nil, viewOnly: true)
    }
    for change in allChanges {
        await #expect(throws: ChangeFailure.refused(.notAllowed), "\(change)") {
            try await evnia.apply(change, baseline: baseline, on: panel)
        }
    }
    await #expect(throws: ChangeFailure.refused(.notAllowed)) { try await evnia.selectProfile(4, on: panel) }
    let lighting = AmbiglowSnapshot(mode: .staticMode, color: .blue, brightness: .brightest, speed: nil)
    await #expect(throws: ChangeFailure.refused(.notAllowed)) {
        try await evnia.setRear(.brightness(.bright), baseline: lighting, on: panel)
    }
    #expect(monitor.sets.isEmpty)
}

@Test(arguments: SimulatedModel.allCases)
func levelsChangeWithReadbackAndNoGuardReads(model: SimulatedModel) async throws {
    let monitor = SimulatedMonitor(model: model)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    for (level, value) in [(Level.brightness, 40), (.contrast, 60), (.volume, 10)] {
        monitor.forgetSteps()
        #expect(try await evnia.change(level, by: .absolute(value), on: panel) == value)
        #expect(setCodes(monitor) == [UInt32(level.feature.rawValue)])
        #expect(gets(monitor) == [UInt32(level.feature.rawValue), UInt32(level.feature.rawValue)])
        #expect(monitor[code: UInt32(level.feature.rawValue)]?.current == UInt16(value))
    }
    monitor.ignoresSets = true
    await #expect(throws: ChangeFailure.unconfirmed(.updateNotConfirmed)) {
        try await evnia.change(.brightness, by: .absolute(70), on: panel)
    }
}

@Test func aLevelTheModelDoesntListIsNeverChanged() async throws {
    let monitor = SimulatedMonitor(model: .oled49)
    monitor.capabilities = monitor.capabilities.replacingOccurrences(of: " 62 ", with: " ")
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    #expect(panel.levels[.volume] == nil)
    await #expect(throws: ChangeFailure.refused(.notAllowed)) {
        try await evnia.change(.volume, by: .absolute(20), on: panel)
    }
    #expect(monitor.sets.isEmpty)
}

@Test(arguments: SimulatedModel.allCases)
func oledCareIsNeverSent(model: SimulatedModel) async throws {
    let monitor = SimulatedMonitor(model: model)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    let baseline = try await evnia.details(.screen, on: panel)
    for change in allChanges { _ = try? await evnia.apply(change, baseline: baseline, on: panel) }
    for level in Level.allCases { _ = try? await evnia.change(level, by: .delta(5), on: panel) }
    _ = try? await evnia.selectProfile(4, on: panel)
    #expect(Set(setCodes(monitor)).isSubset(of: [0x10, 0x12, 0x62]))
    for code: UInt32 in [0xE2A034, 0xE2A035, 0xE2A036, 0xE2A037, 0xE2A043] {
        #expect(monitor[code: code]?.current == 0)
    }
}

@Test func readsTheCapabilitiesStringOncePerTarget() async throws {
    let monitor = SimulatedMonitor(model: .qdOLED34)
    let evnia = Evnia(simulating: monitor)
    func capabilityRequests() -> Int {
        monitor.steps.filter { if case .write(let frame, _) = $0 { frame[1] == 0xF3 } else { false } }.count
    }
    _ = try await evnia.poll()
    let first = capabilityRequests()
    #expect(first == (SimulatedMonitor.capabilities34M2C8600.utf8.count + 31) / 32 + 1)
    _ = try await evnia.poll()
    #expect(capabilityRequests() == first)
    monitor.currentTarget = SimulatedModel.oled49.target
    monitor.capabilities = SimulatedMonitor.capabilitiesOLED
    let panel = try await evnia.poll()
    #expect(capabilityRequests() > first)
    #expect(panel.support == .unconfirmed(try #require(Capabilities(parsing: SimulatedMonitor.capabilitiesOLED))))
}

@Test func anUnreadableCapabilitiesStringFailsTheRefresh() async throws {
    let monitor = SimulatedMonitor(model: .qdOLED34)
    monitor.capabilities = "(prot(monitor)model(34M2C8600))"
    await #expect(throws: MonitorError.invalidReply) { try await Evnia(simulating: monitor).poll() }
    #expect(monitor.sets.isEmpty)
}

@Test func theConfirmedModelNeverReadsCapabilities() async throws {
    let monitor = SimulatedMonitor()
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    #expect(panel.support == .confirmed && panel.model == "34M2C5601QA")
    _ = try await evnia.details(.picture, on: panel)
    #expect(!monitor.transcript.contains { $0.hasPrefix("write 83 F3") })
}

@Test func theDiagnosticReadsOnlyListedCodesOnAnUnconfirmedModel() async throws {
    let monitor = SimulatedMonitor(model: .qdOLED34)
    let capabilities = try #require(Capabilities(parsing: SimulatedModel.qdOLED34.capabilities))
    let evnia = Evnia(simulating: monitor)
    await #expect(throws: MonitorError.unsupported) { try await evnia.probe() }
    #expect(gets(monitor).isEmpty)
    let values = try await evnia.snapshot()
    let read = gets(monitor)
    #expect(!read.isEmpty)
    for code in read {
        #expect(capabilities.lists(code), "read \(String(code, radix: 16)), which the model doesn't list")
    }
    for item in values where !capabilities.lists(UInt32(item.feature.rawValue)) {
        #expect(throws: MonitorError.unsupported) { try item.value.get() }
    }
    #expect(monitor.sets.isEmpty)
}
