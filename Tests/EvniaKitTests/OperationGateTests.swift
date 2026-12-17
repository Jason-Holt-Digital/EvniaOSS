import Testing
@testable import EvniaKit

struct OperationGateTests {
    // Row: the operation that wants to start. Column: the one already running, in PanelOperation.allCases order
    // (refresh, level, profile, shortcut, lighting, setting). s starts alongside, x is refused,
    // p starts and replaces the running refresh.
    private static let table: [PanelOperation: String] = [
        .refresh:  "p x x x x s",
        .level:    "p s x x s s",
        .profile:  "x x x x x x",
        .shortcut: "p x x x x s",
        .lighting: "x s x x x s",
        .setting:  "s s x s s x",
    ]

    @Test(arguments: PanelOperation.allCases)
    func exclusionTable(starting: PanelOperation) throws {
        let row = try #require(Self.table[starting]).split(separator: " ")
        for (running, cell) in zip(PanelOperation.allCases, row) {
            var gate = OperationGate()
            let first = try #require(gate.begin(running)?.ticket)
            #expect(gate.canStart(starting) == (cell != "x"), "\(starting) while \(running)")
            let started = gate.begin(starting)
            #expect((started != nil) == (cell != "x"), "\(starting) while \(running)")
            #expect((started?.preempted ?? false) == (cell == "p"), "\(starting) while \(running)")
            #expect(gate.isCurrent(first) == (cell != "p"), "\(starting) while \(running)")
        }
    }

    @Test func endedPreemptedAndResetTicketsAreStale() throws {
        var gate = OperationGate()
        let refresh = try #require(gate.begin(.refresh)?.ticket)
        let brightness = try #require(gate.begin(.level)?.ticket)
        let contrast = try #require(gate.begin(.level)?.ticket)
        #expect(!gate.isCurrent(refresh) && !gate.end(refresh))
        #expect(gate.end(brightness) && !gate.end(brightness))
        #expect(gate.isRunning(.level) && !gate.canStart(.profile))
        let lighting = try #require(gate.begin(.lighting)?.ticket)
        gate.reset()
        #expect(!gate.isCurrent(contrast) && !gate.isCurrent(lighting))
        #expect(PanelOperation.allCases.allSatisfy { !gate.isRunning($0) && gate.canStart($0) })
    }

    @Test(arguments: [
        (MonitorError.targetMissing, true), (.ambiguousTarget, true), (.connectionChanged, true),
        (.serviceUnavailable, true), (.transport(-536870212), false), (.invalidReply, false),
        (.unsupported, false), (.unsafeBaseline, false), (.dimNotConfirmed, false),
        (.restoreUnconfirmed, false), (.outOfRange, false), (.updateNotConfirmed, false), (.busy, false),
    ])
    func failureClassifier(error: MonitorError, disconnects: Bool) {
        #expect(PanelFailure(error) == (disconnects ? .disconnected(error) : .unconfirmed))
    }

    @Test func otherErrorsAreUnconfirmed() {
        #expect(PanelFailure(CancellationError()) == .unconfirmed)
    }
}
