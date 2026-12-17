import CDisplay
import Foundation

public struct Measurement: Sendable {
    public let feature: Feature
    public let value: Result<Reading, MonitorError>
}

/// The one monitor-access actor: every monitor operation runs on it, one at a time.
public actor Evnia {
    public static let shared = Evnia(transport: IOKitTransport())

    private let transport: any DDCTransport

    private init(transport: any DDCTransport) {
        self.transport = transport
    }

    #if DEBUG
    init(simulating monitor: SimulatedMonitor) {
        self.init(transport: monitor)
    }
    #endif

    private func connect() throws -> ConnectedMonitor {
        try ConnectedMonitor(over: transport)
    }

    public func snapshot() throws -> [Measurement] {
        try snapshot(on: connect())
    }

    func snapshot(on display: some Connection) throws -> [Measurement] {
        let values = Feature.allCases.map { feature in
            Measurement(feature: feature, value: Result { () throws(MonitorError) in
                try display.read(feature)
            })
        }
        try display.validate()
        return values
    }

    package func verifyBrightness() throws -> BrightnessCheck {
        let display = try connect()
        for item in try snapshot(on: display) {
            let reading = try item.value.get()
            if item.feature == .brightness && reading.current != DDC.Brightness.original.rawValue {
                throw MonitorError.unsafeBaseline
            }
        }
        return try BrightnessCheck.run(on: display) { Task.isCancelled || interrupted() }
    }
}

package struct ProbeReply: Sendable {
    package let label: String
    package let bytes: [UInt8]?
    package let error: MonitorError?
}

extension Evnia {
    // Get-only codes whose meaning is unknown on this unit. Nothing outside these lists is sent.
    package static let standardProbes: [UInt8] = [0x72, 0xC9, 0xDF, 0xAC, 0xAE, 0xC0]
    package static let extendedProbes: [UInt8] = [0x1B, 0x1E]

    /// Read-only. Each Get sits between two different standard reads so a lagged reply shows up
    /// as a wrong echo; extended codes are read twice because their replies don't echo the item.
    package func probe() throws -> [ProbeReply] {
        let display = try connect()
        var replies: [ProbeReply] = []
        func record(_ label: String, _ work: () throws(MonitorError) -> [UInt8]) {
            do { replies.append(ProbeReply(label: label, bytes: try work(), error: nil)) }
            catch { replies.append(ProbeReply(label: label, bytes: nil, error: error)) }
        }
        func anchor(_ feature: Feature) { record("anchor \(feature)") { () throws(MonitorError) in try display.read(feature).reply } }
        for code in Self.standardProbes {
            anchor(.brightness)
            record(String(format: "VCP %02X", code)) { () throws(MonitorError) in try display.rawGet(code, extended: false) }
            anchor(.volume)
        }
        for code in Self.extendedProbes {
            for pass in 1...2 {
                anchor(pass == 1 ? .brightness : .volume)
                record(String(format: "E2A0%02X pass %d", code, pass)) { () throws(MonitorError) in try display.rawGet(code, extended: true) }
            }
            anchor(.contrast)
        }
        try display.validate()
        return replies
    }
}

extension Evnia: PanelDevice {
    package nonisolated var supportsLightingEdits: Bool { true }

    package func poll() throws -> PanelSnapshot {
        try poll(on: connect())
    }

    private func poll(on display: ConnectedMonitor) throws -> PanelSnapshot {
        let values = try snapshot(on: display)
        let modes = try? Readouts.checked([.profile, .mbr, .mbrSync], read: display.detail)
        try display.validate()
        var result = PanelSnapshot(target: display.target, measurements: values)
        result.profile = modes?[.profile]
        result.restrictions = (modes ?? Readouts(values: [:], lighting: nil)).restrictions
        return result
    }

    package func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        let display = try connect()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        try ProfileChange(requested: requested).perform(from: snapshot.profile,
            read: { try display.detail(.profile) }, validate: display.validate, send: display.sendProfile)
        // A preset can change slider values and locks. Never reapply the previous levels.
        let fresh = try poll(on: display)
        guard fresh.profile == requested else { throw MonitorError.updateNotConfirmed }
        return fresh
    }

    package func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) throws -> Int {
        let display = try connect()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        if level != .volume {
            let checks: [Item] = level == .brightness ? [.mbr, .mbrSync, .profile] : [.profile]
            let modes = try Readouts.checked(checks, read: display.detail)
            guard modes[.profile] == snapshot.profile, modes.restrictions[level] == nil
            else { throw MonitorError.unsafeBaseline }
        }
        let value = try level.apply(edit, on: display)
        if level == .volume {
            let mute = try display.detail(.mute)
            guard Item.mute.accepts(mute) else { throw MonitorError.invalidReply }
        }
        return value
    }

    package func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        let display = try connect()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        let values: Readouts
        switch page {
        case .lighting: values = try Readouts(values: [:], lighting: display.lighting())
        default: values = try Readouts.checked(page.items, read: display.detail)
        }
        try display.validate()
        return values
    }

    package func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        let display = try connect()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        return try display.apply(change, baseline: baseline)
    }

    package func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot,
                         on snapshot: PanelSnapshot) async throws -> AmbiglowSnapshot {
        guard supportsLightingEdits else { throw MonitorError.unsupported }
        let display = try connect()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        return try display.setRear(change, baseline: baseline)
    }
}

package struct BrightnessCheck: Sendable {
    package let before: Reading
    package let dimmed: Reading
    package let restored: Reading
    package let confirmed: Reading
    package let restoreAttempts: Int

    static func run(on display: some Connection, cancelled: () -> Bool) throws -> Self {
        let before = try display.read(.brightness)
        guard before.current == DDC.Brightness.original.rawValue, before.maximum == 100,
              before.reply[5] == 0, try display.read(.brightness) == before
        else { throw MonitorError.unsafeBaseline }
        try display.validate()
        if cancelled() { throw CancellationError() }

        // Even a failed send may have reached the panel. Never retry the dip or
        // propagate its error or cancellation until the original is confirmed.
        let attempt = Result {
            try display.brightness(.dip)
            if cancelled() { throw CancellationError() }
            let dimmed = try display.read(.brightness)
            guard dimmed.current == DDC.Brightness.dip.rawValue, dimmed.maximum == before.maximum
            else { throw MonitorError.dimNotConfirmed }
            return dimmed
        }
        let (restored, confirmed, attempts) = try restore(before, on: display)
        let dimmed = try attempt.get()
        if cancelled() { throw CancellationError() }
        return Self(before: before, dimmed: dimmed, restored: restored, confirmed: confirmed,
                    restoreAttempts: attempts)
    }

    private static func restore(_ before: Reading, on display: some Connection) throws -> (Reading, Reading, Int) {
        for attempt in 1...2 {
            do {
                try display.validate()
                // A failed acknowledgement is inconclusive; trust only fresh readbacks.
                try? display.brightness(.original)
                let restored = try display.read(.brightness)
                guard restored == before else { continue }
                try display.validate()
                let confirmed = try display.read(.brightness)
                guard confirmed == before else { continue }
                try display.validate()
                return (restored, confirmed, attempt)
            } catch {
                continue
            }
        }
        throw MonitorError.restoreUnconfirmed
    }
}
