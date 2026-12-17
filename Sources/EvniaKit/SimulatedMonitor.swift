#if DEBUG
import Synchronization

/// An in-memory Philips Evnia 34M2C5601QA at the DDC seam. It answers frames from its registers
/// the way the monitor does, skips settle waits, and records every wire step in order.
final class SimulatedMonitor: DDCTransport {
    struct Register {
        var current: UInt16
        var maximum: UInt16
    }

    enum Step: Equatable {
        case locate, open
        case write([UInt8], settle: Duration)
        case read(settle: Duration)
    }

    private struct State {
        var registers: [UInt32: Register]
        var replies: [[UInt8]] = []
        var steps: [Step] = []
    }

    static let target = Target(
        display: Display(name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C, product: 0xC461,
                         edid: "simulated", port: 1),
        proxyID: 0, displayID: 0xE71A_0001)

    private let state: Mutex<State>

    init(registers: [UInt32: Register] = SimulatedMonitor.defaults) {
        state = Mutex(State(registers: registers))
    }

    /// Philips extension registers are keyed as 0xE2A0xx, standard VCP codes as themselves.
    subscript(code code: UInt32) -> Register? {
        get { state.withLock { $0.registers[code] } }
        set { state.withLock { $0.registers[code] = newValue } }
    }

    var steps: [Step] { state.withLock { $0.steps } }

    func forgetSteps() { state.withLock { $0.steps.removeAll() } }

    /// One line per wire event: locate, open, write <hex>, read, and wait <ms> after a step that settles.
    var transcript: [String] {
        steps.flatMap { step -> [String] in
            switch step {
            case .locate: ["locate"]
            case .open: ["open"]
            case .write(let frame, let settle):
                ["write " + frame.map { String(format: "%02X", $0) }.joined(separator: " ")] + Self.wait(settle)
            case .read(let settle): ["read"] + Self.wait(settle)
            }
        }
    }

    private static func wait(_ settle: Duration) -> [String] {
        settle > .zero ? ["wait \(Int((settle / .milliseconds(1)).rounded()))ms"] : []
    }

    func locate() throws -> Target {
        state.withLock { $0.steps.append(.locate) }
        return Self.target
    }

    func open(_ target: Target) throws -> any DDCLink {
        state.withLock { $0.steps.append(.open) }
        return Link(monitor: self)
    }

    private struct Link: DDCLink {
        let monitor: SimulatedMonitor

        func write(_ frame: [UInt8], settle: Duration) throws(MonitorError) {
            monitor.state.withLock {
                $0.steps.append(.write(frame, settle: settle))
                SimulatedMonitor.receive(frame, state: &$0)
            }
        }

        func read(settle: Duration) throws(MonitorError) -> [UInt8] {
            try monitor.state.withLock { (state) throws(MonitorError) -> [UInt8] in
                state.steps.append(.read(settle: settle))
                guard !state.replies.isEmpty else { throw .transport(-1) }
                return state.replies.removeFirst()
            }
        }
    }

    // Frames arrive without the 0x6E address byte; the checksum still covers it and the 0x51 host byte.
    private static func receive(_ frame: [UInt8], state: inout State) {
        guard frame.count >= 3, frame[0] == 0x80 | UInt8(frame.count - 2),
              frame.reduce(0x6E ^ 0x51, ^) == 0 else { return }
        let payload = Array(frame.dropFirst().dropLast())
        let isExtension = payload.count >= 4 && payload[1] == 0xE2 && payload[2] == 0xA0
        let code = isExtension ? 0xE2A000 | UInt32(payload[3]) : UInt32(payload[1])
        let value = isExtension ? Array(payload.dropFirst(4)) : Array(payload.dropFirst(2))
        switch (payload[0], value.count) {
        case (0x01, 0):
            state.replies.append(reply(to: code, echo: isExtension ? 0xE2 : payload[1], register: state.registers[code]))
        case (0x03, 2):
            state.registers[code]?.current = UInt16(value[0]) << 8 | UInt16(value[1])
        default:
            break
        }
    }

    private static func reply(to code: UInt32, echo: UInt8, register: Register?) -> [UInt8] {
        let result: UInt8 = register == nil ? 1 : 0
        let maximum = register?.maximum ?? 0, current = register?.current ?? 0
        let bytes: [UInt8] = [0x6E, 0x88, 0x02, result, echo, 0,
                              UInt8(maximum >> 8), UInt8(maximum & 0xFF), UInt8(current >> 8), UInt8(current & 0xFF)]
        return bytes + [bytes.reduce(0x50, ^)]
    }

    static let defaults: [UInt32: Register] = {
        let values: [UInt32: (UInt16, UInt16)] = [
            0x10: (100, 100), 0x12: (50, 100), 0x62: (50, 100), 0x60: (0x2215, 0x2F12),
            0xDC: (31, 31), 0x87: (5, 10), 0xF0: (0, 255), 0x14: (5, 13), 0x72: (120, 255),
            0xE2A020: (0, 1), 0x8D: (2, 2), 0xE0: (2, 3), 0xA5: (0, 512), 0xED: (1, 1), 0xEC: (0x102, 0x403),
            0xE2A015: (0, 2), 0xE2A012: (1, 1), 0xE2A013: (0, 1), 0xEB: (0, 3), 0xE2A002: (0, 20),
            0xE2A003: (0, 1), 0xE2A040: (1, 1), 0xE2A004: (0, 2), 0xE2A044: (0, 3), 0xE2A006: (0, 2),
            0xE2A025: (0, 1), 0xE2A007: (1, 1), 0xE2A008: (0, 1), 0xE2A009: (1, 0x107), 0xE2A00A: (100, 100),
            0xE2A00B: (50, 100), 0xE2A00C: (0, 7), 0xE2A00D: (0, 7), 0xE2A00E: (50, 100), 0xE2A00F: (50, 100),
            0xE2A010: (0, 4), 0xE2A011: (2, 4), 0xCC: (2, 255), 0xE9: (0, 2), 0xF2: (2, 4), 0x86: (42, 8),
            0x54: (0, 1), 0xDA: (0, 2), 0xC9: (0x0100, 0xC9), 0xDF: (0x0202, 0xFFFF), 0xC0: (136, 0),
            0xAE: (20010, 0xFFFF),
            // Ambiglow: Static Mode, blue, brightest. The maxima are the PHLC461's reply signatures.
            0xE2A019: (7, 5), 0xE2A01A: (6, 13), 0xE2A01C: (2, 2), 0xE2A01D: (0, 2),
        ]
        return values.mapValues { Register(current: $0.0, maximum: $0.1) }
    }()
}
#endif
