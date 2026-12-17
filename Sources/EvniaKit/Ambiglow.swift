public enum AmbiglowMode: UInt8, CaseIterable, Sendable {
    case off = 0, followVideo = 1, colorShift = 3, colorWave = 4
    case colorBreathing = 5, starryNight = 6, staticMode = 7
}

public enum AmbiglowColor: UInt8, CaseIterable, Sendable {
    case rainbow = 0, white, red, rose, magenta, violet, blue, azure, cyan, aqua, green, pear, yellow, orange
}

public enum AmbiglowBrightness: UInt8, CaseIterable, Sendable {
    case bright = 0, brighter, brightest
}

public enum AmbiglowSpeed: UInt8, CaseIterable, Sendable {
    case low = 0, normal, high
}

public enum AmbiglowItem: UInt8, Sendable {
    case mode = 0x19, color = 0x1A, brightness = 0x1C, speed = 0x1D

    // IOAVService supplies the address and host bytes outside the buffer.
    public var getFrame: [UInt8] {
        let bytes: [UInt8] = [0x84, 0x01, 0xE2, 0xA0, rawValue]
        return bytes + [bytes.reduce(0x6E ^ 0x51, ^)]
    }

    public func isAvailable(in mode: AmbiglowMode) -> Bool {
        switch mode {
        case .off: self == .mode
        case .followVideo: self == .mode || self == .brightness
        case .staticMode: self != .speed
        case .colorShift, .colorWave, .colorBreathing, .starryNight: true
        }
    }

    // PHLC461 V100 reply signatures, not bounds: mode 6 reports a maximum of 5.
    fileprivate var reportedMaximum: UInt8 {
        switch self {
        case .mode: 5
        case .color: 13
        case .brightness, .speed: 2
        }
    }

    func current(_ bytes: [UInt8]) throws -> UInt8 {
        guard bytes.count == 11,
              bytes.starts(with: [0x6E, 0x88, 0x02, 0, 0xE2, 0, 0, reportedMaximum, 0]),
              bytes.reduce(0x50, ^) == 0
        else { throw AmbiglowSnapshot.Failure.invalid(self) }
        return bytes[9]
    }
}

public struct AmbiglowSnapshot: Equatable, Sendable {
    public let mode: AmbiglowMode
    public let color: AmbiglowColor?
    public let brightness: AmbiglowBrightness?
    public let speed: AmbiglowSpeed?

    #if DEBUG
    init(mode: AmbiglowMode, color: AmbiglowColor?, brightness: AmbiglowBrightness?, speed: AmbiglowSpeed?) {
        self.mode = mode
        self.color = color
        self.brightness = brightness
        self.speed = speed
    }
    #endif

    public enum Failure: Error, Equatable {
        case incomplete, invalid(AmbiglowItem), unstable(AmbiglowItem), unknownValue
    }

    // Bright and Low can both reply 0/2. Keep those responses apart, even between passes.
    public static let readOrder: [AmbiglowItem] = [
        .mode, .brightness, .color, .speed, .color, .brightness, .mode, .speed,
    ]

    static func order(first: [UInt8]) throws -> [AmbiglowItem] {
        guard let mode = try AmbiglowMode(rawValue: AmbiglowItem.mode.current(first))
        else { throw Failure.unknownValue }
        switch mode {
        case .off: return [.mode, .mode]
        case .staticMode: return [.mode, .brightness, .color, .mode, .color, .brightness]
        case .followVideo: return [.mode, .brightness, .mode, .brightness]
        default: return readOrder
        }
    }

    static func checked(read: (AmbiglowItem) throws -> [UInt8]) throws -> Self {
        let first = try read(.mode)
        var replies = [first]
        for item in try order(first: first).dropFirst() {
            let reply = try read(item)
            let current = try item.current(reply)
            if item == .mode && current != first[9] { throw Failure.unstable(.mode) }
            replies.append(reply)
        }
        return try Self(replies: replies)
    }

    public init(replies: [[UInt8]]) throws {
        guard let first = replies.first else { throw Failure.incomplete }
        let order = try Self.order(first: first)
        guard replies.count == order.count else { throw Failure.incomplete }
        var values: [AmbiglowItem: UInt8] = [:]
        for (item, bytes) in zip(order, replies) {
            let current = try item.current(bytes)
            if let first = values.updateValue(current, forKey: item), first != current {
                throw Failure.unstable(item)
            }
        }
        guard let mode = values[.mode].flatMap(AmbiglowMode.init) else { throw Failure.unknownValue }
        self.mode = mode
        color = values[.color].flatMap(AmbiglowColor.init)
        brightness = values[.brightness].flatMap(AmbiglowBrightness.init)
        speed = values[.speed].flatMap(AmbiglowSpeed.init)
        guard (color != nil) == AmbiglowItem.color.isAvailable(in: mode),
              (brightness != nil) == AmbiglowItem.brightness.isAvailable(in: mode),
              (speed != nil) == AmbiglowItem.speed.isAvailable(in: mode)
        else { throw Failure.unknownValue }
    }
}
