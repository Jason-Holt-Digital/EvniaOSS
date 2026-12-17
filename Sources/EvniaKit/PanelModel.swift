import CoreGraphics
import Foundation
import Observation

@MainActor @Observable
package final class PanelModel {
    package private(set) var snapshot: PanelSnapshot?
    package private(set) var problem: MonitorError?
    package private(set) var revision = 0
    package private(set) var audioRevision = 0
    package private(set) var lighting: AmbiglowSnapshot?
    /// False before the first Refresh and on an Unconfirmed model, whose Ambiglow is view-only.
    package var supportsLightingEdits: Bool { device.supportsLightingEdits && snapshot?.support == .confirmed }
    private var gate = OperationGate()
    private var notices: [ChangeSubject: ChangeNotice] = [:]
    @ObservationIgnored private var profileWorker: Task<Void, Never>?
    @ObservationIgnored private var lightingWorker: Task<Void, Never>?
    private let device: any PanelDevice
    private var queued: [Level: Edit] = [:]
    private var active: [Level: Edit] = [:]
    @ObservationIgnored private var workers: [Level: Task<Void, Never>] = [:]
    @ObservationIgnored private var poll: Task<Void, Never>?

    package init(device: any PanelDevice = Evnia.shared) {
        self.device = device
    }

    package func canStart(_ operation: MonitorOperation) -> Bool {
        gate.canStart(operation)
    }

    package func isRunning(_ operation: MonitorOperation) -> Bool {
        gate.isRunning(operation)
    }

    package func notice(_ subject: ChangeSubject) -> ChangeNotice? {
        notices[subject]
    }

    package var readyID: CGDirectDisplayID? {
        guard canStart(.level), notice(.level(.brightness)) != .couldNotConfirm, snapshot?.levels[.brightness] != nil,
            snapshot?.availability(.brightness) == .editable
        else { return nil }
        return snapshot?.displayID
    }

    package var inputName: String {
        guard let input = snapshot?.input else { return "Unavailable" }
        switch input & 0xFF {
        case 0x15: return "USB-C 1"
        case 0x0F: return "DisplayPort"
        case 0x11: return "HDMI 1"
        case 0x12: return "HDMI 2"
        default: return String(format: "0x%04X", input)
        }
    }

    package func value(_ level: Level) -> Int? {
        guard var value = snapshot?.levels[level] else { return nil }
        if let edit = active[level] { value = edit.applying(to: value) }
        return queued[level]?.applying(to: value) ?? value
    }

    package func pending(_ level: Level) -> Bool {
        active[level] != nil || queued[level] != nil
    }

    package func refresh(after delay: Duration = .zero) {
        guard let ticket = start(.refresh) else { return }
        poll = Task {
            do {
                try await Task.sleep(for: delay)
                let result = try await device.poll()
                try Task.checkCancellation()
                snapshot = result
                lighting = nil
                notices.removeAll()
                revision += 1
                problem = nil
            } catch {
                guard !Task.isCancelled else { return }
                snapshot = nil
                lighting = nil
                problem = error as? MonitorError ?? .serviceUnavailable
            }
            gate.end(ticket)
        }
    }

    package func disconnect() {
        gate.reset()
        profileWorker?.cancel()
        profileWorker = nil
        notices.removeAll()
        revision += 1
        poll?.cancel()
        lightingWorker?.cancel()
        lightingWorker = nil
        lighting = nil
        for worker in workers.values { worker.cancel() }
        workers.removeAll()
        queued.removeAll()
        active.removeAll()
        snapshot = nil
        problem = .targetMissing
    }

    package func adjustBrightness(displayID: CGDirectDisplayID, step: Int) -> Bool {
        guard displayID == readyID, step == -1 || step == 1 else { return false }
        enqueue(.brightness, edit: .delta(step * 5))
        return true
    }

    package func set(_ level: Level, to newValue: Int) {
        guard canStart(.level), snapshot?.availability(level) == .editable,
            let old = value(level), old != newValue, (0...100).contains(newValue)
        else { return }
        enqueue(level, edit: .absolute(newValue))
    }

    private func enqueue(_ level: Level, edit: Edit) {
        guard let snapshot, let previousValue = snapshot.levels[level] else { return }
        var ticket: OperationGate.Ticket?
        if workers[level] == nil {
            guard let started = start(.level) else { return }
            ticket = started
        }
        notices[.level(level)] = nil
        switch (queued[level], edit) {
        case (.delta(let total), .delta(let step)):
            let base = active[level]?.applying(to: previousValue) ?? previousValue
            let previous = Edit.delta(total).applying(to: base)
            queued[level] = .delta(Edit.delta(step).applying(to: previous) - base)
        case (.absolute(let value), .delta):
            queued[level] = .absolute(edit.applying(to: value))
        default:
            queued[level] = edit
        }
        guard let ticket else { return }
        workers[level] = Task {
            defer {
                if gate.end(ticket) {
                    active[level] = nil
                    workers[level] = nil
                }
            }
            // Throttle rather than debounce: long drags and held keys must keep updating the panel.
            while queued[level] != nil {
                try? await Task.sleep(for: .milliseconds(65))
                guard !Task.isCancelled, let next = queued.removeValue(forKey: level) else { return }
                active[level] = next
                do {
                    let value = try await device.change(level, by: next, on: snapshot)
                    guard gate.isCurrent(ticket) else { return }
                    self.snapshot?.levels[level] = value
                    if level == .volume { audioRevision += 1 }
                    active[level] = nil
                } catch {
                    guard gate.isCurrent(ticket) else { return }
                    queued[level] = nil
                    switch OperationFailure(error) {
                    case .disconnected(let reason): disconnected(reason)
                    case .refused: notices[.level(level)] = .notChanged
                    case .unconfirmed:
                        self.snapshot?.levels[level] = nil
                        notices[.level(level)] = .couldNotConfirm
                    }
                    return
                }
            }
        }
    }

    package func details(_ page: DetailPage) async throws -> Readouts {
        guard let snapshot else { throw MonitorError.targetMissing }
        let current = revision
        let results = try await device.details(page, on: snapshot)
        try Task.checkCancellation()
        guard revision == current else { throw MonitorError.connectionChanged }
        if page == .gaming && results[.profile] == snapshot.profile {
            self.snapshot?.levelAvailability = results.levelAvailability
        }
        return results
    }

    package var canSelectProfile: Bool {
        guard snapshot?.support == .confirmed, let profile = snapshot?.profile, Item.sdrProfiles[profile] != nil else { return false }
        return canStart(.profile) && notice(.profile) != .couldNotConfirm
    }

    package func selectProfile(_ requested: Int, from previous: Int, revision: Int) {
        guard canSelectProfile, let baseline = snapshot, baseline.profile == previous, self.revision == revision,
            previous != requested, Item.sdrProfiles[requested] != nil,
            let ticket = start(.profile)
        else { return }
        profileWorker = Task {
            defer {
                if gate.end(ticket) {
                    profileWorker = nil
                    self.revision += 1
                }
            }
            do {
                try Task.checkCancellation()
                let result = try await device.selectProfile(requested, on: baseline)
                guard gate.isCurrent(ticket) else { return }
                guard result.target == baseline.target, result.displayID == baseline.displayID else {
                    throw MonitorError.connectionChanged
                }
                guard result.profile == requested else { throw ChangeFailure.unconfirmed(.updateNotConfirmed) }
                snapshot = result
                for level in Level.allCases { notices[.level(level)] = nil }
                notices[.profile] = nil
                problem = nil
            } catch {
                guard gate.isCurrent(ticket) else { return }
                switch OperationFailure(error) {
                case .disconnected(let reason): disconnected(reason)
                case .refused(let refusal):
                    notices[.profile] = .notChanged
                    // A stale Baseline means the panel shows an old preset; read again so the next try can work.
                    if refusal == .staleBaseline, let fresh = try? await device.poll(), gate.isCurrent(ticket),
                        fresh.target == baseline.target, fresh.displayID == baseline.displayID
                    {
                        snapshot = fresh
                    }
                case .unconfirmed:
                    notices[.profile] = .couldNotConfirm
                    snapshot?.profile = nil
                    for level in [Level.brightness, .contrast] {
                        snapshot?.levels[level] = nil
                        snapshot?.levelAvailability[level] = .unavailable
                    }
                }
            }
        }
    }

    package func freshBrightness() async throws -> Int {
        try await shortcut(percent: nil)
    }

    package func setBrightnessAndConfirm(_ percent: Int) async throws -> Int {
        guard (0...100).contains(percent) else { throw ChangeFailure.refused(.outOfRange) }
        return try await shortcut(percent: percent)
    }

    private func shortcut(percent: Int?) async throws -> Int {
        guard let ticket = start(.shortcut) else { throw MonitorError.busy }
        defer { gate.end(ticket) }
        do {
            let fresh = try await device.poll()
            try Task.checkCancellation()
            guard gate.isCurrent(ticket) else { throw MonitorError.connectionChanged }
            for level in Level.allCases { notices[.level(level)] = nil }
            notices[.profile] = nil
            if snapshot?.target != fresh.target || snapshot?.displayID != fresh.displayID {
                lighting = nil
                notices[.lighting] = nil
            }
            snapshot = fresh
            revision += 1
            problem = nil
            guard let current = fresh.levels[.brightness] else { throw MonitorError.invalidReply }
            guard let percent else { return current }
            guard fresh.availability(.brightness) == .editable else { throw ChangeFailure.refused(.notAllowed) }
            let confirmed = try await device.change(.brightness, by: .absolute(percent), on: fresh)
            guard gate.isCurrent(ticket) else { throw MonitorError.connectionChanged }
            guard confirmed == percent else { throw ChangeFailure.unconfirmed(.updateNotConfirmed) }
            snapshot?.levels[.brightness] = confirmed
            return confirmed
        } catch {
            if gate.isCurrent(ticket) {
                switch OperationFailure(error) {
                case .disconnected(let reason): disconnected(reason)
                case .refused: notices[.level(.brightness)] = .notChanged
                case .unconfirmed:
                    snapshot?.levels[.brightness] = nil
                    notices[.level(.brightness)] = .couldNotConfirm
                }
            }
            throw error
        }
    }

    package func loadLighting(force: Bool = false) {
        guard force || (lighting == nil && notice(.lighting) == nil) else { return }
        updateLighting(nil)
    }

    package func changeLighting(_ change: LightingChange, from baseline: AmbiglowSnapshot) {
        guard supportsLightingEdits, baseline == lighting, change.allowed(on: baseline) else { return }
        updateLighting(change)
    }

    private func updateLighting(_ change: LightingChange?) {
        guard let snapshot, let ticket = start(.lighting) else { return }
        let baseline = lighting
        notices[.lighting] = nil
        // The menu can close during a change. Finish readback independently of either view.
        lightingWorker = Task {
            defer {
                if gate.end(ticket) { lightingWorker = nil }
            }
            do {
                try Task.checkCancellation()
                let result: AmbiglowSnapshot
                if let change, let baseline {
                    result = try await device.setRear(change, baseline: baseline, on: snapshot)
                } else {
                    guard let read = try await device.details(.lighting, on: snapshot).lighting
                    else { throw MonitorError.invalidReply }
                    result = read
                }
                guard gate.isCurrent(ticket) else { return }
                lighting = result
            } catch {
                guard gate.isCurrent(ticket) else { return }
                switch (OperationFailure(error), change) {
                case (.disconnected(let reason), _): disconnected(reason)
                case (.refused(let refusal), .some):
                    notices[.lighting] = .notChanged
                    if refusal == .staleBaseline, let fresh = try? await device.details(.lighting, on: snapshot).lighting,
                        gate.isCurrent(ticket)
                    {
                        lighting = fresh
                    }
                case (.unconfirmed, .some):
                    lighting = nil
                    notices[.lighting] = .couldNotConfirm
                case (_, nil):
                    lighting = nil
                    notices[.lighting] = .readFailed
                }
            }
        }
    }

    /// Throws `OperationFailure`. A Disconnected Monitor has already been disconnected when it throws.
    package func change(_ change: DetailChange, baseline: Readouts, revision: Int) async throws -> Readouts {
        guard let snapshot, self.revision == revision, let ticket = start(.setting) else {
            throw OperationFailure.refused(nil)
        }
        defer { gate.end(ticket) }
        do {
            let updated = try await device.apply(change, baseline: baseline, on: snapshot)
            guard self.revision == revision else { throw MonitorError.connectionChanged }
            var readings = baseline.values
            readings[change.item] = updated
            return Readouts(values: readings, lighting: baseline.lighting, viewOnly: baseline.viewOnly)
        } catch {
            let failure = OperationFailure(error)
            if case .disconnected(let reason) = failure, gate.isCurrent(ticket) { disconnected(reason) }
            throw failure
        }
    }

    /// A Monitor lost during a Change reads as "Display disconnected" (`targetMissing`), unless a second
    /// matching Monitor appeared, which needs its own message.
    private func disconnected(_ reason: MonitorError) {
        disconnect()
        if reason == .ambiguousTarget { problem = reason }
    }

    private func start(_ operation: MonitorOperation) -> OperationGate.Ticket? {
        guard let started = gate.begin(operation) else { return nil }
        if started.preempted { poll?.cancel() }
        return started.ticket
    }
}
