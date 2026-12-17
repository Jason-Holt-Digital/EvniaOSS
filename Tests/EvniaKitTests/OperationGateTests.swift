import Testing
@testable import EvniaKit

struct OperationGateTests {
    // Row: the operation that wants to start. Column: the one already running, in MonitorOperation.allCases order
    // (refresh, level, profile, shortcut, lighting, setting). s starts alongside, x is refused,
    // p starts and replaces the running refresh.
    private static let table: [MonitorOperation: String] = [
        .refresh:  "p x x x x x",
        .level:    "p s x x s s",
        .profile:  "x x x x x x",
        .shortcut: "p x x x x x",
        .lighting: "x s x x x s",
        .setting:  "x s x x s x",
    ]

    @Test(arguments: MonitorOperation.allCases)
    func exclusionTable(starting: MonitorOperation) throws {
        let row = try #require(Self.table[starting]).split(separator: " ")
        for (running, cell) in zip(MonitorOperation.allCases, row) {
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
        #expect(MonitorOperation.allCases.allSatisfy { !gate.isRunning($0) && gate.canStart($0) })
    }

    @Test(arguments: [
        (MonitorError.targetMissing, true), (.ambiguousTarget, true), (.connectionChanged, true),
        (.serviceUnavailable, true), (.transport(-536870212), false), (.invalidReply, false),
        (.unsupported, false), (.unsafeBaseline, false), (.dimNotConfirmed, false),
        (.restoreUnconfirmed, false), (.outOfRange, false), (.updateNotConfirmed, false),
    ])
    func monitorErrorsOutsideAChangeAreUnconfirmed(error: MonitorError, disconnects: Bool) {
        #expect(OperationFailure(error) == (disconnects ? .disconnected(error) : .unconfirmed))
    }

    @Test func aBusyGateRefuses() {
        #expect(OperationFailure(MonitorError.busy) == .refused(nil))
        #expect(OperationFailure(OperationFailure.refused(nil)) == .refused(nil))
    }

    @Test(arguments: [
        (ChangeFailure.refused(.disconnected(.targetMissing)), OperationFailure.disconnected(.targetMissing)),
        (.unconfirmed(.connectionChanged), .disconnected(.connectionChanged)),
        (.refused(.notAllowed), .refused(.notAllowed)), (.refused(.staleBaseline), .refused(.staleBaseline)),
        (.refused(.outOfRange), .refused(.outOfRange)),
        (.refused(.unsupported), .refused(.unsupported)), (.refused(.cancelled), .refused(.cancelled)),
        (.refused(.unreadable(.invalidReply)), .refused(.unreadable(.invalidReply))),
        (.unconfirmed(.updateNotConfirmed), .unconfirmed), (.unconfirmed(.transport(-1)), .unconfirmed),
        (.unconfirmed(nil), .unconfirmed),
    ])
    func changeFailuresKeepRefusedUnconfirmedAndDisconnected(failure: ChangeFailure, expected: OperationFailure) {
        #expect(OperationFailure(failure) == expected)
    }

    @Test func cancellationIsRefusedBeforeTheFirstSetWriteAndUnconfirmedAfter() {
        #expect(OperationFailure(ChangeFailure.classify(CancellationError(), sent: false)) == .refused(.cancelled))
        #expect(OperationFailure(ChangeFailure.classify(CancellationError(), sent: true)) == .unconfirmed)
    }
}
