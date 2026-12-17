public enum Feature: UInt8, CaseIterable, Sendable {
    case brightness = 0x10
    case contrast = 0x12
    case volume = 0x62
    case input = 0x60
}

public struct Reading: Sendable, Equatable {
    public let current: UInt16
    public let maximum: UInt16
    public let reply: [UInt8]
}

public enum MonitorError: Error, Equatable {
    case targetMissing, ambiguousTarget, connectionChanged, serviceUnavailable
    case transport(Int32)
    case invalidReply, unsupported
    case unsafeBaseline, dimNotConfirmed, restoreUnconfirmed
    case outOfRange, updateNotConfirmed, busy

    /// The Target went away or turned out to be a different one.
    var disconnects: Bool {
        [.connectionChanged, .ambiguousTarget, .targetMissing, .serviceUnavailable].contains(self)
    }
}

enum DDC {
    // IOAVService supplies the address and host bytes outside the buffer, so they only seed the checksum.
    private static func packet(_ payload: [UInt8]) -> [UInt8] {
        let bytes = [0x80 | UInt8(payload.count)] + payload
        return bytes + [bytes.reduce(0x6E ^ 0x51, ^)]
    }

    static func checksumMatches(_ reply: [UInt8]) -> Bool {
        reply.reduce(0x50, ^) == 0
    }

    static func query(_ feature: Feature) -> [UInt8] {
        packet([0x01, feature.rawValue])
    }

    static func query(code: UInt8, extended: Bool) -> [UInt8] {
        packet(extended ? [0x01, 0xE2, 0xA0, code] : [0x01, code])
    }

    static func query(detail item: Item) -> [UInt8] {
        query(code: item.code, extended: item.extended)
    }

    static func adjustment(_ item: Item, to value: UInt8) -> [UInt8] {
        adjustment(code: item.code, extended: item.extended, to: value)
    }

    static func adjustment(code: UInt8, extended: Bool, to value: UInt8) -> [UInt8] {
        // The high byte of 8D controls screen blanking and must remain zero.
        packet(extended ? [0x03, 0xE2, 0xA0, code, 0, value] : [0x03, code, 0, value])
    }

    static func adjustment(_ level: Level, to value: Int) throws -> [UInt8] {
        guard (0...100).contains(value) else { throw MonitorError.outOfRange }
        return packet([0x03, level.feature.rawValue, 0, UInt8(value)])
    }

    static func profile(_ value: Int) throws -> [UInt8] {
        guard Item.sdrProfiles[value] != nil else { throw MonitorError.unsupported }
        return packet([0x03, Item.profile.code, 0, UInt8(value)])
    }

    enum Brightness: UInt8 {
        case dip = 95
        case original = 100

        var packet: [UInt8] {
            DDC.packet([0x03, Feature.brightness.rawValue, 0, rawValue])
        }
    }

    /// A Capabilities Request for the fragment that starts at `offset`. It reads; it changes nothing.
    static func capabilities(offset: UInt16) -> [UInt8] {
        packet([0xF3, UInt8(offset >> 8), UInt8(offset & 0xFF)])
    }

    /// The data in one Capabilities Reply; empty at the end of the string.
    static func capabilityFragment(_ bytes: [UInt8], offset: UInt16) throws(MonitorError) -> [UInt8] {
        guard bytes.count >= 6, bytes[0] == 0x6E, bytes[1] & 0x80 != 0 else { throw .invalidReply }
        let end = Int(bytes[1] & 0x7F) + 2
        guard end >= 5, end < bytes.count, bytes[2] == 0xE3,
            UInt16(bytes[3]) << 8 | UInt16(bytes[4]) == offset,
            checksumMatches(Array(bytes[...end]))
        else { throw .invalidReply }
        return Array(bytes[5..<end])
    }

    static func decode(_ bytes: [UInt8], for feature: Feature) throws(MonitorError) -> Reading {
        try decode(bytes, echo: feature.rawValue)
    }

    static func decode(_ bytes: [UInt8], echo: UInt8) throws(MonitorError) -> Reading {
        guard bytes.count == 11, bytes[0] == 0x6E, bytes[1] == 0x88,
            bytes[2] == 0x02, bytes[4] == echo,
            bytes[5] <= 1, checksumMatches(bytes)
        else { throw .invalidReply }
        if bytes[3] == 1 { throw .unsupported }
        guard bytes[3] == 0 else { throw .invalidReply }
        return Reading(
            current: UInt16(bytes[8]) << 8 | UInt16(bytes[9]),
            maximum: UInt16(bytes[6]) << 8 | UInt16(bytes[7]),
            reply: bytes
        )
    }
}
