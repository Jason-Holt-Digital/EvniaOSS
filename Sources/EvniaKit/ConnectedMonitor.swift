import Foundation

func hex(_ bytes: [UInt8]) -> String {
    bytes.map { String(format: "%02X", $0) }.joined(separator: " ")
}

/// How long the monitor needs around a Get request before its reply can be trusted.
enum GetWait {
    case standard, extended
    /// A further Readback read of a standard Setting, about 150 ms after the one before.
    case laterReadback

    var beforeRead: Duration {
        switch self {
        case .standard: .milliseconds(60)
        case .extended, .laterReadback: .milliseconds(150)
        }
    }

    var afterRead: Duration { self == .extended ? .milliseconds(50) : .zero }
}

/// The monitor as found at the start of one operation, bound to that target over one link.
final class ConnectedMonitor {
    let target: Target
    private let transport: any DDCTransport
    private let link: any DDCLink
    /// Set as soon as a Set write starts, even one that then throws: its bytes may have reached the Monitor.
    private(set) var sendAttempted = false

    init(over transport: any DDCTransport) throws {
        target = try transport.locate()
        link = try transport.open(proxy: target.proxyID)
        self.transport = transport
    }

    func validate() throws {
        guard try transport.locate() == target else { throw MonitorError.connectionChanged }
    }

    func send(_ frame: [UInt8], settle: Duration) throws(MonitorError) {
        sendAttempted = true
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
        try detail(item, wait: item.extended ? .extended : .standard)
    }

    func detail(_ item: Item, wait: GetWait) throws -> Reading {
        try validate()
        return try DDC.decode(exchange(DDC.query(detail: item), wait: wait), echo: item.extended ? 0xE2 : item.code)
    }

    func brightness(_ level: DDC.Brightness) throws {
        try send(level.packet, settle: .milliseconds(80))
    }

    func set(_ level: Level, to value: Int) throws {
        try send(DDC.adjustment(level, to: value), settle: .milliseconds(80))
    }
}
