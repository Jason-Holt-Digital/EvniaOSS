#if DEBUG
import Synchronization

/// An in-memory Philips Evnia 34M2C5601QA at the DDC seam. It answers frames from its settings
/// the way the monitor does, records every wire step in order, and can misbehave on request.
/// Settle waits advance a virtual clock instead of sleeping.
package final class SimulatedMonitor: DDCTransport {
    package struct Setting {
        package var current: UInt16
        package var maximum: UInt16

        package init(current: UInt16, maximum: UInt16) {
            self.current = current
            self.maximum = maximum
        }
    }

    enum Step {
        case locate, survey, open
        case write([UInt8], settle: Duration)
        case read(settle: Duration)
    }

    /// Whether a Set write that reports a transport error still changed the monitor.
    enum FailedSet { case reached, lost }

    private struct Pending {
        let bytes: [UInt8]
        let ready: Duration
    }

    private struct State {
        var settings: [UInt32: Setting]
        var target = SimulatedMonitor.target
        var replies: [Pending] = []
        var lastReply: [UInt8]?
        var clock: Duration = .zero
        var latency: Duration = .zero
        var steps: [Step] = []
        var corruptReply = false
        var failedSets: [FailedSet] = []
        var ignoresSets = false
        var onStep: (@Sendable (Step) -> Void)?
        var surveyed: [SurveyedDisplay]?
        var capabilities = SimulatedMonitor.capabilityString
    }

    /// An illustrative capabilities string in the MCCS format, not one read from the PHLC461.
    static let capabilityString =
        "(prt(lcd)type(LCD)model(34M2C5601QA)cmds(01 02 03 0C E3 F3)"
        + "vcp(10 12 14(02 04 05 06 07 08 0A 0B) 60(0F 11 12 15) 62 72 87 8D(01 02) AE C0 C9 DC DF E2(A0) EB F0)"
        + "mccs_ver(2.2))"

    static let target = Target(
        display: Display(
            name: "34M2C5601QA", manufacturer: "PHL", vendor: 0x410C, product: 0xC461,
            edid: "simulated", port: 1),
        proxyID: 0, displayID: 0xE71A_0001)

    private let state: Mutex<State>

    package init(settings: [UInt32: Setting] = SimulatedMonitor.defaults) {
        state = Mutex(State(settings: settings))
    }

    /// Philips extension settings are keyed as 0xE2A0xx, standard VCP codes as themselves.
    package subscript(code code: UInt32) -> Setting? {
        get { state.withLock { $0.settings[code] } }
        set { state.withLock { $0.settings[code] = newValue } }
    }

    /// What `locate()` finds from now on. Another value stands for a different monitor on this Mac.
    var currentTarget: Target {
        get { state.withLock { $0.target } }
        set { state.withLock { $0.target = newValue } }
    }

    /// How long the monitor takes to prepare a reply. A read that comes sooner, measured in settle
    /// waits since the request, gets the previous reply again and leaves the new one pending.
    var latency: Duration {
        get { state.withLock { $0.latency } }
        set { state.withLock { $0.latency = newValue } }
    }

    /// The string Capabilities requests return.
    var capabilities: String {
        get { state.withLock { $0.capabilities } }
        set { state.withLock { $0.capabilities = newValue } }
    }

    /// Set frames are acknowledged and change nothing.
    var ignoresSets: Bool {
        get { state.withLock { $0.ignoresSets } }
        set { state.withLock { $0.ignoresSets = newValue } }
    }

    /// Called after each wire step, outside the monitor's lock, so a test can act at an exact point.
    var onStep: (@Sendable (Step) -> Void)? {
        get { state.withLock { $0.onStep } }
        set { state.withLock { $0.onStep = newValue } }
    }

    /// Queues a reply nobody asked for, such as one left over from another program's read.
    /// Every later read gets the reply meant for the request before it.
    func leaveStrayReply(_ bytes: [UInt8]) {
        state.withLock { $0.replies.append(Pending(bytes: bytes, ready: .zero)) }
    }

    /// Flips a value bit in the next reply without fixing its checksum.
    func corruptNextReply() { state.withLock { $0.corruptReply = true } }

    /// The next Set writes report a transport error, and either reach the monitor or are lost.
    func failNextSets(_ outcome: FailedSet, count: Int = 1) {
        state.withLock { $0.failedSets += Array(repeating: outcome, count: count) }
    }

    var steps: [Step] { state.withLock { $0.steps } }

    /// Set frames in the order they were written, whether or not they were applied.
    var sets: [[UInt8]] {
        steps.compactMap {
            guard case .write(let frame, _) = $0, Self.isSet(frame) else { return nil }
            return frame
        }
    }

    /// What `survey()` lists. Nil lists only the current Target.
    var surveyedDisplays: [SurveyedDisplay]? {
        get { state.withLock { $0.surveyed } }
        set { state.withLock { $0.surveyed = newValue } }
    }

    func forgetSteps() { state.withLock { $0.steps.removeAll() } }

    /// One line per wire event: locate, open, write <hex>, read, and wait <ms> after a step that settles.
    var transcript: [String] {
        steps.flatMap { step -> [String] in
            switch step {
            case .locate: ["locate"]
            case .survey: ["survey"]
            case .open: ["open"]
            case .write(let frame, let settle):
                ["write " + hex(frame)] + Self.wait(settle)
            case .read(let settle): ["read"] + Self.wait(settle)
            }
        }
    }

    private static func wait(_ settle: Duration) -> [String] {
        settle > .zero ? ["wait \(Int((settle / .milliseconds(1)).rounded()))ms"] : []
    }

    private func record<T>(_ step: Step, _ body: (inout State) -> T) -> T {
        let (result, hook) = state.withLock { state in
            state.steps.append(step)
            return (body(&state), state.onStep)
        }
        hook?(step)
        return result
    }

    func locate() throws -> Target {
        record(.locate) { $0.target }
    }

    func survey() throws -> [SurveyedDisplay] {
        record(.survey) { state in
            state.surveyed ?? [SurveyedDisplay(display: state.target.display, proxyID: state.target.proxyID)]
        }
    }

    func open(proxy: UInt64) throws -> any DDCLink {
        record(.open) { _ in }
        return Link(monitor: self)
    }

    private struct Link: DDCLink {
        let monitor: SimulatedMonitor

        func write(_ frame: [UInt8], settle: Duration) throws(MonitorError) {
            try monitor.record(.write(frame, settle: settle)) { state -> Result<Void, MonitorError> in
                let isSet = SimulatedMonitor.isSet(frame)
                let failure = isSet && !state.failedSets.isEmpty ? state.failedSets.removeFirst() : nil
                if failure != .lost && !(isSet && state.ignoresSets) {
                    SimulatedMonitor.receive(frame, state: &state)
                }
                state.clock += settle
                return failure == nil ? .success(()) : .failure(.transport(-1))
            }.get()
        }

        func read(length: Int, settle: Duration) throws(MonitorError) -> [UInt8] {
            try monitor.record(.read(settle: settle)) { state -> Result<[UInt8], MonitorError> in
                defer { state.clock += settle }
                var reply: [UInt8]
                if let next = state.replies.first, next.ready <= state.clock {
                    reply = state.replies.removeFirst().bytes
                    state.lastReply = reply
                } else if let last = state.lastReply {
                    reply = last
                } else {
                    return .failure(.transport(-1))
                }
                if state.corruptReply {
                    state.corruptReply = false
                    reply[9] ^= 0x01
                }
                return .success(Array((reply + repeatElement(0, count: max(0, length - reply.count))).prefix(length)))
            }.get()
        }
    }

    private static func isSet(_ frame: [UInt8]) -> Bool {
        frame.count > 1 && frame[1] == 0x03
    }

    // Frames arrive without the 0x6E address byte; the checksum still covers it and the 0x51 host byte.
    private static func receive(_ frame: [UInt8], state: inout State) {
        guard frame.count >= 3, frame[0] == 0x80 | UInt8(frame.count - 2),
            frame.reduce(0x6E ^ 0x51, ^) == 0
        else { return }
        let payload = Array(frame.dropFirst().dropLast())
        if payload.count == 3, payload[0] == 0xF3 {
            let offset = Int(payload[1]) << 8 | Int(payload[2])
            let bytes = capabilityReply(offset: offset, from: Array(state.capabilities.utf8))
            state.replies.append(Pending(bytes: bytes, ready: state.clock + state.latency))
            return
        }
        let isExtension = payload.count >= 4 && payload[1] == 0xE2 && payload[2] == 0xA0
        let code = isExtension ? 0xE2A000 | UInt32(payload[3]) : UInt32(payload[1])
        let value = isExtension ? Array(payload.dropFirst(4)) : Array(payload.dropFirst(2))
        switch (payload[0], value.count) {
        case (0x01, 0):
            let bytes = reply(to: code, echo: isExtension ? 0xE2 : payload[1], setting: state.settings[code])
            state.replies.append(Pending(bytes: bytes, ready: state.clock + state.latency))
        case (0x03, 2):
            state.settings[code]?.current = UInt16(value[0]) << 8 | UInt16(value[1])
        default:
            break
        }
    }

    /// One capabilities fragment of up to 32 bytes; an empty fragment marks the end.
    static func capabilityReply(offset: Int, from string: [UInt8]) -> [UInt8] {
        let data = offset < string.count ? Array(string[offset..<min(offset + 32, string.count)]) : []
        let bytes: [UInt8] = [0x6E, 0x80 | UInt8(data.count + 3), 0xE3, UInt8(offset >> 8), UInt8(offset & 0xFF)] + data
        return bytes + [bytes.reduce(0x50, ^)]
    }

    static func reply(to code: UInt32, echo: UInt8, setting: Setting?) -> [UInt8] {
        let result: UInt8 = setting == nil ? 1 : 0
        let maximum = setting?.maximum ?? 0
        let current = setting?.current ?? 0
        let bytes: [UInt8] = [
            0x6E, 0x88, 0x02, result, echo, 0,
            UInt8(maximum >> 8), UInt8(maximum & 0xFF), UInt8(current >> 8), UInt8(current & 0xFF),
        ]
        return bytes + [bytes.reduce(0x50, ^)]
    }

    package static let defaults: [UInt32: Setting] = {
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
        return values.mapValues { Setting(current: $0.0, maximum: $0.1) }
    }()
}
#endif
