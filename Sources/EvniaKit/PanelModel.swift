import CoreGraphics
import Foundation
import Observation

@MainActor @Observable
package final class PanelModel {
    package private(set) var snapshot: PanelSnapshot?
    package private(set) var refreshing = false
    package private(set) var problem: MonitorError?
    package private(set) var failed: Set<Level> = []
    package private(set) var revision = 0
    package private(set) var audioRevision = 0
    package private(set) var shortcutBusy = false
    package private(set) var profileBusy = false
    package private(set) var profileFailed = false
    private var detailBusy = false
    @ObservationIgnored private var profileWorker: Task<Void, Never>?
    package private(set) var lighting: AmbiglowSnapshot?
    package private(set) var lightingBusy = false
    package private(set) var lightingFailed = false
    package var supportsLightingEdits: Bool { device.supportsLightingEdits }
    @ObservationIgnored private var lightingWorker: Task<Void, Never>?
    private let device: any PanelDevice
    private var queued: [Level: Edit] = [:]
    private var active: [Level: Edit] = [:]
    @ObservationIgnored private var workers: [Level: Task<Void, Never>] = [:]
    @ObservationIgnored private var poll: Task<Void, Never>?
    private var generation = 0

    package init(device: any PanelDevice = Evnia.shared) {
        self.device = device
    }

    package var readyID: CGDirectDisplayID? {
        guard !profileBusy, !shortcutBusy, !failed.contains(.brightness), snapshot?.levels[.brightness] != nil,
              snapshot?.restrictions[.brightness] == nil else { return nil }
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
        guard workers.isEmpty, !profileBusy, !shortcutBusy, !lightingBusy else { return }
        poll?.cancel()
        refreshing = true
        poll = Task {
            do {
                try await Task.sleep(for: delay)
                let result = try await device.poll()
                try Task.checkCancellation()
                snapshot = result
                profileFailed = false
                lighting = nil
                lightingFailed = false
                revision += 1
                problem = nil
                failed.removeAll()
            } catch {
                guard !Task.isCancelled else { return }
                snapshot = nil
                lighting = nil
                problem = error as? MonitorError ?? .serviceUnavailable
            }
            refreshing = false
        }
    }

    package func disconnect() {
        shortcutBusy = false
        profileWorker?.cancel()
        profileWorker = nil
        profileBusy = false
        profileFailed = false
        detailBusy = false
        generation += 1
        revision += 1
        poll?.cancel()
        lightingWorker?.cancel()
        lightingWorker = nil
        lighting = nil
        lightingFailed = false
        lightingBusy = false
        for worker in workers.values { worker.cancel() }
        workers.removeAll()
        queued.removeAll()
        active.removeAll()
        snapshot = nil
        refreshing = false
        problem = .targetMissing
    }

    package func adjustBrightness(displayID: CGDirectDisplayID, step: Int) -> Bool {
        guard displayID == readyID, step == -1 || step == 1 else { return false }
        enqueue(.brightness, edit: .delta(step * 5))
        return true
    }

    package func set(_ level: Level, to newValue: Int) {
        guard !profileBusy, !shortcutBusy, snapshot?.restrictions[level] == nil,
              let old = value(level), old != newValue, (0...100).contains(newValue) else { return }
        enqueue(level, edit: .absolute(newValue))
    }

    private func enqueue(_ level: Level, edit: Edit) {
        guard let snapshot, let previousValue = snapshot.levels[level] else { return }
        poll?.cancel()
        refreshing = false
        failed.remove(level)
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
        guard workers[level] == nil else { return }
        let epoch = generation
        workers[level] = Task {
            defer {
                if generation == epoch {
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
                    guard generation == epoch else { return }
                    self.snapshot?.levels[level] = value
                    if level == .volume { audioRevision += 1 }
                    active[level] = nil
                } catch {
                    guard generation == epoch else { return }
                    if let reason = error as? MonitorError,
                       [.connectionChanged, .ambiguousTarget, .targetMissing, .serviceUnavailable].contains(reason) {
                        disconnect()
                        problem = reason
                    } else {
                        queued[level] = nil
                        self.snapshot?.levels[level] = nil
                        failed.insert(level)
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
            self.snapshot?.restrictions = results.restrictions
        }
        return results
    }

    package var canSelectProfile: Bool {
        guard let profile = snapshot?.profile, Item.sdrProfiles[profile] != nil else { return false }
        return !profileBusy && !profileFailed && !detailBusy && !refreshing && !shortcutBusy
            && !lightingBusy && !Level.allCases.contains(where: pending)
    }

    package func selectProfile(_ requested: Int, from previous: Int, revision: Int) {
        guard canSelectProfile, let baseline = snapshot, baseline.profile == previous, self.revision == revision,
              previous != requested, Item.sdrProfiles[requested] != nil else { return }
        let epoch = generation
        profileBusy = true
        profileWorker = Task {
            defer {
                if generation == epoch {
                    profileBusy = false
                    profileWorker = nil
                    self.revision += 1
                }
            }
            do {
                try Task.checkCancellation()
                let result = try await device.selectProfile(requested, on: baseline)
                guard generation == epoch else { return }
                guard result.target == baseline.target, result.displayID == baseline.displayID else {
                    throw MonitorError.connectionChanged
                }
                guard result.profile == requested else { throw MonitorError.updateNotConfirmed }
                snapshot = result
                failed.removeAll()
                problem = nil
            } catch {
                guard generation == epoch else { return }
                if let reason = error as? MonitorError,
                   [.connectionChanged, .ambiguousTarget, .targetMissing, .serviceUnavailable].contains(reason) {
                    disconnect()
                    problem = reason
                    return
                }
                profileFailed = true
                snapshot?.profile = nil
                for level in [Level.brightness, .contrast] {
                    snapshot?.levels[level] = nil
                    snapshot?.restrictions[level] = "Refresh SmartImage"
                }
            }
        }
    }

    package func freshBrightness() async throws -> Int {
        try await shortcut(percent: nil)
    }

    package func setBrightnessAndConfirm(_ percent: Int) async throws -> Int {
        guard (0...100).contains(percent) else { throw MonitorError.outOfRange }
        return try await shortcut(percent: percent)
    }

    private func shortcut(percent: Int?) async throws -> Int {
        guard !profileBusy, !shortcutBusy, workers.isEmpty, !lightingBusy else { throw MonitorError.busy }
        poll?.cancel()
        refreshing = false
        let epoch = generation
        shortcutBusy = true
        defer { if generation == epoch { shortcutBusy = false } }
        do {
            let fresh = try await device.poll()
            try Task.checkCancellation()
            guard generation == epoch else { throw MonitorError.connectionChanged }
            if snapshot?.target != fresh.target || snapshot?.displayID != fresh.displayID {
                lighting = nil
                lightingFailed = false
            }
            snapshot = fresh
            profileFailed = false
            revision += 1
            problem = nil
            failed.removeAll()
            guard let current = fresh.levels[.brightness] else { throw MonitorError.invalidReply }
            guard let percent else { return current }
            guard fresh.restrictions[.brightness] == nil else { throw MonitorError.unsafeBaseline }
            let confirmed = try await device.change(.brightness, by: .absolute(percent), on: fresh)
            guard generation == epoch else { throw MonitorError.connectionChanged }
            guard confirmed == percent else { throw MonitorError.updateNotConfirmed }
            snapshot?.levels[.brightness] = confirmed
            return confirmed
        } catch {
            if generation == epoch {
                snapshot?.levels[.brightness] = nil
                failed.insert(.brightness)
            }
            throw error
        }
    }

    package func loadLighting(force: Bool = false) {
        guard force || (lighting == nil && !lightingFailed) else { return }
        updateLighting(nil)
    }

    package func changeLighting(_ change: LightingChange, from baseline: AmbiglowSnapshot) {
        guard supportsLightingEdits, baseline == lighting, change.allowed(on: baseline) else { return }
        updateLighting(change)
    }

    private func updateLighting(_ change: LightingChange?) {
        guard let snapshot, !refreshing, !profileBusy, !lightingBusy, !shortcutBusy else { return }
        let epoch = generation
        let baseline = lighting
        lightingBusy = true
        lightingFailed = false
        // The menu can close during a change. Finish readback independently of either view.
        lightingWorker = Task {
            defer {
                if generation == epoch {
                    lightingBusy = false
                    lightingWorker = nil
                }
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
                guard generation == epoch else { return }
                lighting = result
            } catch {
                guard generation == epoch else { return }
                lighting = nil
                lightingFailed = true
            }
        }
    }

    package func change(_ change: DetailChange, baseline: Readouts, revision: Int) async throws -> Readouts {
        guard !profileBusy, !detailBusy else { throw MonitorError.busy }
        guard let snapshot, self.revision == revision else { throw MonitorError.connectionChanged }
        let epoch = generation
        detailBusy = true
        defer { if generation == epoch { detailBusy = false } }
        let updated = try await device.apply(change, baseline: baseline, on: snapshot)
        guard self.revision == revision else { throw MonitorError.connectionChanged }
        var readings = baseline.values
        readings[change.item] = updated
        return Readouts(values: readings, lighting: baseline.lighting)
    }
}
