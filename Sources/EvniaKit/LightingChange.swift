package enum LightingChange: Sendable {
    case effect(AmbiglowMode)
    case brightness(AmbiglowBrightness)
    case color(AmbiglowColor)
    case speed(AmbiglowSpeed)

    package static let effects = AmbiglowMode.allCases.filter { $0 != .off }

    private var parameter: (item: AmbiglowItem, value: UInt8) {
        switch self {
        case .effect(let mode): (.mode, mode.rawValue)
        case .brightness(let level): (.brightness, level.rawValue)
        case .color(let color): (.color, color.rawValue)
        case .speed(let speed): (.speed, speed.rawValue)
        }
    }

    var setFrame: [UInt8] { parameter.item.setFrame(parameter.value) }

    package func allowed(on baseline: AmbiglowSnapshot) -> Bool {
        guard parameter.item.isAvailable(in: baseline.mode) else { return false }
        switch self {
        case .effect: return true
        case .brightness: return baseline.brightness != nil
        case .color: return baseline.color != nil
        case .speed: return baseline.speed != nil
        }
    }

    func matches(_ actual: AmbiglowSnapshot, baseline: AmbiglowSnapshot) -> Bool {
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
}
