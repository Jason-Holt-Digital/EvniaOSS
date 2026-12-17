import CoreGraphics

package enum Level: CaseIterable, Sendable {
    case brightness, contrast, volume

    var feature: Feature {
        switch self {
        case .brightness: .brightness
        case .contrast: .contrast
        case .volume: .volume
        }
    }

    func apply(_ edit: Edit, on monitor: ConnectedMonitor) throws -> Int {
        let before = try monitor.read(feature)
        guard let current = before.percent else { throw MonitorError.invalidReply }
        let value = edit.applying(to: current)
        guard (0...100).contains(value) else { throw MonitorError.outOfRange }
        try monitor.validate()
        try Task.checkCancellation()
        guard value != current else { return current }
        try monitor.set(self, to: value)
        let after = try monitor.read(feature)
        try monitor.validate()
        guard after.percent == value else { throw MonitorError.updateNotConfirmed }
        return value
    }
}

extension Reading {
    var percent: Int? {
        guard maximum == 100, current <= maximum, reply[5] == 0 else { return nil }
        return Int(current)
    }
}

package enum Edit: Equatable, Sendable {
    case absolute(Int), delta(Int)

    package func applying(to current: Int) -> Int {
        switch self {
        case .absolute(let value): value
        case .delta(let step): min(100, max(0, current + min(100, max(-100, step))))
        }
    }
}

package struct PanelSnapshot: Sendable {
    let target: Target?
    package let displayID: CGDirectDisplayID
    package var levels: [Level: Int]
    package let input: UInt16?
    package var profile: Int?
    /// Levels that are not editable; a Level missing here is editable.
    package var levelAvailability: [Level: Availability] = [:]

    package func availability(_ level: Level) -> Availability {
        levelAvailability[level] ?? .editable
    }

    init(target: Target, measurements: [Measurement]) {
        self.target = target
        displayID = target.displayID
        let readings = Dictionary(uniqueKeysWithValues: measurements.map { ($0.feature, try? $0.value.get()) })
            .compactMapValues { $0 }
        input = readings[.input]?.current
        levels = [:]
        for level in Level.allCases { levels[level] = readings[level.feature]?.percent }
    }

    package init(simulatedID: CGDirectDisplayID, levels: [Level: Int], input: UInt16?) {
        target = nil
        displayID = simulatedID
        self.levels = levels
        self.input = input
    }
}

package protocol PanelDevice: Sendable {
    var supportsLightingEdits: Bool { get }
    func poll() async throws -> PanelSnapshot
    func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot
    func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) async throws -> Int
    func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts
    func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading
    func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot,
                 on snapshot: PanelSnapshot) async throws -> AmbiglowSnapshot
}

extension PanelDevice {
    package var supportsLightingEdits: Bool { false }

    package func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        throw MonitorError.unsupported
    }

    package func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot,
                         on snapshot: PanelSnapshot) async throws -> AmbiglowSnapshot {
        throw MonitorError.unsupported
    }

    package func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        throw MonitorError.unsupported
    }

    package func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        throw MonitorError.unsupported
    }
}
