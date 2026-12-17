import Testing

@testable import EvniaKit

private let catalogue = Set(Feature.allCases.map(\.rawValue) + Item.allCases.filter { !$0.extended }.map(\.code))
private let philipsCatalogue = Set(Item.allCases.filter(\.extended).map(\.code) + AmbiglowItem.allCases.map(\.rawValue))

private let otherBrand = SurveyedDisplay(
    display: Display(name: "U2723QE", manufacturer: "DEL", vendor: 0x10AC, product: 0x4247, edid: "other", port: 2),
    proxyID: 7)
private let otherEvnia = SurveyedDisplay(
    display: Display(name: "PHL 42M2N8900", manufacturer: "PHL", vendor: 0x410C, product: 0xC29E, edid: "42", port: 3),
    proxyID: 9)
private let noService = SurveyedDisplay(
    display: Display(name: "PHL 49M2C8900L", manufacturer: "PHL", vendor: 0x410C, product: 0xC320, edid: "49", port: 4),
    proxyID: nil)

private func writes(_ monitor: SimulatedMonitor) -> [[UInt8]] {
    monitor.steps.compactMap {
        guard case .write(let frame, _) = $0 else { return nil }
        return frame
    }
}

/// Fails if a frame is anything but a Get of an app catalogue code or a Capabilities Request.
private func expectReadOnly(_ frame: [UInt8]) {
    #expect(frame.reduce(0x6E ^ 0x51, ^) == 0)
    #expect(frame.first == 0x80 | UInt8(frame.count - 2))
    switch Array(frame.dropFirst().dropLast()) {
    case let payload where payload.count == 2 && payload[0] == 0x01:
        #expect(catalogue.contains(payload[1]), "Get of \(payload[1]) is outside the app's catalogue")
    case let payload where payload.count == 4 && payload[0...2] == [0x01, 0xE2, 0xA0]:
        #expect(philipsCatalogue.contains(payload[3]), "Get of E2A0\(payload[3]) is outside the app's catalogue")
    case let payload where payload.count == 3 && payload[0] == 0xF3:
        break
    default:
        Issue.record("Not a read-only frame: \(hex(frame))")
    }
}

@Test func everyReportRequestIsAGetOrCapabilitiesRequest() {
    let requests =
        (0...255).map { ReportRequest.standard(UInt8($0)) } + (0...255).map { ReportRequest.philips(UInt8($0)) }
        + [0, 32, 0x1234, 0xFFFF].map { ReportRequest.capabilities(offset: $0) }
    for request in requests {
        let frame = request.frame
        #expect([0x01, 0xF3].contains(frame[1]), "\(request) builds \(hex(frame))")
        #expect(frame.reduce(0x6E ^ 0x51, ^) == 0)
    }
}

@Test func reportReadsOnlyAppCodesAndOnlyFromPhilipsDisplays() async throws {
    let monitor = SimulatedMonitor()
    monitor.surveyedDisplays = [
        SurveyedDisplay(display: SimulatedMonitor.target.display, proxyID: 0),
        otherBrand, otherEvnia, noService,
    ]
    let report = try await Evnia(simulating: monitor).report()

    #expect(monitor.sets.isEmpty)
    let frames = writes(monitor)
    #expect(!frames.isEmpty)
    frames.forEach(expectReadOnly)
    let oledCare: Set<UInt8> = [0x34, 0x35, 0x36, 0x37, 0x43, 0x47, 0x50, 0x51, 0x53]
    #expect(frames.allSatisfy { $0.count != 6 || !oledCare.contains($0[4]) })
    // Two Philips displays have a DDC service; the other brand is never opened.
    #expect(monitor.steps.filter { if case .open = $0 { true } else { false } }.count == 2)
    #expect(monitor.transcript.filter { $0 == "survey" }.count == 2)

    #expect(
        report.entries.map(\.display) == [
            SimulatedMonitor.target.display, otherBrand.display,
            otherEvnia.display, noService.display,
        ])
    guard case .read(let readings) = report.entries[0].access else {
        Issue.record("The supported Monitor was not read")
        return
    }
    #expect(try readings.capabilities.get() == SimulatedMonitor.capabilityString)
    let brightness = try #require(readings.standard.first { $0.code == 0x10 })
    #expect(try brightness.value.get().current == 100)
    let effect = try #require(readings.philips.first { $0.code == AmbiglowItem.mode.rawValue })
    #expect(effect.consistent)
    #expect(try effect.passes[0].value.get().current == 7)
    #expect(readings.philips.count == philipsCatalogue.count)
    guard case .skipped = report.entries[1].access, case .skipped = report.entries[3].access else {
        Issue.record("A display without Philips DDC access was read")
        return
    }

    let text = report.markdown(mac: "Mac16,10, Version 26.2")
    #expect(text.contains("(read-only)"))
    #expect(text.contains("Nothing was written to any display."))
    #expect(text.contains("product 0xC29E (PHLC29E)"))
    #expect(text.contains("not a Philips display, so nothing was sent"))
    #expect(text.contains("- EvniaOSS: confirmed model"))
    #expect(text.contains("- EvniaOSS: unconfirmed model: experimental, changes only brightness, contrast and volume"))
    #expect(text.contains("- EvniaOSS: not supported; not a recognised Philips Evnia"))
    #expect(text.contains("| E2A019 | ambiglow mode | 7 of 5"))
}

@Test(arguments: [100, 300, 600, 1000])
func laggedRepliesAreNotReportedAsAgreeing(latency: Int) async throws {
    let monitor = SimulatedMonitor()
    monitor.latency = .milliseconds(latency)
    let report = try await Evnia(simulating: monitor).report()
    #expect(monitor.sets.isEmpty)
    writes(monitor).forEach(expectReadOnly)
    guard case .read(let readings) = report.entries[0].access else {
        Issue.record("The Monitor was not read")
        return
    }
    #expect(readings.philips.allSatisfy { !$0.consistent })
}

@Test func capabilityFragments() throws {
    let first = SimulatedMonitor.capabilityReply(offset: 0, from: Array("(prt(lcd))".utf8))
    #expect(try DDC.capabilityFragment(first, offset: 0) == Array("(prt(lcd))".utf8))
    #expect(throws: MonitorError.invalidReply) { try DDC.capabilityFragment(first, offset: 32) }
    var corrupt = first
    corrupt[6] ^= 1
    #expect(throws: MonitorError.invalidReply) { try DDC.capabilityFragment(corrupt, offset: 0) }
    let end = SimulatedMonitor.capabilityReply(offset: 10, from: Array("(prt(lcd))".utf8))
    #expect(try DDC.capabilityFragment(end, offset: 10).isEmpty)
    #expect(DDC.capabilities(offset: 0x0120) == [0x83, 0xF3, 0x01, 0x20, 0x6E ^ 0x51 ^ 0x83 ^ 0xF3 ^ 0x01 ^ 0x20])
}

@Test func onlyTheSupportedModelMatches() {
    #expect(SimulatedMonitor.target.display.isMonitorModel)
    #expect(!otherEvnia.display.isMonitorModel)
    #expect(!otherBrand.display.isMonitorModel)
}
