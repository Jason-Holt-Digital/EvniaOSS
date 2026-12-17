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
    let target = Display(name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C,
                         product: 0xC461, edid: "simulated", port: 1)
    let other = Display(name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C,
                        product: 0xC462, edid: "simulated", port: 2)
    let wrong = Display(name: "Other", manufacturer: "PHL", vendor: 0x410C,
                        product: 0xC461, edid: "simulated", port: 3)
    #expect(try Display.unique([other, target]) == target)
    #expect(throws: MonitorError.targetMissing) { try Display.unique([other]) }
    #expect(throws: MonitorError.targetMissing) { try Display.unique([wrong]) }
    #expect(throws: MonitorError.ambiguousTarget) { try Display.unique([target, target]) }
    #expect(throws: MonitorError.ambiguousTarget) { try Display.unique([target, wrong]) }
}
