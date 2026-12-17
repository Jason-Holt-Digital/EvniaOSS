import AppKit
@testable import EvniaKit
import Testing
@testable import EvniaApp

private actor Monitor: PanelDevice {
    nonisolated let supportsLightingEdits = true
    var edits: [Edit] = []
    let fail: (any Error)?
    var brightness = 100
    var profile = 31
    var profiles: [Int] = []
    func useProfile(_ value: Int) { profile = value }

    func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        profiles.append(requested)
        try await Task.sleep(for: .milliseconds(50))
        if let fail { throw fail }
        guard snapshot.profile == profile else { throw ChangeFailure.refused(.staleBaseline) }
        profile = requested
        brightness = requested == 8 ? 35 : 80
        return poll()
    }
    var locked = false
    func lock() { locked = true }
    #if DEBUG
    let simulated = Evnia(simulating: SimulatedMonitor())
    var reads = 0
    var changes = 0
    // Each Effect keeps its own parameters, so switching back restores what it showed before.
    var lighting = AmbiglowSnapshot(mode: .starryNight, color: .blue, brightness: .brightest, speed: .low)
    var savedLighting: [AmbiglowMode: AmbiglowSnapshot] = [
        .colorShift: AmbiglowSnapshot(mode: .colorShift, color: .rainbow, brightness: .brighter, speed: .high)
    ]
    func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        reads += 1
        if page == .lighting { return Readouts(values: [:], lighting: lighting) }
        return try await simulated.details(page, on: simulated.poll())
    }

    func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot,
                 on snapshot: PanelSnapshot) async throws -> AmbiglowSnapshot {
        changes += 1
        if let fail { throw fail }
        guard lighting == baseline, change.allowed(on: lighting) else { throw ChangeFailure.refused(.staleBaseline) }
        switch change {
        case .effect(let mode):
            savedLighting[lighting.mode] = lighting
            lighting = savedLighting[mode] ?? AmbiglowSnapshot(
                mode: mode, color: AmbiglowItem.color.isAvailable(in: mode) ? .blue : nil,
                brightness: AmbiglowItem.brightness.isAvailable(in: mode) ? .brightest : nil,
                speed: AmbiglowItem.speed.isAvailable(in: mode) ? .low : nil)
        case .color(let value):
            lighting = AmbiglowSnapshot(mode: lighting.mode, color: value, brightness: lighting.brightness, speed: lighting.speed)
        case .speed(let value):
            lighting = AmbiglowSnapshot(mode: lighting.mode, color: lighting.color, brightness: lighting.brightness, speed: value)
        case .brightness(let value):
            lighting = AmbiglowSnapshot(mode: lighting.mode, color: lighting.color, brightness: value, speed: lighting.speed)
        }
        return lighting
    }
    var applied: [Item] = []
    func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        applied.append(change.item)
        try await Task.sleep(for: .milliseconds(50))
        if let fail { throw fail }
        return try await simulated.apply(change, baseline: baseline, on: simulated.poll())
    }

    func changeLightsElsewhere(color: AmbiglowColor) {
        lighting = AmbiglowSnapshot(mode: lighting.mode, color: color, brightness: lighting.brightness, speed: lighting.speed)
    }

    func changeSettingElsewhere(_ change: DetailChange, on page: DetailPage) async throws {
        let panel = try await simulated.poll()
        _ = try await simulated.apply(change, baseline: simulated.details(page, on: panel), on: panel)
    }
    #endif
    init(fail: MonitorError? = nil) { self.fail = fail }
    init(failure: ChangeFailure) { fail = failure }

    func poll() -> PanelSnapshot {
        var result = PanelSnapshot(simulatedID: 27, levels: [.brightness: brightness, .contrast: 50, .volume: 0], input: 0x2215)
        result.profile = profile
        if profile == 14 { result.levelAvailability[.contrast] = .locked(.easyRead) }
        if locked { result.levelAvailability[.brightness] = .locked(.smartMBR) }
        return result
    }

    func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) async throws -> Int {
        edits.append(edit)
        if let fail { throw fail }
        try await Task.sleep(for: .milliseconds(50))
        let updated = edit.applying(to: snapshot.levels[level] ?? 0)
        if level == .brightness { brightness = updated }
        return updated
    }
}

@MainActor
struct HostTests {
    @Test func shortcutModelConfirmsAndRefusesCompetingOrLockedChanges() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        #expect(try await model.freshBrightness() == 100)
        #expect(try await model.setBrightnessAndConfirm(28) == 28)
        #expect(try await model.freshBrightness() == 28)
        model.set(.brightness, to: 35)
        await #expect(throws: MonitorError.busy) { try await model.setBrightnessAndConfirm(1) }
        try await settle(model)
        await device.lock()
        await #expect(throws: ChangeFailure.refused(.notAllowed)) { try await model.setBrightnessAndConfirm(50) }
        #expect(try await model.freshBrightness() == 35)
        #expect(!model.adjustBrightness(displayID: 27, step: 1))
        #expect(await device.edits == [.absolute(28), .absolute(35)])
    }

    private func settle(_ model: PanelModel) async throws {
        let deadline = ContinuousClock.now + .seconds(2)
        while MonitorOperation.allCases.contains(where: model.isRunning) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    @Test func profileRefreshesLevelsAndBlocksRaces() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        let revision = model.revision
        model.set(.brightness, to: 62)
        model.selectProfile(8, from: 31, revision: revision)
        try await settle(model)
        #expect(await device.profiles.isEmpty)
        model.selectProfile(8, from: 31, revision: revision)
        #expect(model.isRunning(.profile) && !model.canSelectProfile && model.readyID == nil)
        model.set(.contrast, to: 25)
        #expect(!model.adjustBrightness(displayID: 27, step: 1))
        await #expect(throws: MonitorError.busy) { try await model.setBrightnessAndConfirm(75) }
        model.selectProfile(14, from: 31, revision: revision)
        model.refresh()
        try await settle(model)
        #expect(model.value(.brightness) == 35 && model.snapshot?.profile == 8)
        #expect(await device.profiles == [8])
        model.selectProfile(14, from: 8, revision: revision)
        #expect(!model.isRunning(.profile))
        model.selectProfile(14, from: 8, revision: model.revision)
        try await settle(model)
        #expect(model.snapshot?.availability(.contrast) == .locked(.easyRead) && Lock.easyRead.label == "EasyRead")
        model.set(.contrast, to: 20)
        #expect(!model.pending(.contrast))
        #expect(await device.edits == [.absolute(62)])
        await device.lock()
        model.selectProfile(31, from: 14, revision: model.revision)
        try await settle(model)
        #expect(model.snapshot?.availability(.brightness) == .locked(.smartMBR) && model.readyID == nil)
        #expect(Lock.smartMBR.label == "Smart MBR")
        #expect(model.snapshot?.availability(.contrast) == .editable)
    }

    @Test func profileFailureInvalidatesOnlyDependentSettings() async throws {
        let device = Monitor(fail: .updateNotConfirmed)
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        model.selectProfile(8, from: 31, revision: model.revision)
        try await settle(model)
        #expect(model.notice(.profile) == .couldNotConfirm && !model.canSelectProfile && model.readyID == nil)
        #expect(model.value(.brightness) == nil && model.value(.contrast) == nil)
        #expect(model.unavailableLabel(.brightness) == "Refresh SmartImage" && model.unavailableLabel(.volume) == "Unavailable")
        #expect(model.value(.volume) == 0 && model.inputName == "USB-C 1")
        #expect(await device.profiles == [8])
        model.refresh()
        try await settle(model)
        #expect(model.canSelectProfile && model.notice(.profile) == nil)
    }

    @Test func profileRefusesHDRStaleAndDisconnectedTransitions() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        await device.useProfile(32)
        model.refresh()
        try await settle(model)
        #expect(!model.canSelectProfile)
        model.selectProfile(8, from: 32, revision: model.revision)
        #expect(!model.isRunning(.profile))
        await device.useProfile(31)
        model.refresh()
        try await settle(model)
        for value in [31, 32, 0xE2, 0xE2A042] {
            model.selectProfile(value, from: 31, revision: model.revision)
        }
        #expect(!model.isRunning(.profile))
        #expect(await device.profiles.isEmpty)
        model.selectProfile(8, from: 31, revision: model.revision)
        model.disconnect()
        try await settle(model)
        #expect(model.snapshot == nil && !model.isRunning(.profile) && model.readyID == nil)
    }

    #if DEBUG
    @Test func lightingIsSharedAndPresetsAreIndependent() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        #expect(await device.reads == 0)
        model.loadLighting()
        model.loadLighting()
        try await settle(model)
        let original = try #require(model.lighting)
        #expect(await device.reads == 1)
        #expect(await device.changes == 0)
        model.changeLighting(.color(.azure), from: original)
        model.changeLighting(.speed(.normal), from: original)
        try await settle(model)
        let azure = try #require(model.lighting)
        #expect(azure.color == .azure && azure.speed == .low)
        model.changeLighting(.speed(.normal), from: original)
        #expect(await device.changes == 1)
        model.changeLighting(.effect(.colorShift), from: azure)
        try await settle(model)
        let other = try #require(model.lighting)
        #expect(other.mode == .colorShift && other.speed == .high)
        model.changeLighting(.color(.blue), from: azure)
        #expect(await device.changes == 2)
        model.changeLighting(.effect(.starryNight), from: other)
        try await settle(model)
        #expect(model.lighting == azure)
        model.loadLighting(force: true)
        model.disconnect()
        try await settle(model)
        #expect(model.lighting == nil && !model.isRunning(.lighting))
        #expect(await device.changes == 3)
    }

    @Test func unconfirmedLightsRequireRefreshWithoutBreakingDailyControls() async throws {
        let device = Monitor(fail: .updateNotConfirmed)
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        model.loadLighting()
        try await settle(model)
        let original = try #require(model.lighting)
        model.changeLighting(.brightness(.bright), from: original)
        try await settle(model)
        #expect(model.lighting == nil && model.notice(.lighting) == .couldNotConfirm)
        #expect(model.readyID == 27 && model.value(.contrast) == 50)
        model.loadLighting()
        #expect(!model.isRunning(.lighting))
        model.loadLighting(force: true)
        try await settle(model)
        #expect(model.lighting == original && model.notice(.lighting) == nil)
        #expect(await device.changes == 1)
    }

    @Test func settingChangesDoNotOverlapRefreshOrShortcuts() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        let baseline = try await model.details(.audio)
        let stale = model.revision
        model.refresh()
        await #expect(throws: OperationFailure.refused(nil)) { try await model.change(.mute(true), baseline: baseline, revision: stale) }
        try await settle(model)
        let revision = model.revision
        let saving = Task { try await model.change(.mute(true), baseline: baseline, revision: revision) }
        let deadline = ContinuousClock.now + .seconds(2)
        while !model.isRunning(.setting) {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(1))
        }
        model.refresh()
        #expect(!model.isRunning(.refresh))
        await #expect(throws: MonitorError.busy) { try await model.freshBrightness() }
        _ = try await saving.value
        #expect(model.revision == revision)
        #expect(await device.applied == [.mute])
    }
    @Test func refusedChangesKeepTheLastReadingAndSayNotChanged() async throws {
        let device = Monitor(failure: ChangeFailure.refused(.staleBaseline))
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        model.set(.contrast, to: 20)
        try await settle(model)
        #expect(model.value(.contrast) == 50 && model.notice(.level(.contrast)) == .notChanged)
        #expect(model.unavailableLabel(.contrast) == "Unavailable")
        model.selectProfile(8, from: 31, revision: model.revision)
        try await settle(model)
        #expect(model.snapshot?.profile == 31 && model.notice(.profile) == .notChanged && model.canSelectProfile)
        await #expect(throws: ChangeFailure.refused(.staleBaseline)) { try await model.setBrightnessAndConfirm(60) }
        #expect(model.value(.brightness) == 100 && model.notice(.level(.brightness)) == .notChanged)
        #expect(model.readyID == 27)
        model.set(.contrast, to: 30)
        #expect(model.notice(.level(.contrast)) == nil)
    }

    @Test func unconfirmedLevelsSayCouldNotConfirm() async throws {
        let model = PanelModel(device: Monitor(failure: ChangeFailure.unconfirmed(.updateNotConfirmed)))
        model.refresh()
        try await settle(model)
        model.set(.contrast, to: 20)
        try await settle(model)
        #expect(model.value(.contrast) == nil && model.notice(.level(.contrast)) == .couldNotConfirm)
        #expect(model.unavailableLabel(.contrast) == "Couldn’t confirm. Refresh.")
    }

    @Test(arguments: [MonitorOperation.lighting, .shortcut, .setting])
    func aMonitorThatDropsOutMidChangeShowsDisconnected(_ operation: MonitorOperation) async throws {
        let device = Monitor(failure: ChangeFailure.unconfirmed(.connectionChanged))
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        switch operation {
        case .lighting:
            model.loadLighting()
            try await settle(model)
            model.changeLighting(.color(.blue), from: try #require(model.lighting))
            try await settle(model)
        case .shortcut:
            await #expect(throws: ChangeFailure.unconfirmed(.connectionChanged)) { try await model.setBrightnessAndConfirm(60) }
        default:
            let baseline = try await model.details(.audio)
            await #expect(throws: OperationFailure.disconnected(.connectionChanged)) {
                try await model.change(.mute(true), baseline: baseline, revision: model.revision)
            }
        }
        #expect(model.snapshot == nil && model.problem == .targetMissing && model.lighting == nil)
    }
    @Test func aStaleSmartImageRefusalReadsAgainSoTheNextChangeWorks() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        await device.useProfile(8)
        model.selectProfile(14, from: 31, revision: model.revision)
        try await settle(model)
        #expect(model.notice(.profile) == .notChanged && model.snapshot?.profile == 8)
        model.selectProfile(14, from: 8, revision: model.revision)
        try await settle(model)
        #expect(model.snapshot?.profile == 14 && model.notice(.profile) == nil)
        #expect(await device.profiles == [14, 14])
    }

    @Test func aStaleAmbiglowRefusalReadsAgainSoTheNextChangeWorks() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        model.loadLighting()
        try await settle(model)
        let seen = try #require(model.lighting)
        await device.changeLightsElsewhere(color: .azure)
        model.changeLighting(.speed(.normal), from: seen)
        try await settle(model)
        let fresh = try #require(model.lighting)
        #expect(model.notice(.lighting) == .notChanged && fresh.color == .azure && fresh.speed == seen.speed)
        model.changeLighting(.speed(.normal), from: fresh)
        try await settle(model)
        #expect(model.lighting?.speed == .normal && model.notice(.lighting) == nil)
    }

    @Test func aStaleSettingRefusalReadsAgainSoTheNextChangeWorks() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        let seen = try await model.details(.picture)
        try await device.changeSettingElsewhere(.sharpness(3), on: .picture)
        await #expect(throws: OperationFailure.refused(.staleBaseline)) {
            try await model.change(.sharpness(7), baseline: seen, revision: model.revision)
        }
        let fresh = try await model.details(.picture)
        #expect(fresh[.sharpness] == 3)
        let updated = try await model.change(.sharpness(7), baseline: fresh, revision: model.revision)
        #expect(updated[.sharpness] == 7)
    }
    #endif

    @Test func keyEventsReachOnlyReadyHardware() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        let keys = KeySettings(model: model, defaults: nil, system: .init(
            trusted: { true }, focusedDisplay: { 27 }, install: { _ in {} }
        ))
        #expect(!keys.enabled)
        #expect(keys.router.status == .off)
        keys.enabled = true
        #expect(try !keys.router.send(0x020A00))
        model.refresh()
        try await settle(model)
        #expect(model.readyID == 27)
        #expect(model.inputName == "USB-C 1")
        #expect(model.value(.volume) == 0)
        #expect(try keys.router.send(0x020A00))
        #expect(try keys.router.send(0x030A00))
        #expect(try keys.router.send(0x030A01))
        #expect(model.value(.brightness) == 90)
        try await settle(model)
        #expect(await device.edits == [.delta(-10)])
        #expect(model.value(.brightness) == 90)
        model.disconnect()
        #expect(try !keys.router.send(0x030A01))
        keys.enabled = false
        #expect(keys.router.status == .off)
    }

    @Test func deniedPermissionDoesNotInstall() {
        let keys = KeySettings(model: PanelModel(device: Monitor()), defaults: nil,
                               system: .init(trusted: { false }, focusedDisplay: { nil },
                                   install: { _ in Issue.record("Unexpected tap"); return nil }))
        keys.enabled = true
        #expect(keys.status == .needsAccessibility)
    }

    @Test func burstsClampingAndDisconnect() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        for value in 1...40 { model.set(.volume, to: value) }
        model.set(.volume, to: 150)
        #expect(model.value(.volume) == 40)
        try await settle(model)
        #expect(await device.edits == [.absolute(40)])
        model.set(.contrast, to: 23)
        model.disconnect()
        model.refresh()
        try await settle(model)
        #expect(await device.edits == [.absolute(40)])
        #expect(model.value(.contrast) == 50)
    }

    @Test func overlappingEditsKeepLastTarget() async throws {
        let device = Monitor()
        let model = PanelModel(device: device)
        model.refresh()
        try await settle(model)
        model.set(.volume, to: 44)
        let deadline = ContinuousClock.now + .seconds(2)
        while await device.edits.isEmpty {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(5))
        }
        model.set(.volume, to: 13)
        model.set(.volume, to: 11)
        #expect(model.value(.volume) == 11)
        try await settle(model)
        #expect(await device.edits == [.absolute(44), .absolute(11)])
        #expect(model.value(.volume) == 11)
    }

    @Test(arguments: [MonitorError.updateNotConfirmed, .connectionChanged])
    func failedAdjustmentRejectsFutureKeys(reason: MonitorError) async throws {
        let model = PanelModel(device: Monitor(fail: reason))
        model.refresh()
        try await settle(model)
        model.set(.brightness, to: 90)
        try await settle(model)
        #expect(model.readyID == nil)
        #expect(!model.adjustBrightness(displayID: 27, step: 1))
        #expect(model.value(.brightness) == nil)
        #expect((model.snapshot == nil) == (reason == .connectionChanged))
    }
}
