import Testing
@testable import EvniaKit

private func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

private func reply(_ value: UInt8, max: UInt8) -> [UInt8] {
    let bytes: [UInt8] = [0x6E, 0x88, 2, 0, 0xE2, 0, 0, max, 0, value]
    return bytes + [bytes.reduce(0x50, ^)]
}

private func marker(_ probe: LightingChange.Probe, mode: AmbiglowMode) -> [UInt8] {
    let bytes: [UInt8] = switch probe {
    case .brightness: [0x6E, 0x88, 2, 0, 0x10, 0, 0, 100, 0, 100]
    case .volume: [0x6E, 0x88, 2, 0, 0x62, 0, 0, 100, 0, 50]
    case .mode: [0x6E, 0x88, 2, 0, 0xE2, 0, 0, 5, 0, mode.rawValue]
    }
    return bytes + [bytes.reduce(0x50, ^)]
}

private func snapshot(_ mode: AmbiglowMode, color: AmbiglowColor = .blue, brightness: AmbiglowBrightness = .brightest,
                      speed: AmbiglowSpeed = .low) -> AmbiglowSnapshot {
    AmbiglowSnapshot(mode: mode,
                     color: AmbiglowItem.color.isAvailable(in: mode) ? color : nil,
                     brightness: AmbiglowItem.brightness.isAvailable(in: mode) ? brightness : nil,
                     speed: AmbiglowItem.speed.isAvailable(in: mode) ? speed : nil)
}

private func readTranscript(_ state: AmbiglowSnapshot) throws -> [String] {
    var log: [String] = []
    let result = try AmbiglowSnapshot.checked { item in
        log.append("get \(hex(item.getFrame))")
        return switch item {
        case .mode: reply(state.mode.rawValue, max: 5)
        case .color: reply(state.color!.rawValue, max: 13)
        case .brightness: reply(state.brightness!.rawValue, max: 2)
        case .speed: reply(state.speed!.rawValue, max: 2)
        }
    }
    #expect(result == state)
    return log
}

private func changeTranscript(_ change: LightingChange, from before: AmbiglowSnapshot,
                              to after: AmbiglowSnapshot) throws -> [String] {
    var log: [String] = []
    var sent = false
    let result = try change.perform(baseline: before, read: {
        log.append("read")
        return sent ? after : before
    }, validate: {
        log.append("validate")
    }, probe: { probe in
        log.append("marker \(probe)")
        return marker(probe, mode: (sent ? after : before).mode)
    }, send: { frame in
        log.append("set \(hex(frame))")
        sent = true
    })
    #expect(result == after)
    return log
}

private let mode = "get 84 01 E2 A0 19 E1"
private let color = "get 84 01 E2 A0 1A E2"
private let brightness = "get 84 01 E2 A0 1C E4"
private let speed = "get 84 01 E2 A0 1D E5"

@Test(arguments: AmbiglowMode.allCases)
func ambiglowReadWire(effect: AmbiglowMode) throws {
    let expected: [String] = switch effect {
    case .off: [mode, mode]
    case .followVideo: [mode, brightness, mode, brightness]
    case .staticMode: [mode, brightness, color, mode, color, brightness]
    case .colorShift, .colorWave, .colorBreathing, .starryNight:
        [mode, brightness, color, speed, color, brightness, mode, speed]
    }
    #expect(try readTranscript(snapshot(effect)) == expected)
}

@Test func ambiglowChangeWire() throws {
    let starry = snapshot(.starryNight)
    let parameter = { (frame: String) in ["read", "validate", "set " + frame, "read", "validate"] }
    #expect(try changeTranscript(.color(.azure), from: starry, to: snapshot(.starryNight, color: .azure))
            == parameter("86 03 E2 A0 1A 00 07 E5"))
    #expect(try changeTranscript(.brightness(.bright), from: starry, to: snapshot(.starryNight, brightness: .bright))
            == parameter("86 03 E2 A0 1C 00 00 E4"))
    #expect(try changeTranscript(.speed(.high), from: starry, to: snapshot(.starryNight, speed: .high))
            == parameter("86 03 E2 A0 1D 00 02 E7"))
    #expect(try changeTranscript(.effect(.staticMode), from: starry, to: snapshot(.staticMode)) == [
        "read",
        "marker brightness", "marker mode", "marker volume", "marker mode", "marker brightness",
        "validate",
        "set 86 03 E2 A0 19 00 07 E6",
        "marker volume", "marker mode", "marker brightness", "marker mode", "marker volume",
        "read", "validate",
    ])
    #expect(try changeTranscript(.color(.blue), from: starry, to: starry) == ["read", "validate"])
}
