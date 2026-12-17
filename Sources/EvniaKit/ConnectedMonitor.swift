import Foundation
import OSLog

private let lightLog = Logger(subsystem: Bundle.main.bundleIdentifier ?? "EvniaKit", category: "ambiglow")

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

protocol Connection {
    func validate() throws
    func read(_ feature: Feature) throws(MonitorError) -> Reading
    func brightness(_ level: DDC.Brightness) throws
}

/// How long the monitor needs around a Get request before its reply can be trusted.
enum GetWait {
    case standard, extended

    var beforeRead: Duration { self == .extended ? .milliseconds(150) : .milliseconds(60) }
    var afterRead: Duration { self == .extended ? .milliseconds(50) : .zero }
}

/// The monitor as found at the start of one operation, bound to that target over one link.
struct ConnectedMonitor: Connection, Adjustable {
    let target: Target
    private let transport: any DDCTransport
    private let link: any DDCLink

    init(over transport: any DDCTransport) throws {
        target = try transport.locate()
        link = try transport.open(target)
        self.transport = transport
    }

    func validate() throws {
        guard try transport.locate() == target else { throw MonitorError.connectionChanged }
    }

    func send(_ frame: [UInt8], settle: Duration) throws(MonitorError) {
        try link.write(frame, settle: settle)
    }

    func exchange(_ frame: [UInt8], wait: GetWait) throws(MonitorError) -> [UInt8] {
        try link.write(frame, settle: wait.beforeRead)
        return try link.read(settle: wait.afterRead)
    }

    func read(_ feature: Feature) throws(MonitorError) -> Reading {
        try DDC.decode(exchange(DDC.query(feature), wait: .standard), for: feature)
    }

    func rawGet(_ code: UInt8, extended: Bool) throws(MonitorError) -> [UInt8] {
        try exchange(DDC.query(code: code, extended: extended), wait: extended ? .extended : .standard)
    }

    func detail(_ item: Item) throws -> Reading {
        try validate()
        return try DDC.decode(exchange(DDC.query(detail: item), wait: item.extended ? .extended : .standard),
                              echo: item.extended ? 0xE2 : item.code)
    }

    func lighting() throws -> AmbiglowSnapshot {
        // E2 doesn't echo the item. A standard reply between mode reads exposes
        // lagged replies even when two consecutive E2 responses would look equal.
        var markerFeature = Feature.brightness
        do {
            let snapshot = try AmbiglowSnapshot.checked { item in
                try Task.checkCancellation()
                try validate()
                if item == .mode {
                    let marker = try read(markerFeature)
                    lightLog.info("marker \(String(describing: markerFeature), privacy: .public): \(hex(marker.reply), privacy: .public)")
                    guard marker.percent != nil else { throw MonitorError.invalidReply }
                    markerFeature = .volume
                }
                let reply = try exchange(item.getFrame, wait: .extended)
                lightLog.info("read \(String(describing: item), privacy: .public): \(hex(reply), privacy: .public)")
                return reply
            }
            try validate()
            lightLog.info("snapshot \(String(describing: snapshot), privacy: .public)")
            return snapshot
        } catch {
            lightLog.error("read failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    func apply(_ change: DetailChange, baseline: Readouts) throws -> Reading {
        try change.perform(baseline: baseline, read: detail, validate: validate) { packet in
            try send(packet, settle: .milliseconds(100))
        }
    }

    func sendProfile(_ packet: [UInt8]) throws {
        try send(packet, settle: .seconds(1))
    }

    func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot) throws -> AmbiglowSnapshot {
        lightLog.notice("change \(String(describing: change), privacy: .public) from \(String(describing: baseline), privacy: .public)")
        do {
            let result = try change.perform(baseline: baseline, read: lighting, validate: validate, probe: { item in
                try validate()
                let reply: [UInt8]
                switch item {
                case .brightness: reply = try read(.brightness).reply
                case .volume: reply = try read(.volume).reply
                case .mode: reply = try exchange(AmbiglowItem.mode.getFrame, wait: .extended)
                }
                lightLog.info("marker \(String(describing: item), privacy: .public): \(hex(reply), privacy: .public)")
                return reply
            }) { packet in
                lightLog.notice("send \(hex(packet), privacy: .public)")
                if case .effect = change { try send(packet, settle: .milliseconds(1800)) }
                else { try send(packet, settle: .milliseconds(200)) }
            }
            lightLog.notice("confirmed \(String(describing: result), privacy: .public)")
            return result
        } catch {
            lightLog.error("change failed: \(String(describing: error), privacy: .public)")
            throw error
        }
    }

    func brightness(_ level: DDC.Brightness) throws {
        try send(level.packet, settle: .milliseconds(80))
    }

    func set(_ level: Level, to value: Int) throws {
        try send(DDC.adjustment(level, to: value), settle: .milliseconds(80))
    }
}
