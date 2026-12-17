/// How a Change failed: refused before any Set write, or unconfirmed after one was attempted.
package enum ChangeFailure: Error, Equatable {
    /// Stopped before the first Set write. The Monitor is unchanged.
    case refused(Refusal)
    /// A Set write was attempted, so bytes may have reached the Monitor. The Readback is missing, failed or different.
    case unconfirmed(MonitorError?)

    /// Sorts a step's error by whether a Set write was attempted before it. Errors that are neither
    /// Monitor errors, Refusals nor cancellation pass through unchanged when nothing was sent.
    static func classify(_ error: any Error, sent: Bool) -> any Error {
        if error is ChangeFailure { return error }
        if sent { return ChangeFailure.unconfirmed(error as? MonitorError) }
        switch error {
        case let refusal as Refusal: return ChangeFailure.refused(refusal)
        case is CancellationError: return ChangeFailure.refused(.cancelled)
        case let reason as MonitorError: return ChangeFailure.refused(Refusal(reason))
        default: return error
        }
    }

    /// The Monitor error behind this failure, if there is one. `OperationFailure` uses it to spot a Disconnect.
    var reason: MonitorError? {
        switch self {
        case .refused(.disconnected(let reason)), .refused(.unreadable(let reason)): reason
        case .unconfirmed(let reason): reason
        case .refused: nil
        }
    }
}

/// Why a Change was refused.
package enum Refusal: Error, Equatable {
    /// A Guard read shows a Lock.
    case notAllowed
    /// A Pre-read no longer matches the Baseline.
    case staleBaseline
    case outOfRange, unsupported, cancelled
    /// The Target went away or is a different one.
    case disconnected(MonitorError)
    /// A Pre-read, Guard read or Marker read failed.
    case unreadable(MonitorError)

    init(_ reason: MonitorError) {
        if reason.disconnects {
            self = .disconnected(reason)
            return
        }
        switch reason {
        case .outOfRange: self = .outOfRange
        case .unsupported: self = .unsupported
        // Before any send, a check that disagrees with the Baseline (such as an Ambiglow Effect check) is a stale Baseline.
        case .unsafeBaseline, .updateNotConfirmed: self = .staleBaseline
        default: self = .unreadable(reason)
        }
    }
}
