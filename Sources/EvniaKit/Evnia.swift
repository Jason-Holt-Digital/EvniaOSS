import CDisplay
import Foundation
import IOKit

protocol Connection {
    func validate() throws
    func read(_ feature: Feature) throws(MonitorError) -> Reading
    func brightness(_ level: DDC.Brightness) throws
}

private struct AppleDisplay: Connection, Adjustable {
    let target: Target
    private let service: CFTypeRef

    init() throws {
        #if EVNIA_PAUSED || EVNIA_FIXTURE
        throw MonitorError.serviceUnavailable
        #else
        target = try Target.discover()
        let proxy = IOServiceGetMatchingService(kIOMainPortDefault, IORegistryEntryIDMatching(target.proxyID))
        guard proxy != 0 else { throw MonitorError.serviceUnavailable }
        defer { IOObjectRelease(proxy) }
        guard let service = IOAVServiceCreateWithService(nil, proxy) else {
            throw MonitorError.serviceUnavailable
        }
        self.service = service
        #endif
    }

    func validate() throws {
        guard try Target.discover() == target else { throw MonitorError.connectionChanged }
    }

    private func send(_ bytes: [UInt8]) throws(MonitorError) {
        let result = IOAVServiceWriteI2C(service, 0x37, 0x51, bytes, UInt32(bytes.count))
        guard result == 0 else { throw .transport(result) }
    }

    func read(_ feature: Feature) throws(MonitorError) -> Reading {
        try DDC.decode(exchange(DDC.query(feature), extended: false), for: feature)
    }

    private func exchange(_ request: [UInt8], extended: Bool) throws(MonitorError) -> [UInt8] {
        try send(request)
        Thread.sleep(forTimeInterval: extended ? 0.15 : 0.06)
        defer { if extended { Thread.sleep(forTimeInterval: 0.05) } }
        // The AV service transfers 12 bytes; only the first 11 form the VCP reply.
        var buffer = [UInt8](repeating: 0, count: 12)
        let result = IOAVServiceReadI2C(service, 0x37, 0x51, &buffer, 12)
        guard result == 0 else { throw .transport(result) }
        return Array(buffer.prefix(11))
    }

    func detail(_ item: Item) throws -> Reading {
        try validate()
        return try DDC.decode(exchange(DDC.query(detail: item), extended: item.extended),
                              echo: item.extended ? 0xE2 : item.code)
    }

    func lighting() throws -> AmbiglowSnapshot {
        // E2 doesn't echo the item. A standard reply between mode reads exposes
        // lagged replies even when two consecutive E2 responses would look equal.
        var anchor = Feature.brightness
        let snapshot = try AmbiglowSnapshot.checked { item in
            try Task.checkCancellation()
            try validate()
            if item == .mode {
                guard try read(anchor).percent != nil else { throw MonitorError.invalidReply }
                anchor = .volume
            }
            return try exchange(item.getFrame, extended: true)
        }
        try validate()
        return snapshot
    }

    func apply(_ change: DetailChange, baseline: Readouts) throws -> Reading {
        try change.perform(baseline: baseline, read: detail, validate: validate) { packet in
            try send(packet)
            Thread.sleep(forTimeInterval: 0.1)
        }
    }

    func sendProfile(_ packet: [UInt8]) throws {
        try send(packet)
        Thread.sleep(forTimeInterval: 1)
    }

    func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot) throws -> AmbiglowSnapshot {
        try change.perform(baseline: baseline, read: lighting, validate: validate, probe: { item in
            try validate()
            switch item {
            case .brightness: return try read(.brightness).reply
            case .volume: return try read(.volume).reply
            case .mode: return try exchange(AmbiglowItem.mode.getFrame, extended: true)
            }
        }) { packet in
            try send(packet)
            if case .effect = change { Thread.sleep(forTimeInterval: 1.8) }
            else { Thread.sleep(forTimeInterval: 0.2) }
        }
    }

    func brightness(_ level: DDC.Brightness) throws {
        defer { Thread.sleep(forTimeInterval: 0.08) }
        try send(level.packet)
    }

    func set(_ level: Level, to value: Int) throws {
        try send(DDC.adjustment(level, to: value))
        Thread.sleep(forTimeInterval: 0.08)
    }
}

public struct Measurement: Sendable {
    public let feature: Feature
    public let value: Result<Reading, MonitorError>
}

public actor Evnia {
    public static let shared = Evnia()

    private init() {}

    public func snapshot() throws -> [Measurement] {
        try snapshot(on: AppleDisplay())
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
        let display = try AppleDisplay()
        for item in try snapshot(on: display) {
            let reading = try item.value.get()
            if item.feature == .brightness && reading.current != DDC.Brightness.original.rawValue {
                throw MonitorError.unsafeBaseline
            }
        }
        return try BrightnessCheck.run(on: display) { Task.isCancelled || interrupted() }
    }
}

extension Evnia: PanelDevice {
    package nonisolated var supportsLightingEdits: Bool { true }

    package func poll() throws -> PanelSnapshot {
        try poll(on: AppleDisplay())
    }

    private func poll(on display: AppleDisplay) throws -> PanelSnapshot {
        let values = try snapshot(on: display)
        let modes = try? Readouts.checked([.profile, .mbr, .mbrSync], read: display.detail)
        try display.validate()
        var result = PanelSnapshot(target: display.target, measurements: values)
        result.profile = modes?[.profile]
        result.restrictions = (modes ?? Readouts(values: [:], lighting: nil)).restrictions
        return result
    }

    package func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        let display = try AppleDisplay()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        try ProfileChange(requested: requested).perform(from: snapshot.profile,
            read: { try display.detail(.profile) }, validate: display.validate, send: display.sendProfile)
        // A preset can change slider values and locks. Never reapply the previous levels.
        let fresh = try poll(on: display)
        guard fresh.profile == requested else { throw MonitorError.updateNotConfirmed }
        return fresh
    }

    package func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) throws -> Int {
        let display = try AppleDisplay()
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
        let display = try AppleDisplay()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        let values: Readouts
        switch page {
        case .firmware: values = Readouts(values: [:], lighting: nil)
        case .lighting: values = try Readouts(values: [:], lighting: display.lighting())
        default: values = try Readouts.checked(page.items, read: display.detail)
        }
        try display.validate()
        return values
    }

    package func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        let display = try AppleDisplay()
        guard display.target == snapshot.target else { throw MonitorError.connectionChanged }
        return try display.apply(change, baseline: baseline)
    }

    package func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot,
                         on snapshot: PanelSnapshot) async throws -> AmbiglowSnapshot {
        guard supportsLightingEdits else { throw MonitorError.unsupported }
        let display = try AppleDisplay()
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
