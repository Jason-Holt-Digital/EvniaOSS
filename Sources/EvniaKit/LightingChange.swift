package enum LightingChange: Sendable {
    case effect(AmbiglowMode), brightness(AmbiglowBrightness), color(AmbiglowColor), speed(AmbiglowSpeed)

    package static let effects = AmbiglowMode.allCases.filter { $0 != .off }

    private var parameter: (item: AmbiglowItem, value: UInt8) {
        switch self {
        case .effect(let mode): (.mode, mode.rawValue)
        case .brightness(let level): (.brightness, level.rawValue)
        case .color(let color): (.color, color.rawValue)
        case .speed(let speed): (.speed, speed.rawValue)
        }
    }

    package func allowed(on baseline: AmbiglowSnapshot) -> Bool {
        guard parameter.item.isAvailable(in: baseline.mode) else { return false }
        switch self {
        case .effect: return true
        case .brightness: return baseline.brightness != nil
        case .color: return baseline.color != nil
        case .speed: return baseline.speed != nil
        }
    }

    private func matches(_ actual: AmbiglowSnapshot, baseline: AmbiglowSnapshot) -> Bool {
        guard parameter.item == .mode || actual.mode == baseline.mode else { return false }
        switch self {
        case .effect(let mode): return actual.mode == mode
        case .brightness(let value):
            return actual.brightness == value && actual.color == baseline.color && actual.speed == baseline.speed
        case .color(let value):
            return actual.color == value && actual.brightness == baseline.brightness && actual.speed == baseline.speed
        case .speed(let value):
            return actual.speed == value && actual.color == baseline.color && actual.brightness == baseline.brightness
        }
    }

    enum Probe { case brightness, mode, volume }

    private func verifyMode(_ mode: AmbiglowMode, after: Bool,
                            probe: (Probe) throws -> [UInt8]) throws {
        // Alternating echoed VCPs make one- and two-reply lags visible across identical mode reads.
        let order: [Probe] = after ? [.volume, .mode, .brightness, .mode, .volume]
                                  : [.brightness, .mode, .volume, .mode, .brightness]
        for item in order {
            try Task.checkCancellation()
            let reply = try probe(item)
            switch item {
            case .mode:
                guard try AmbiglowItem.mode.current(reply) == mode.rawValue else { throw MonitorError.updateNotConfirmed }
            case .brightness, .volume:
                guard try DDC.decode(reply, for: item == .brightness ? .brightness : .volume).percent != nil
                else { throw MonitorError.invalidReply }
            }
        }
    }

    func perform(baseline: AmbiglowSnapshot, read: () throws -> AmbiglowSnapshot,
                 validate: () throws -> Void, probe: (Probe) throws -> [UInt8],
                 send: ([UInt8]) throws -> Void) throws -> AmbiglowSnapshot {
        guard allowed(on: baseline) else { throw MonitorError.unsupported }
        guard try read() == baseline else { throw MonitorError.unsafeBaseline }
        if case .effect = self { try verifyMode(baseline.mode, after: false, probe: probe) }
        try validate()
        try Task.checkCancellation()
        if matches(baseline, baseline: baseline) { return baseline }
        let frame: [UInt8] = [0x86, 0x03, 0xE2, 0xA0, parameter.item.rawValue, 0, parameter.value]
        try send(frame + [frame.reduce(0x6E ^ 0x51, ^)])
        if case .effect(let mode) = self { try verifyMode(mode, after: true, probe: probe) }
        let actual = try read()
        try validate()
        guard matches(actual, baseline: baseline) else { throw MonitorError.updateNotConfirmed }
        return actual
    }
}
