import Foundation
import OSLog

private let lightLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "EvniaKit", category: "ambiglow")

public enum AmbiglowMode: UInt8, CaseIterable, Sendable {
    case off = 0
    case followVideo = 1
    case colorShift = 3
    case colorWave = 4
    case colorBreathing = 5
    case starryNight = 6
    case staticMode = 7
}

public enum AmbiglowColor: UInt8, CaseIterable, Sendable {
    case rainbow = 0
    case white, red, rose, magenta, violet, blue, azure, cyan, aqua, green, pear, yellow, orange
}

public enum AmbiglowBrightness: UInt8, CaseIterable, Sendable {
    case bright = 0
    case brighter, brightest
}

public enum AmbiglowSpeed: UInt8, CaseIterable, Sendable {
    case low = 0
    case normal, high
}

public enum AmbiglowItem: UInt8, CaseIterable, Sendable {
    case mode = 0x19
    case color = 0x1A
    case brightness = 0x1C
    case speed = 0x1D

    public var getFrame: [UInt8] {
        DDC.query(code: rawValue, extended: true)
    }

    func setFrame(_ value: UInt8) -> [UInt8] {
        DDC.adjustment(code: rawValue, extended: true, to: value)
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
            DDC.checksumMatches(bytes)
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
        case incomplete
        case invalid(AmbiglowItem)
        case unstable(AmbiglowItem)
        case unknownValue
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

/// Reads and changes Ambiglow on one connected Monitor. It owns the read order, Marker reads,
/// Pre-read, Effect confirmation, Settle waits, Readback and logging, so each call is the Ambiglow
/// part of one Operation.
struct Ambiglow {
    let monitor: ConnectedMonitor

    /// One checked Ambiglow snapshot: each Effect's settings read twice, Marker reads before each
    /// Effect read, and every repeated value required to agree.
    func read() throws -> AmbiglowSnapshot {
        do {
            let snapshot = try readSnapshot()
            lightLog.info("snapshot \(String(describing: snapshot), privacy: .public)")
            return snapshot
        } catch {
            lightLog.error("read failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    /// One user-chosen Change from the Baseline the user saw. Sends at most one Set and never retries.
    func apply(_ change: LightingChange, from baseline: AmbiglowSnapshot) throws -> AmbiglowSnapshot {
        lightLog.notice("change \(String(describing: change), privacy: .public) from \(String(describing: baseline), privacy: .public)")
        do {
            let result = try perform(change, from: baseline)
            lightLog.notice("confirmed \(String(describing: result), privacy: .public)")
            return result
        } catch {
            lightLog.error("change failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    private func readSnapshot() throws -> AmbiglowSnapshot {
        // Philips extension replies don't name the Setting. A Marker read before each Effect read
        // exposes lagged replies even when two consecutive extension replies would look equal.
        var marker = Feature.brightness
        func get(_ item: AmbiglowItem) throws -> [UInt8] {
            try Task.checkCancellation()
            try monitor.validate()
            if item == .mode {
                try markerRead(marker)
                marker = .volume
            }
            let reply = try monitor.exchange(item.getFrame, wait: .extended)
            lightLog.info("read \(String(describing: item), privacy: .public): \(hex(reply), privacy: .public)")
            return reply
        }
        let first = try get(.mode)
        var replies = [first]
        for item in try AmbiglowSnapshot.order(first: first).dropFirst() {
            let reply = try get(item)
            let current = try item.current(reply)
            if item == .mode && current != first[9] { throw AmbiglowSnapshot.Failure.unstable(.mode) }
            replies.append(reply)
        }
        let snapshot = try AmbiglowSnapshot(replies: replies)
        try monitor.validate()
        return snapshot
    }

    private func perform(_ change: LightingChange, from baseline: AmbiglowSnapshot) throws -> AmbiglowSnapshot {
        guard change.allowed(on: baseline) else { throw MonitorError.unsupported }
        guard try preReadOrReadback() == baseline else { throw Refusal.staleBaseline }
        if case .effect = change { try effectConfirmation(baseline.mode, afterSet: false) }
        try monitor.validate()
        try Task.checkCancellation()
        if change.matches(baseline, baseline: baseline) { return baseline }
        let settle: Duration =
            switch change {
            case .effect: .milliseconds(1800)
            case .brightness, .color, .speed: .milliseconds(200)
            }
        lightLog.notice("send \(hex(change.setFrame), privacy: .public)")
        try monitor.send(change.setFrame, settle: settle)
        if case .effect(let effect) = change { try effectConfirmation(effect, afterSet: true) }
        let actual = try preReadOrReadback()
        try monitor.validate()
        guard change.matches(actual, baseline: baseline) else { throw MonitorError.updateNotConfirmed }
        return actual
    }

    /// The Pre-read or the Readback of a Change. A reply the snapshot rejects counts as an invalid reply,
    /// so the Change is sorted into refused or unconfirmed like any other failed read.
    private func preReadOrReadback() throws -> AmbiglowSnapshot {
        do { return try read() } catch is AmbiglowSnapshot.Failure { throw MonitorError.invalidReply }
    }

    private enum EffectConfirmationRead {
        case marker(Feature)
        case effect
    }

    private func effectConfirmation(_ effect: AmbiglowMode, afterSet: Bool) throws {
        // Alternating Marker reads make one- and two-reply lags visible across identical Effect reads.
        let steps: [EffectConfirmationRead] =
            afterSet
            ? [.marker(.volume), .effect, .marker(.brightness), .effect, .marker(.volume)]
            : [.marker(.brightness), .effect, .marker(.volume), .effect, .marker(.brightness)]
        for step in steps {
            try Task.checkCancellation()
            try monitor.validate()
            switch step {
            case .marker(let feature):
                try markerRead(feature)
            case .effect:
                let reply = try monitor.exchange(AmbiglowItem.mode.getFrame, wait: .extended)
                lightLog.info("effect: \(hex(reply), privacy: .public)")
                let current: UInt8
                do { current = try AmbiglowItem.mode.current(reply) } catch is AmbiglowSnapshot.Failure {
                    throw MonitorError.invalidReply
                }
                guard current == effect.rawValue else { throw MonitorError.updateNotConfirmed }
            }
        }
    }

    private func markerRead(_ feature: Feature) throws {
        let reading = try monitor.read(feature)
        lightLog.info("marker \(String(describing: feature), privacy: .public): \(hex(reading.reply), privacy: .public)")
        guard reading.percent != nil else { throw MonitorError.invalidReply }
    }
}
