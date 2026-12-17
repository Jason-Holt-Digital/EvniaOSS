import Testing

@testable import EvniaKit

private func sample(_ item: Item, _ value: UInt16, _ max: UInt16) -> Reading {
    let bytes: [UInt8] = [
        0x6E, 0x88, 2, 0, item.extended ? 0xE2 : item.code, 0,
        UInt8(max >> 8), UInt8(truncatingIfNeeded: max),
        UInt8(value >> 8), UInt8(truncatingIfNeeded: value),
    ]
    return Reading(current: value, maximum: max, reply: bytes + [bytes.reduce(0x50, ^)])
}

@Test func noDisruptiveRequestsInSections() {
    let items = Set(DetailPage.allCases.flatMap(\.items))
    for item in items {
        let frame = DDC.query(detail: item)
        #expect(frame[1] == 1)
        #expect(frame.reduce(0x6E ^ 0x51, ^) == 0)
        #expect(![0x04, 0x05, 0x08, 0x0B, 0x0C, 0xD6, 0xA4, 0xF6, 0xE2A038, 0xE2A042].contains(item.rawValue))
    }
    #expect(DDC.query(detail: .mbr) == [0x84, 1, 0xE2, 0xA0, 2, 0xFA])
    #expect(DDC.query(detail: .kvm) == [0x84, 1, 0xE2, 0xA0, 0x15, 0xED])
    #expect(DDC.query(detail: .adaptiveSync) == [0x84, 1, 0xE2, 0xA0, 0x40, 0xB8])
}

@Test func refusesSurprisingMuteValuesAndLockedChanges() {
    for current: UInt16 in [0, 3, 0x0102, 0x0201] {
        let baseline = Readouts(values: [.mute: sample(.mute, current, 2)], lighting: nil)
        #expect(throws: Refusal.staleBaseline) {
            try DetailChange.mute(true).value(baseline: baseline, fresh: baseline)
        }
    }
    let baseline = Readouts(
        values: [
            .mute: sample(.mute, 2, 2), .sharpness: sample(.sharpness, 5, 10),
            .profile: sample(.profile, 32, 31), .response: sample(.response, 0, 3),
            .multiView: sample(.multiView, 0x200, 0x200),
        ], lighting: nil)
    #expect(throws: Refusal.notAllowed) { try DetailChange.sharpness(4).value(baseline: baseline, fresh: baseline) }
    #expect(throws: Refusal.notAllowed) { try DetailChange.response(2).value(baseline: baseline, fresh: baseline) }
}

private let editableChanges: [DetailChange] = [
    .mute(true), .sharpness(6), .indicator(0), .resolutionNotice(true), .response(3), .transparency(2),
    .timeout(4), .smartContrast(true), .sRGB(true), .temperature(4), .crosshair(1), .shadowBoost(3),
]

/// Readings across every condition a setting guard depends on, with and without the settings themselves.
private let availabilityGrid: [Readouts] = {
    let settings: [Item: Reading] = [
        .sharpness: sample(.sharpness, 5, 10), .smartContrast: sample(.smartContrast, 0, 255),
        .colorSpace: sample(.colorSpace, 0, 1), .response: sample(.response, 0, 3), .crosshair: sample(.crosshair, 0, 2),
        .shadows: sample(.shadows, 0, 3), .mute: sample(.mute, 2, 2), .led: sample(.led, 2, 4),
        .resolutionNotice: sample(.resolutionNotice, 0, 2), .transparency: sample(.transparency, 0, 4),
        .timeout: sample(.timeout, 2, 4),
    ]
    var grid: [Readouts] = []
    for profile: UInt16? in [nil, 0, 11, 14, 31, 32] {
        for multiView: UInt16? in [nil, 0, 0x100] {
            for sniper: UInt16? in [nil, 0, 1] {
                for mbr: UInt16? in [nil, 0, 5] {
                    for temperature: UInt16 in [5, 11] {
                        var values: [Item: Reading] = [:]
                        if let profile { values[.profile] = sample(.profile, profile, 31) }
                        if let multiView { values[.multiView] = sample(.multiView, multiView, 0x200) }
                        if let sniper { values[.sniper] = sample(.sniper, sniper, 2) }
                        if let mbr { values[.mbr] = sample(.mbr, mbr, 20) }
                        grid.append(Readouts(values: values, lighting: nil))
                        values.merge(settings) { $1 }
                        values[.temperature] = sample(.temperature, temperature, 13)
                        grid.append(Readouts(values: values, lighting: nil))
                    }
                }
            }
        }
    }
    return grid
}()

@Test func availabilityMatchesTheControlsAllControlsOffered() {
    // An independent copy of the editability rules, so availability cannot drift from what the controls offer.
    func offered(_ item: Item, _ data: Readouts) -> Bool {
        let colorEditable = data.isSDR && data[.profile] != 11 && data[.profile] != 14
        guard let raw = data[item] else { return false }
        switch item {
        case .sharpness, .shadows: return data.isSDR
        case .smartContrast: return data.isSDR && data[.multiView] == 0 && data[.sniper] == 0 && data[.mbr] == 0
        case .temperature: return colorEditable && DetailChange.temperatures.contains(raw)
        case .colorSpace: return colorEditable
        case .response, .crosshair: return data[.multiView] == 0
        case .mute, .led, .resolutionNotice, .transparency, .timeout: return true
        default: return false
        }
    }
    let items = Set(DetailPage.allCases.flatMap(\.items))
    for data in availabilityGrid {
        for item in items {
            #expect((data.availability(item) == .editable) == offered(item, data), "\(item) with \(data.values)")
        }
    }
}

@Test func availabilityNamesTheLock() {
    func data(_ values: [Item: Reading]) -> Readouts {
        var all: [Item: Reading] = [
            .profile: sample(.profile, 31, 31), .multiView: sample(.multiView, 0, 0x200), .sniper: sample(.sniper, 0, 2),
            .mbr: sample(.mbr, 0, 20), .sharpness: sample(.sharpness, 5, 10), .smartContrast: sample(.smartContrast, 0, 255),
            .colorSpace: sample(.colorSpace, 0, 1), .temperature: sample(.temperature, 5, 13),
            .response: sample(.response, 0, 3), .crosshair: sample(.crosshair, 0, 2), .shadows: sample(.shadows, 0, 3),
        ]
        all.merge(values) { $1 }
        return Readouts(values: all, lighting: nil)
    }
    let hdr = data([.profile: sample(.profile, 32, 31)])
    let easyRead = data([.profile: sample(.profile, 14, 31)])
    let lowBlue = data([.profile: sample(.profile, 11, 31)])
    let multiView = data([.multiView: sample(.multiView, 0x200, 0x200)])
    let cases: [(Readouts, Item, Availability)] = [
        (data([:]), .smartContrast, .editable),
        (hdr, .sharpness, .locked(.needsSDR)), (hdr, .shadows, .locked(.needsSDR)), (hdr, .colorSpace, .locked(.needsSDR)),
        (easyRead, .colorSpace, .locked(.colorPreset)), (lowBlue, .temperature, .locked(.colorPreset)),
        (easyRead, .sharpness, .editable),
        (multiView, .response, .locked(.multiView)), (multiView, .crosshair, .locked(.multiView)),
        (multiView, .smartContrast, .locked(.multiView)),
        (data([.sniper: sample(.sniper, 1, 2)]), .smartContrast, .locked(.smartSniper)),
        (data([.mbr: sample(.mbr, 5, 20)]), .smartContrast, .locked(.smartMBR)),
        (data([.temperature: sample(.temperature, 11, 13)]), .temperature, .unavailable),
        (Readouts(values: [.sharpness: sample(.sharpness, 5, 10)], lighting: nil), .sharpness, .unavailable),
        (data([:]), .mute, .unavailable),
        (data([:]), .gamma, .unavailable),
    ]
    for (readouts, item, expected) in cases {
        #expect(readouts.availability(item) == expected, "\(item)")
    }
}

@Test func changesWriteExactlyWhenAvailabilitySaysEditable() async throws {
    let guardItems: Set<Item> = [.profile, .multiView, .sniper, .mbr]
    for change in editableChanges {
        let item = change.item
        for data in availabilityGrid where data[item] != nil {
            let monitor = SimulatedMonitor()
            for key in guardItems.union(data.values.keys) {
                monitor[code: key.rawValue] = data.values[key].map { .init(current: $0.current, maximum: $0.maximum) }
            }
            monitor.ignoresSets = true
            let evnia = Evnia(simulating: monitor)
            let panel = try await evnia.poll()
            let availability = data.availability(item)
            do {
                _ = try await evnia.apply(change, baseline: data, on: panel)
                Issue.record("\(change) confirmed a write the simulated monitor never applied")
            } catch {
                if availability == .editable {
                    #expect(
                        monitor.sets.count == 1 && error as? ChangeFailure == .unconfirmed(.updateNotConfirmed),
                        "\(change) with \(data.values)")
                } else {
                    #expect(monitor.sets.isEmpty, "\(change) wrote while \(availability)")
                    if case .locked = availability, change.guards.allSatisfy({ data[$0] != nil }) {
                        #expect(error as? ChangeFailure == .refused(.notAllowed))
                    }
                }
            }
        }
    }
}

@Test func freshReadsCoverEveryGuard() {
    #expect(DetailChange.sharpness(0).guards == [.profile])
    #expect(DetailChange.shadowBoost(0).guards == [.profile])
    #expect(DetailChange.sRGB(true).guards == [.profile])
    #expect(DetailChange.temperature(4).guards == [.profile])
    #expect(DetailChange.response(0).guards == [.multiView])
    #expect(DetailChange.crosshair(0).guards == [.multiView])
    #expect(DetailChange.smartContrast(true).guards == [.profile, .multiView, .sniper, .mbr])
    for change in [DetailChange.mute(true), .indicator(0), .resolutionNotice(true), .transparency(0), .timeout(0)] {
        #expect(change.guards.isEmpty)
    }
    for change in editableChanges {
        let read = Set([change.item] + change.guards)
        for data in availabilityGrid {
            let fresh = Readouts(values: data.values.filter { read.contains($0.key) }, lighting: nil)
            #expect(fresh.availability(change.item) == data.availability(change.item), "\(change)")
        }
    }
}

@Test func refusesWhenTheBaselineWasLocked() {
    let fresh = Readouts(
        values: [
            .profile: sample(.profile, 31, 31), .multiView: sample(.multiView, 0, 0x200),
            .sniper: sample(.sniper, 0, 2), .mbr: sample(.mbr, 0, 20),
            .smartContrast: sample(.smartContrast, 0, 255),
        ], lighting: nil)
    var values = fresh.values
    values[.sniper] = sample(.sniper, 1, 2)
    let baseline = Readouts(values: values, lighting: nil)
    #expect(throws: Refusal.notAllowed) {
        try DetailChange.smartContrast(true).value(baseline: baseline, fresh: fresh)
    }
}

@Test func levelAvailabilityNamesLocksAndMissingReadings() {
    func readouts(profile: UInt16?, mbr: UInt16?, sync: UInt16?) -> Readouts {
        var values: [Item: Reading] = [:]
        if let profile { values[.profile] = sample(.profile, profile, 31) }
        if let mbr { values[.mbr] = sample(.mbr, mbr, 20) }
        if let sync { values[.mbrSync] = sample(.mbrSync, sync, 1) }
        return Readouts(values: values, lighting: nil)
    }
    let cases: [(Readouts, [Level: Availability])] = [
        (readouts(profile: 31, mbr: 0, sync: 0), [:]),
        (readouts(profile: 11, mbr: 0, sync: 0), [:]),
        (readouts(profile: 14, mbr: 0, sync: 0), [.contrast: .locked(.easyRead)]),
        (readouts(profile: 31, mbr: 0, sync: 1), [.brightness: .locked(.smartMBR)]),
        (readouts(profile: 31, mbr: 5, sync: 0), [.brightness: .locked(.smartMBR)]),
        (readouts(profile: 31, mbr: nil, sync: 0), [.brightness: .unavailable]),
        (readouts(profile: 31, mbr: 0, sync: nil), [.brightness: .unavailable]),
        (readouts(profile: nil, mbr: 0, sync: 0), [.brightness: .unavailable, .contrast: .unavailable]),
    ]
    for (data, expected) in cases {
        #expect(data.levelAvailability == expected, "\(data.values)")
    }
}
