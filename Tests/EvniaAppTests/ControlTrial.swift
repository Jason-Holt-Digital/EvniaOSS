#if DEBUG
import AppIntents
import CDisplay
import Darwin
import Foundation
import Testing
@testable import EvniaApp
@testable import EvniaKit

private enum Trial: String, CaseIterable {
    case brightness = "brightness-100-99-100"
    case contrast = "contrast-50-49-50"
    case volume = "volume-50-49-50"
    case mute = "mute-2-1-2"
    case sharpness = "sharpness-5-4-5"
    case indicator = "indicator-2-1-2"
    case notice = "notice-0-2-0"

    var page: DetailPage {
        switch self {
        case .brightness, .contrast, .sharpness: .picture
        case .mute, .volume: .audio
        case .indicator, .notice: .menus
        }
    }

    func expected(temporary: Bool) -> [Int] {
        var result = [100, 50, 50, 31, 0x2215]
        switch page {
        case .picture: result += [5, 0]
        case .audio: result += [2, 0, 2]
        default: result += [2, 0, 2, 50, 50, 0, 2]
        }
        if temporary {
            switch self {
            case .brightness: result[0] = 99
            case .contrast: result[1] = 49
            case .volume: result[2] = 49
            case .mute: result[5] = 1
            case .sharpness: result[5] = 4
            case .indicator: result[5] = 1
            case .notice: result[6] = 2
            }
        }
        return result
    }

    var items: [Item] {
        switch page {
        case .picture: [.sharpness, .smartContrast]
        case .audio: [.mute, .multiView, .audioSource]
        default: [.led, .resolutionNotice, .language, .menuX, .menuY, .transparency, .timeout]
        }
    }

    func detail(temporary: Bool) -> DetailChange? {
        switch self {
        case .sharpness: .sharpness(temporary ? 4 : 5)
        case .mute: .mute(temporary)
        case .indicator: .indicator(temporary ? 1 : 2)
        case .notice: .resolutionNotice(temporary)
        default: nil
        }
    }
}

private actor Pinned: PanelDevice {
    let device: any PanelDevice
    let initial: PanelSnapshot
    var lost = false

    init(_ device: any PanelDevice, initial: PanelSnapshot) {
        self.device = device
        self.initial = initial
    }

    private func checked<T: Sendable>(_ operation: () async throws -> T) async throws -> T {
        guard !lost else { throw MonitorError.connectionChanged }
        do { return try await operation() } catch {
            if case .disconnected = OperationFailure(error) { lost = true }
            throw error
        }
    }

    nonisolated var supportsLightingEdits: Bool { false }

    func poll() async throws -> PanelSnapshot {
        let fresh = try await checked { try await device.poll() }
        guard fresh.target == initial.target && fresh.displayID == initial.displayID else {
            lost = true
            throw MonitorError.connectionChanged
        }
        guard fresh.input == 0x2215, fresh.profile == 31, fresh.levelAvailability.isEmpty else {
            throw MonitorError.unsafeBaseline
        }
        return fresh
    }

    func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) async throws -> Int {
        try await checked { try await device.change(level, by: edit, on: snapshot) }
    }

    func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        try await checked { try await device.details(page, on: snapshot) }
    }

    func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        try await checked { try await device.apply(change, baseline: baseline, on: snapshot) }
    }

    func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        throw MonitorError.unsupported
    }

    func setRear(
        _ change: LightingChange, baseline: AmbiglowSnapshot,
        on snapshot: PanelSnapshot
    ) async throws -> AmbiglowSnapshot {
        throw MonitorError.unsupported
    }
}

@MainActor
private final class Check {
    enum Outcome: Equatable { case passed, before, recovered, unconfirmed }
    let model: PanelModel
    let trial: Trial
    var lines: [String] = []
    let cancelled: () -> Bool

    init(_ trial: Trial, device: any PanelDevice, initial: PanelSnapshot, cancelled: @escaping () -> Bool) {
        self.trial = trial
        self.model = PanelModel(device: Pinned(device, initial: initial))
        self.cancelled = cancelled
    }

    func sample(_ phase: String) async throws -> ([Int], Readouts) {
        let brightness = try await model.freshBrightness()
        let data = try await model.details(trial.page)
        guard let snapshot = model.snapshot, let contrast = snapshot.levels[.contrast],
            let volume = snapshot.levels[.volume], let profile = snapshot.profile, let input = snapshot.input
        else { throw MonitorError.invalidReply }
        let values = [brightness, contrast, volume, profile, Int(input)] + trial.items.compactMap { data[$0] }
        lines.append("\(phase): \(values)")
        return (values, data)
    }

    func send(temporary: Bool, baseline: Readouts) async throws {
        if let change = trial.detail(temporary: temporary) {
            let confirmed = try await model.change(change, baseline: baseline, revision: model.revision)
            lines.append("Detail handler confirmed \(confirmed[change.item] ?? -1)")
        } else if trial == .brightness {
            let requested = temporary ? 99 : 100
            #if EVNIA_VERIFY
            let action = SetEvniaBrightness()
            action.percent = requested
            guard try await action.perform().value == requested else { throw MonitorError.updateNotConfirmed }
            #else
            guard try await model.setBrightnessAndConfirm(requested) == requested else { throw MonitorError.updateNotConfirmed }
            #endif
            lines.append("Brightness handler confirmed \(requested)")
        } else {
            let level: Level = trial == .volume ? .volume : .contrast
            let requested = temporary ? 49 : 50
            model.set(level, to: requested)
            while model.pending(level) { try? await Task.sleep(for: .milliseconds(5)) }
            guard model.value(level) == requested else { throw MonitorError.updateNotConfirmed }
            lines.append("Queued slider handler confirmed \(requested)")
        }
    }

    func run() async -> Outcome {
        let original = trial.expected(temporary: false)
        let changed = trial.expected(temporary: true)
        let baseline: Readouts
        do {
            let first = try await sample("baseline 1")
            let second = try await sample("baseline 2")
            guard first.0 == original, second.0 == original, first.1.values == second.1.values,
                !cancelled(), !Task.isCancelled
            else { return .before }
            baseline = second.1
        } catch {
            lines.append("Baseline refused: \(error)")
            return .before
        }
        var clean = true
        var temporary: Readouts?
        do {
            try await send(temporary: true, baseline: baseline)
            if cancelled() || Task.isCancelled { throw CancellationError() }
            let result = try await sample("temporary")
            guard result.0 == changed else { throw MonitorError.updateNotConfirmed }
            temporary = result.1
        } catch {
            clean = false
            lines.append("Temporary inconclusive: \(error)")
        }
        // A cancelled or failed acknowledgement may still leave a changed monitor.
        // Recovery outlives that cancellation and requires the same target and safe coupled values.
        return await Task { @MainActor in
            do {
                if temporary == nil {
                    let state = try await sample("recovery preflight")
                    guard state.0 == changed || state.0 == original else { throw MonitorError.unsafeBaseline }
                    if state.0 == changed { temporary = state.1 }
                }
                if let temporary {
                    do { try await send(temporary: false, baseline: temporary) } catch {
                        clean = false
                        lines.append("Restore acknowledgement uncertain: \(error)")
                    }
                }
                let first = try await sample("restored 1")
                let second = try await sample("restored 2")
                guard first.0 == original, second.0 == original,
                    first.1.values == baseline.values, second.1.values == baseline.values
                else { throw MonitorError.restoreUnconfirmed }
                return clean && !cancelled() ? .passed : .recovered
            } catch {
                lines.append("RESTORATION UNCONFIRMED: \(error)")
                return .unconfirmed
            }
        }.value
    }
}

#if EVNIA_VERIFY
@MainActor @Test func authorizedDeviceCheck() async throws {
    let selection = ProcessInfo.processInfo.environment["EVNIA_SINGLE_TRIAL"] ?? ""
    guard let trial = Trial(rawValue: selection), watchForInterruption() else { throw MonitorError.unsafeBaseline }
    let lock = open(
        "/tmp/evnia-phlc461-rear-brightness.lock",
        O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw MonitorError.busy }
    defer { close(lock) }
    let device = Evnia.shared
    let first = try await device.poll()
    let check = Check(trial, device: device, initial: first, cancelled: { interrupted() })
    EvniaBrightnessActions.register(model: check.model)
    defer { EvniaBrightnessActions.registered = nil }
    let outcome = await check.run()
    print("Trial: \(selection) / \(outcome)")
    for line in check.lines { print(line) }
    #expect(outcome == .passed)
}
#endif

private actor Fixture: PanelDevice {
    enum Fault: CaseIterable { case none, cancelled, uncertain, disconnect, ignoredRestore, badBaseline }
    var state = PanelSnapshot(simulatedID: 8, levels: [.brightness: 100, .contrast: 50, .volume: 50], input: 0x2215)
    let monitor: SimulatedMonitor
    let simulated: Evnia
    let fault: Fault
    var changes = 0

    init(_ fault: Fault) {
        self.fault = fault
        let monitor = SimulatedMonitor()
        self.monitor = monitor
        simulated = Evnia(simulating: monitor)
        state.profile = 31
        if fault == .badBaseline { state.levels[.volume] = 51 }
    }

    func poll() -> PanelSnapshot {
        if fault == .disconnect && changes > 0 {
            return PanelSnapshot(simulatedID: 9, levels: state.levels, input: state.input)
        }
        return state
    }

    func response() throws {
        if changes == 1 && fault == .uncertain { throw MonitorError.updateNotConfirmed }
        if changes == 1 && fault == .cancelled { throw CancellationError() }
    }

    func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) throws -> Int {
        changes += 1
        let value = edit.applying(to: state.levels[level] ?? 0)
        if changes < 2 || fault != .ignoredRestore { state.levels[level] = value }
        try response()
        return value
    }

    func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        try await simulated.details(page, on: simulated.poll())
    }

    func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        changes += 1
        let code = change.item.rawValue
        let before = monitor[code: code]
        let result = try await simulated.apply(change, baseline: baseline, on: simulated.poll())
        if changes >= 2 && fault == .ignoredRestore { monitor[code: code] = before }
        try response()
        return result
    }

    nonisolated var supportsLightingEdits: Bool { false }

    func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        throw MonitorError.unsupported
    }

    func setRear(
        _ change: LightingChange, baseline: AmbiglowSnapshot,
        on snapshot: PanelSnapshot
    ) async throws -> AmbiglowSnapshot {
        throw MonitorError.unsupported
    }
}

@MainActor @Test(.serialized, arguments: Trial.allCases, Fixture.Fault.allCases)
private func controlRecovery(_ trial: Trial, _ fault: Fixture.Fault) async {
    let device = Fixture(fault)
    let check = Check(trial, device: device, initial: await device.poll(), cancelled: { false })
    #if EVNIA_VERIFY
    if trial == .brightness { EvniaBrightnessActions.register(model: check.model) }
    defer { if trial == .brightness { EvniaBrightnessActions.registered = nil } }
    #endif
    let result = await check.run()
    let expected: Check.Outcome =
        switch fault {
        case .none: .passed
        case .badBaseline: .before
        case .disconnect, .ignoredRestore: .unconfirmed
        case .uncertain, .cancelled: .recovered
        }
    #expect(result == expected)
    #expect(await device.changes == (fault == .badBaseline ? 0 : fault == .disconnect ? 1 : 2))
}
#endif
