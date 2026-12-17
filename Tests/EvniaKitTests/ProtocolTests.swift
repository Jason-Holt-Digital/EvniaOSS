import Testing

@testable import EvniaKit

@Test func outboundFrames() {
    #expect(DDC.query(.brightness) == [0x82, 1, 0x10, 0xAC])
    #expect(DDC.query(.contrast) == [0x82, 1, 0x12, 0xAE])
    #expect(DDC.query(.volume) == [0x82, 1, 0x62, 0xDE])
    #expect(DDC.query(.input) == [0x82, 1, 0x60, 0xDC])
    #expect(DDC.Brightness.dip.packet == [0x84, 3, 0x10, 0, 95, 0xF7])
    #expect(DDC.Brightness.original.packet == [0x84, 3, 0x10, 0, 100, 0xCC])
}

@Test func packedInput() throws {
    let bytes: [UInt8] = [0x6E, 0x88, 2, 0, 0x60, 0, 0x2F, 0x12, 0x22, 0x15, 0xDE]
    let input = try DDC.decode(bytes, for: .input)
    #expect(input.current == 8725)
    #expect(input.maximum == 0x2F12)
    #expect(input.reply == bytes)
    #expect(throws: MonitorError.invalidReply) { try DDC.decode(bytes, for: .contrast) }
}

private let original: [UInt8] = [0x6E, 0x88, 2, 0, 0x10, 0, 0, 100, 0, 100, 0xA4]

@Test(arguments: [0, 1, 2, 3, 4, 5, 10])
func rejectsMalformedReplies(index: Int) {
    var bytes = original
    bytes[index] ^= 0x40
    if index != 10 { bytes[10] ^= 0x40 }
    #expect(throws: MonitorError.invalidReply) { try DDC.decode(bytes, for: .brightness) }
}

@Test func rejectsWrongSizeAndUnsupported() {
    for bytes in [[], Array(original.dropLast()), original + [0]] {
        #expect(throws: MonitorError.invalidReply) { try DDC.decode(bytes, for: .brightness) }
    }
    var unsupported = original
    unsupported[3] = 1
    unsupported[10] ^= 1
    #expect(throws: MonitorError.unsupported) { try DDC.decode(unsupported, for: .brightness) }
}

@Test func uniqueDisplayRequired() throws {
    let target = Display(
        name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C,
        product: 0xC461, edid: "simulated", port: 1)
    let other = Display(
        name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C,
        product: 0xC462, edid: "simulated", port: 2)
    let wrong = Display(
        name: "Other", manufacturer: "PHL", vendor: 0x410C,
        product: 0xC461, edid: "simulated", port: 3)
    #expect(try Display.unique([other, target]) == target)
    // Another product code is not the Confirmed model, so the app treats it as an Unconfirmed model.
    #expect(try Display.unique([other]) == other && !other.isMonitorModel)
    #expect(throws: MonitorError.targetMissing) { try Display.unique([wrong]) }
    #expect(throws: MonitorError.ambiguousTarget) { try Display.unique([target, target]) }
    #expect(throws: MonitorError.ambiguousTarget) { try Display.unique([target, wrong]) }
}

@Test func findsOneEvniaAndPrefersTheConfirmedModel() throws {
    func display(_ name: String, _ product: Int, manufacturer: String = "PHL", vendor: Int = 0x410C, port: Int = 2) -> Display {
        Display(name: name, manufacturer: manufacturer, vendor: vendor, product: product, edid: name, port: port)
    }
    let confirmed = display("34M2C5601QA", 0xC461, port: 1)
    let oled42 = display("PHL 42M2N8900", 0xC29E)
    let oled49 = display("PHL 49M2C8900", 0xC320, port: 3)
    let brilliance = display("PHL 346B1C", 0xC1A6, port: 4)
    let momentum = display("PHL 27M1N5500", 0xC2B0, port: 5)
    let dell = display("U2723QE", 0x4247, manufacturer: "DEL", vendor: 0x10AC, port: 6)

    #expect(try Display.unique([dell, oled42, brilliance]) == oled42)
    #expect(try Display.unique([oled42, confirmed, oled49]) == confirmed)
    #expect(throws: MonitorError.ambiguousTarget) { try Display.unique([oled42, oled49]) }
    // A Philips display that isn't an Evnia, a Momentum-era name and other brands are never the Monitor.
    #expect(throws: MonitorError.targetMissing) { try Display.unique([brilliance, momentum, dell]) }
    #expect(throws: MonitorError.targetMissing) { try Display.unique([display("PHL 42M2N8900", 0xC29E, port: 0).withoutPort]) }
}

extension Display {
    fileprivate var withoutPort: Display {
        Display(name: name, manufacturer: manufacturer, vendor: vendor, product: product, edid: edid, port: nil)
    }
}
