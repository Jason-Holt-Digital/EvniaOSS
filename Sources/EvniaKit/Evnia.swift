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
    /// The last Unconfirmed model's Capabilities string, read once per Target.
    private var known: (target: Target, capabilities: Capabilities)?

    private init(transport: any DDCTransport) {
        self.transport = transport
    }

    #if DEBUG
    package init(simulating monitor: SimulatedMonitor) {
        self.init(transport: monitor)
    }
    #endif

    private func connect() throws -> ConnectedMonitor {
        try ConnectedMonitor(over: transport)
    }

    public func snapshot() throws -> [Measurement] {
        let monitor = try connect()
        return try snapshot(on: monitor, support: support(on: monitor))
    }

    private func snapshot(on monitor: ConnectedMonitor, support: ModelSupport) throws -> [Measurement] {
        let values = Feature.allCases.map { feature in
            Measurement(
                feature: feature,
                value: Result { () throws(MonitorError) in
                    guard support.reads(UInt32(feature.rawValue)) else { throw .unsupported }
                    return try monitor.read(feature)
                })
        }
        try monitor.validate()
        return values
    }

    package func verifyBrightness() throws -> BrightnessCheck {
        let monitor = try connect()
        guard monitor.target.display.isMonitorModel else { throw MonitorError.unsupported }
        for item in try snapshot(on: monitor, support: .confirmed) {
            let reading = try item.value.get()
            if item.feature == .brightness && reading.current != DDC.Brightness.original.rawValue {
                throw MonitorError.unsafeBaseline
            }
        }
        return try BrightnessCheck.run(on: monitor) { Task.isCancelled || interrupted() }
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
        let monitor = try connect()
        guard monitor.target.display.isMonitorModel else { throw MonitorError.unsupported }
        var replies: [ProbeReply] = []
        func record(_ label: String, _ work: () throws(MonitorError) -> [UInt8]) {
            do { replies.append(ProbeReply(label: label, bytes: try work(), error: nil)) } catch {
                replies.append(ProbeReply(label: label, bytes: nil, error: error))
            }
        }
        func anchor(_ feature: Feature) { record("anchor \(feature)") { () throws(MonitorError) in try monitor.read(feature).reply } }
        for code in Self.standardProbes {
            anchor(.brightness)
            record(String(format: "VCP %02X", code)) { () throws(MonitorError) in try monitor.rawGet(code, extended: false) }
            anchor(.volume)
        }
        for code in Self.extendedProbes {
            for pass in 1...2 {
                anchor(pass == 1 ? .brightness : .volume)
                record(String(format: "E2A0%02X pass %d", code, pass)) { () throws(MonitorError) in try monitor.rawGet(code, extended: true)
                }
            }
            anchor(.contrast)
        }
        try monitor.validate()
        return replies
    }
}

extension Evnia {
    /// Read-only: lists every external display, and reads Philips ones with Get and Capabilities requests only.
    package func report() throws -> DisplayReport {
        try DisplayReport.collect(over: transport)
    }
}

extension Evnia: PanelDevice {
    package nonisolated var supportsLightingEdits: Bool { true }

    package func poll() throws -> PanelSnapshot {
        try poll(on: connect())
    }

    private func poll(on monitor: ConnectedMonitor) throws -> PanelSnapshot {
        let support = try support(on: monitor)
        let values = try snapshot(on: monitor, support: support)
        let modes = try? Readouts.checked(support.shown([.profile, .mbr, .mbrSync]), read: monitor.detail)
        try monitor.validate()
        var result = PanelSnapshot(target: monitor.target, measurements: values, support: support)
        result.profile = modes?[.profile]
        // An Unconfirmed model's Locks are unknown, so its Levels are offered and the Readback decides.
        if support == .confirmed {
            result.levelAvailability = (modes ?? Readouts(values: [:], lighting: nil)).levelAvailability
        }
        return result
    }

    /// The Confirmed model needs no reads. An Unconfirmed model's Capabilities string is read on its
    /// first Refresh and kept for as long as its Target stays the same.
    private func support(on monitor: ConnectedMonitor) throws -> ModelSupport {
        guard !monitor.target.display.isMonitorModel else { return .confirmed }
        if let known, known.target == monitor.target { return .unconfirmed(known.capabilities) }
        let capabilities = try monitor.capabilities()
        known = (monitor.target, capabilities)
        return .unconfirmed(capabilities)
    }

    /// Changes other than Levels are refused on an Unconfirmed model before anything is read or sent.
    private func requireConfirmed(_ monitor: ConnectedMonitor) throws {
        guard monitor.target.display.isMonitorModel else { throw Refusal.notAllowed }
    }

    private func connect(to snapshot: PanelSnapshot) throws -> ConnectedMonitor {
        let monitor = try connect()
        guard monitor.target == snapshot.target else { throw MonitorError.connectionChanged }
        return monitor
    }

    /// Runs one Change on the Target the user saw. Its steps' errors come out as `ChangeFailure`.
    private func change<T>(on snapshot: PanelSnapshot, _ work: (ConnectedMonitor) throws -> T) throws -> T {
        let monitor: ConnectedMonitor
        do { monitor = try connect(to: snapshot) } catch { throw ChangeFailure.classify(error, sent: false) }
        do { return try work(monitor) } catch { throw ChangeFailure.classify(error, sent: monitor.sendAttempted) }
    }

    package func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        try change(on: snapshot) { monitor in
            try requireConfirmed(monitor)
            try ProfileChange(requested: requested).perform(from: snapshot.profile, on: monitor)
            // A preset can change slider values and locks. Never reapply the previous levels.
            let fresh = try poll(on: monitor)
            guard fresh.profile == requested else { throw MonitorError.updateNotConfirmed }
            return fresh
        }
    }

    package func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) throws -> Int {
        try change(on: snapshot) { monitor in
            guard monitor.target.display.isMonitorModel else {
                guard snapshot.support.reads(UInt32(level.feature.rawValue)) else { throw Refusal.notAllowed }
                return try level.apply(edit, on: monitor)
            }
            if level != .volume {
                let checks: [Item] = level == .brightness ? [.mbr, .mbrSync, .profile] : [.profile]
                let modes = try Readouts.checked(checks, read: monitor.detail)
                guard modes[.profile] == snapshot.profile else { throw Refusal.staleBaseline }
                guard modes.availability(level) == .editable else { throw Refusal.notAllowed }
            }
            let value = try level.apply(edit, on: monitor)
            if level == .volume {
                let mute = try monitor.detail(.mute)
                guard Item.mute.accepts(mute) else { throw MonitorError.invalidReply }
            }
            return value
        }
    }

    package func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        let monitor = try connect(to: snapshot)
        let support = snapshot.support
        let values: Readouts
        switch page {
        case .lighting:
            guard AmbiglowItem.allCases.allSatisfy({ support.reads(0xE2A000 | UInt32($0.rawValue)) }) else {
                throw MonitorError.unsupported
            }
            values = try Readouts(values: [:], lighting: Ambiglow(monitor: monitor).read(), viewOnly: support != .confirmed)
        default:
            values = try Readouts.checked(support.shown(page.items), read: monitor.detail, viewOnly: support != .confirmed)
        }
        try monitor.validate()
        return values
    }

    package func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        try self.change(on: snapshot) { monitor in
            try requireConfirmed(monitor)
            return try change.perform(baseline: baseline, on: monitor)
        }
    }

    package func setRear(
        _ change: LightingChange, baseline: AmbiglowSnapshot,
        on snapshot: PanelSnapshot
    ) async throws -> AmbiglowSnapshot {
        try self.change(on: snapshot) { monitor in
            try requireConfirmed(monitor)
            return try Ambiglow(monitor: monitor).apply(change, from: baseline)
        }
    }
}

package struct BrightnessCheck: Sendable {
    package let before: Reading
    package let dimmed: Reading
    package let restored: Reading
    package let confirmed: Reading
    package let restoreAttempts: Int

    static func run(on monitor: ConnectedMonitor, cancelled: () -> Bool) throws -> Self {
        let before = try monitor.read(.brightness)
        guard before.current == DDC.Brightness.original.rawValue, before.maximum == 100,
            before.reply[5] == 0, try monitor.read(.brightness) == before
        else { throw MonitorError.unsafeBaseline }
        try monitor.validate()
        if cancelled() { throw CancellationError() }

        // Even a failed send may have reached the panel. Never retry the dip or
        // propagate its error or cancellation until the original is confirmed.
        let attempt = Result {
            try monitor.brightness(.dip)
            if cancelled() { throw CancellationError() }
            let dimmed = try monitor.read(.brightness)
            guard dimmed.current == DDC.Brightness.dip.rawValue, dimmed.maximum == before.maximum
            else { throw MonitorError.dimNotConfirmed }
            return dimmed
        }
        let (restored, confirmed, attempts) = try restore(before, on: monitor)
        let dimmed = try attempt.get()
        if cancelled() { throw CancellationError() }
        return Self(
            before: before, dimmed: dimmed, restored: restored, confirmed: confirmed,
            restoreAttempts: attempts)
    }

    private static func restore(_ before: Reading, on monitor: ConnectedMonitor) throws -> (Reading, Reading, Int) {
        for attempt in 1...2 {
            do {
                try monitor.validate()
                // A failed acknowledgement is inconclusive; trust only fresh readbacks.
                try? monitor.brightness(.original)
                let restored = try monitor.read(.brightness)
                guard restored == before else { continue }
                try monitor.validate()
                let confirmed = try monitor.read(.brightness)
                guard confirmed == before else { continue }
                try monitor.validate()
                return (restored, confirmed, attempt)
            } catch {
                continue
            }
        }
        throw MonitorError.restoreUnconfirmed
    }
}
