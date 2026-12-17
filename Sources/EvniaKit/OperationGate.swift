package enum MonitorOperation: CaseIterable, Hashable, Sendable {
    case refresh, level, profile, shortcut, lighting, setting
}

package enum ChangeSubject: Hashable, Sendable {
    case level(Level)
    case profile, lighting
}

/// What the app says about a ChangeSubject after its last Operation failed.
package enum ChangeNotice: Hashable, Sendable {
    /// A Refused change: the Monitor is unchanged, so the last Reading stays. "Not changed".
    case notChanged
    /// An Unconfirmed change: the Reading is hidden until a Refresh. "Couldn't confirm".
    case couldNotConfirm
    /// The Ambiglow read failed, so there is nothing to change yet.
    case readFailed
}

package enum OperationFailure: Error, Equatable {
    case disconnected(MonitorError)
    /// Nothing was sent. `nil` when the Operation gate refused it before it started.
    case refused(Refusal?)
    case unconfirmed

    init(_ error: any Error) {
        if let failure = error as? OperationFailure {
            self = failure
        } else if let reason = (error as? ChangeFailure)?.reason ?? error as? MonitorError, reason.disconnects {
            self = .disconnected(reason)
        } else if case .refused(let refusal) = error as? ChangeFailure {
            self = .refused(refusal)
        } else if error as? MonitorError == .busy {
            self = .refused(nil)
        } else {
            self = .unconfirmed
        }
    }
}

/// Which Operations may run at the same time. The `Evnia` actor already serializes Monitor I/O;
/// the gate keeps a Baseline from going stale under an Operation that depends on it.
struct OperationGate {
    struct Ticket: Hashable {
        fileprivate let id: Int
    }

    private static let conflicts: Set<Set<MonitorOperation>> = [
        [.refresh], [.refresh, .level], [.refresh, .profile], [.refresh, .shortcut], [.refresh, .lighting],
        [.refresh, .setting],
        [.level, .profile], [.level, .shortcut],
        [.profile], [.profile, .shortcut], [.profile, .lighting], [.profile, .setting],
        [.shortcut], [.shortcut, .lighting], [.shortcut, .setting],
        [.lighting],
        [.setting],
    ]
    /// A refresh only reads, so these replace a running refresh instead of waiting for it.
    private static let preemptRefresh: Set<MonitorOperation> = [.refresh, .level, .shortcut]

    private var running: [Ticket: MonitorOperation] = [:]
    private var lastID = 0

    func isRunning(_ operation: MonitorOperation) -> Bool {
        running.values.contains(operation)
    }

    func canStart(_ operation: MonitorOperation) -> Bool {
        running.values.allSatisfy { other in
            !Self.conflicts.contains([operation, other]) || preempts(operation, other)
        }
    }

    /// `preempted` is true when a running refresh was replaced; the caller cancels its work.
    mutating func begin(_ operation: MonitorOperation) -> (ticket: Ticket, preempted: Bool)? {
        guard canStart(operation) else { return nil }
        let preempted = running.values.contains { preempts(operation, $0) }
        if preempted { running = running.filter { !preempts(operation, $0.value) } }
        lastID += 1
        let ticket = Ticket(id: lastID)
        running[ticket] = operation
        return (ticket, preempted)
    }

    func isCurrent(_ ticket: Ticket) -> Bool {
        running[ticket] != nil
    }

    @discardableResult mutating func end(_ ticket: Ticket) -> Bool {
        running.removeValue(forKey: ticket) != nil
    }

    mutating func reset() {
        running.removeAll()
    }

    private func preempts(_ operation: MonitorOperation, _ other: MonitorOperation) -> Bool {
        other == .refresh && Self.preemptRefresh.contains(operation)
    }
}
