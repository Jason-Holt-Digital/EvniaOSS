import Testing

@testable import EvniaKit

@Test func parsesThe34M2C8600CapabilitiesString() throws {
    let capabilities = try #require(Capabilities(parsing: SimulatedMonitor.capabilities34M2C8600))
    #expect(capabilities.codes[0x14] == [0x02, 0x04, 0x05, 0x06, 0x07, 0x08, 0x0A, 0x0B, 0x0D])
    #expect(capabilities.codes[0x60] == [0x11, 0x12, 0x0F, 0x15, 0x21, 0x22, 0x2F, 0x35])
    #expect(capabilities.codes[0x87] == [])
    #expect(capabilities.codes[0xE2A020] == [0x02, 0x03, 0x04, 0x0F])
    #expect(capabilities.codes[0xE2A00A] == [])
    #expect(capabilities.codes[0xF7] == [0x42])
    for code: UInt32 in [0x10, 0x12, 0x62, 0xDC, 0xE2A004, 0xE2A006, 0xE2A044, 0xE2A019, 0xE2A036, 0xFF] {
        #expect(capabilities.lists(code), "\(String(code, radix: 16))")
    }
    // The research found no MBR, MBR Sync or SmartResponse on this model.
    for code: UInt32 in [0xE2A002, 0xE2A003, 0xEB, 0xE2, 0xA0, 0xE2A0] {
        #expect(!capabilities.lists(code), "\(String(code, radix: 16))")
    }
    // mswhql(1), asset_eep(40) and mccs_ver(2.2) sit outside vcp(…).
    #expect(!capabilities.lists(0x40) && !capabilities.lists(0x22))
    #expect(capabilities.codes.count == 85)
}

@Test func parsesTheSimulatedAndOLEDStrings() throws {
    let simulated = try #require(Capabilities(parsing: SimulatedMonitor.capabilityString))
    #expect(simulated.codes[0xE2] == [0xA0])
    #expect(simulated.codes[0x8D] == [0x01, 0x02])
    let oled = try #require(Capabilities(parsing: SimulatedMonitor.capabilitiesOLED))
    #expect(oled.codes[0xE2A036] == [0x01])
    #expect(oled.codes[0xE2A01B] == [0x00, 0x02, 0x04])
    #expect(!oled.lists(0x72) && !oled.lists(0x54) && oled.lists(0xE2A050))
}

@Test func capabilitiesEdgeCases() {
    // Lower case, no spaces between codes, a code listed twice, four-digit values.
    let packed = Capabilities(parsing: "(model(x)vcp(1012(01 02)62 10(02 03) 60(0F0F 1111))mccs_ver(2.2))")
    #expect(packed?.codes == [0x10: [0x02, 0x03], 0x12: [0x01, 0x02], 0x62: [], 0x60: [0x0F0F, 0x1111]])
    #expect(Capabilities(parsing: "(prot(monitor)VCP(10 e2a019(00 07)))")?.codes == [0x10: [], 0xE2A019: [0, 7]])
    #expect(Capabilities(parsing: "(mccs_vcp(10)vcp(12))")?.codes == [0x12: []])
    for broken in ["", "(model(34M2C5601QA))", "(vcp(10 12", "(vcp(10(01 02 )", "(vcp(101))", "(vcp())", "(vcp((01)))"] {
        #expect(Capabilities(parsing: broken) == nil, "\(broken)")
    }
}

@Test func neverWriteListRefusesBeforeAnyByteIsSent() throws {
    for code in NeverWriteList.codes {
        let monitor = SimulatedMonitor()
        let connected = try ConnectedMonitor(over: monitor)
        let frame =
            code > 0xFF
            ? DDC.adjustment(code: UInt8(code & 0xFF), extended: true, to: 1)
            : DDC.adjustment(code: UInt8(code), extended: false, to: 1)
        #expect(NeverWriteList.setCode(frame) == code)
        #expect(throws: MonitorError.unsupported) { try connected.send(frame, settle: .milliseconds(100)) }
        #expect(!connected.sendAttempted)
        #expect(monitor.sets.isEmpty, "\(String(code, radix: 16)) reached the wire")
    }
    let monitor = SimulatedMonitor()
    let connected = try ConnectedMonitor(over: monitor)
    #expect(throws: MonitorError.unsupported) { try connected.send([0x83, 0x03, 0x10, 0x00, 0x00], settle: .zero) }
    #expect(monitor.sets.isEmpty && !connected.sendAttempted)
}

@Test func neverWriteListCoversOLEDCareAndLetsEveryAppChangeThrough() {
    for code: UInt32 in [0xE2A034, 0xE2A035, 0xE2A036, 0xE2A037, 0xE2A061, 0x60, 0x04, 0xD6, 0xE2A015] {
        #expect(NeverWriteList.codes.contains(code))
    }
    let changes: [DetailChange] = [
        .mute(true), .sharpness(6), .indicator(0), .resolutionNotice(true), .response(3), .transparency(2),
        .timeout(4), .smartContrast(true), .sRGB(true), .temperature(4), .crosshair(1), .shadowBoost(3),
    ]
    var frames = changes.map { DDC.adjustment($0.item, to: 1) }
    frames += Level.allCases.compactMap { try? DDC.adjustment($0, to: 50) }
    frames += Item.sdrProfiles.keys.compactMap { try? DDC.profile($0) }
    frames += AmbiglowItem.allCases.map { $0.setFrame(1) }
    frames += [DDC.Brightness.dip.packet, DDC.Brightness.original.packet]
    for frame in frames {
        #expect(!NeverWriteList.blocks(frame), "\(hex(frame))")
    }
    #expect(!NeverWriteList.blocks(DDC.query(code: 0x36, extended: true)))
    #expect(!NeverWriteList.blocks(DDC.capabilities(offset: 0)))
}
