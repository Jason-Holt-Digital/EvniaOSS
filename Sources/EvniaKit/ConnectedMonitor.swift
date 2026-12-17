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
        guard !NeverWriteList.blocks(frame) else { throw .unsupported }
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

    /// Reads the Capabilities string with Capabilities requests only, as the Display report does.
    func capabilities() throws -> Capabilities {
        try validate()
        let string = try DisplayReport.capabilities(on: ReportLink(link: link)).get()
        guard let capabilities = Capabilities(parsing: string) else { throw MonitorError.invalidReply }
        try validate()
        return capabilities
    }
}

/// VCP codes the app never sends a Set for, on any model: settings that can cut the picture or the
/// keyboard, resets and power, and OLED panel care. `ConnectedMonitor.send` refuses them before any byte
/// is written, so a new Change can't reach one by mistake.
enum NeverWriteList {
    static let codes: Set<UInt32> = [
        // Input, auto input, MultiView, inset layout, swap, commit, scaling.
        0x60, 0xED, 0xA5, 0xEC, 0xF6, 0xA4, 0x86,
        // USB-C mode, USB standby, USB upstream, KVM.
        0xE2A012, 0xE2A013, 0xE2A014, 0xE2A015,
        // Factory, luminance, geometry, colour and TV resets; save and restore settings; power mode.
        0x04, 0x05, 0x06, 0x08, 0x0A, 0xB0, 0xD6,
        // Ambiglow reset and the stored profile slots.
        0xE2A038, 0xE2A06B,
        // OLED care: pixel orbiting (standard and Philips), screen saver, pixel and panel refresh,
        // auto warning, UniBright, logo, boundary and taskbar dimmers, thermal protection, auto pixel refresh.
        0x54, 0xE2A034, 0xE2A035, 0xE2A036, 0xE2A037, 0xE2A043, 0xE2A047, 0xE2A048, 0xE2A049, 0xE2A04A,
        0xE2A04B, 0xE2A061,
    ]

    /// Whether `frame` is a Set the app must not send: a listed code, or a Set it can't read the code of.
    static func blocks(_ frame: [UInt8]) -> Bool {
        guard frame.count > 1, frame[1] == 0x03 else { return false }
        guard let code = setCode(frame) else { return true }
        return codes.contains(code)
    }

    /// The code a Set frame changes, keyed like `Item`, or nil when the frame isn't a Set this app builds.
    static func setCode(_ frame: [UInt8]) -> UInt32? {
        let payload = frame.dropFirst().dropLast()
        switch payload.count {
        case 4: return UInt32(payload[payload.startIndex + 1])
        case 6 where payload.dropFirst().starts(with: [0xE2, 0xA0]): return 0xE2A000 | UInt32(payload[payload.startIndex + 3])
        default: return nil
        }
    }
}
