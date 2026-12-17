import Testing
@testable import EvniaKit

private func sample(_ item: Item, _ value: UInt16, _ max: UInt16) -> Reading {
    let bytes: [UInt8] = [0x6E, 0x88, 2, 0, item.extended ? 0xE2 : item.code, 0,
                          UInt8(max >> 8), UInt8(truncatingIfNeeded: max),
                          UInt8(value >> 8), UInt8(truncatingIfNeeded: value)]
    return Reading(current: value, maximum: max, reply: bytes + [bytes.reduce(0x50, ^)])
}

@Test func noDisruptiveRequestsInSections() {
    let items = Set(DetailPage.allCases.flatMap(\.items))
    for item in items {
        let frame = DDC.query(detail: item)
        #expect(frame[1] == 1)
        #expect(frame.reduce(0x6E ^ 0x51, ^) == 0)
        #expect(![0x04,0x05,0x08,0x0B,0x0C,0xD6,0xA4,0xF6,0xE2A038,0xE2A042].contains(item.rawValue))
    }
    #expect(DDC.query(detail: .mbr) == [0x84, 1, 0xE2, 0xA0, 2, 0xFA])
    #expect(DDC.query(detail: .kvm) == [0x84, 1, 0xE2, 0xA0, 0x15, 0xED])
    #expect(DDC.query(detail: .adaptiveSync) == [0x84, 1, 0xE2, 0xA0, 0x40, 0xB8])
}

private func light(mode: UInt8 = 6, color: UInt8 = 6, brightness: UInt8 = 2,
                   speed: UInt8 = 0) throws -> AmbiglowSnapshot {
    let m = reply(mode, max: 5), c = reply(color, max: 13), b = reply(brightness, max: 2), s = reply(speed, max: 2)
    let replies: [[UInt8]] = switch mode {
    case 0: [m,m]
    case 1: [m,b,m,b]
    case 7: [m,b,c,m,c,b]
    default: [m,b,c,s,c,b,m,s]
    }
    return try AmbiglowSnapshot(replies: replies)
}

@Test func staleOrInactiveLightingRepliesCannotBecomeEdits() throws {
    let m: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,5,0,6,0x55]
    let c: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,13,0,6,0x5D]
    let b: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,2,0,2,0x56]
    let s: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,2,0,0,0x54]
    let still: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,5,0,7,0x54]
    let off: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,5,0,0,0x53]
    let original = try light()
    let normal = [m,b,c,s,c,b,m,s]
    for i in normal.indices {
        var stale = normal
        stale[i] = normal[(i + 7) % 8]
        #expect(throws: AmbiglowSnapshot.Failure.self) {
            try LightingChange.speed(.normal).perform(baseline: original,
                read: { try AmbiglowSnapshot(replies: stale) }, validate: {}, probe: { _ in [] },
                send: { _ in Issue.record("Unexpected lighting write") })
        }
    }
    var replies = [still,b,c,c,still]
    #expect(throws: AmbiglowSnapshot.Failure.invalid(.mode)) {
        try AmbiglowSnapshot.checked { _ in replies.removeFirst() }
    }
    #expect(replies == [still])
    #expect(try light(mode: 7).speed == nil)
    let inactive = try AmbiglowSnapshot(replies: [off,off])
    #expect(inactive.mode == .off && inactive.color == nil && inactive.brightness == nil && inactive.speed == nil)
    #expect(throws: AmbiglowSnapshot.Failure.unstable(.mode)) { try AmbiglowSnapshot(replies: [off,m]) }
    #expect(!LightingChange.brightness(.bright).allowed(on: inactive))
    #expect(!LightingChange.speed(.high).allowed(on: inactive))
    #expect(!LightingChange.color(.violet).allowed(on: inactive))
}

@Test func lightingReplayAndLimits() throws {
    let baseline = try light()
    #expect(baseline.mode == .starryNight && baseline.speed == .low)
    #expect(baseline.brightness == .brightest && baseline.color == .blue)
    #expect(!AmbiglowItem.color.isAvailable(in: .followVideo))
    #expect(!AmbiglowItem.speed.isAvailable(in: .staticMode))
    let frames: [(LightingChange, LightingChange, AmbiglowSnapshot, [UInt8], [UInt8])] = [
        (.brightness(.brighter), .brightness(.brightest), try light(brightness: 1),
         [0x1C,0,1,0xE5], [0x1C,0,2,0xE6]),
        (.brightness(.bright), .brightness(.brightest), try light(brightness: 0),
         [0x1C,0,0,0xE4], [0x1C,0,2,0xE6]),
        (.color(.azure), .color(.blue), try light(color: 7), [0x1A,0,7,0xE5], [0x1A,0,6,0xE4]),
        (.speed(.normal), .speed(.low), try light(speed: 1), [0x1D,0,1,0xE4], [0x1D,0,0,0xE5])
    ]
    for (forward, reverse, target, out, back) in frames {
        var actual = baseline
        var sent: [[UInt8]] = []
        let changed = try forward.perform(baseline: baseline, read: { actual }, validate: {}, probe: { _ in [] }) {
            sent.append($0)
            actual = target
        }
        let restored = try reverse.perform(baseline: changed, read: { actual }, validate: {}, probe: { _ in [] }) {
            sent.append($0)
            actual = baseline
        }
        #expect(changed == target && restored == baseline)
        let prefix: [UInt8] = [0x86,3,0xE2,0xA0]
        #expect(sent == [prefix + out, prefix + back])
        #expect(throws: MonitorError.unsafeBaseline) {
            try reverse.perform(baseline: changed, read: { actual }, validate: {}, probe: { _ in [] }, send: { sent.append($0) })
        }
        #expect(sent.count == 2)
        #expect(throws: MonitorError.updateNotConfirmed) {
            try forward.perform(baseline: baseline, read: { actual }, validate: {}, probe: { _ in [] }, send: { _ in })
        }
        #expect(throws: MonitorError.updateNotConfirmed) {
            try forward.perform(baseline: baseline, read: { actual }, validate: {}, probe: { _ in [] }) { _ in
                actual = try light(color: 7, brightness: 1, speed: 1)
            }
        }
    }
    let m: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,5,0,6,0x55]
    let c: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,13,0,6,0x5D]
    let b: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,2,0,2,0x56]
    let s: [UInt8] = [0x6E,0x88,2,0,0xE2,0,0,2,0,0,0x54]
    #expect(throws: AmbiglowSnapshot.Failure.unstable(.brightness)) {
        try AmbiglowSnapshot(replies: [m,b,c,s,c,s,m,s])
    }
}

@Test func staticTransitionRejectsStaleMarkersWithoutRecovery() throws {
    let active = try light(mode: 7), requested = try light()
    let before: [LightingChange.Probe] = [.brightness, .mode, .volume, .mode, .brightness]
    let after: [LightingChange.Probe] = [.volume, .mode, .brightness, .mode, .volume]
    let packets = before.map { marker($0, mode: .staticMode) } + after.map { marker($0, mode: .starryNight) }
    for lag in 0...2 {
        for at in packets.indices {
            var received: [LightingChange.Probe] = []
            var sent: [[UInt8]] = []
            let result = Result {
                try LightingChange.effect(.starryNight).perform(baseline: active,
                    read: { sent.isEmpty ? active : requested }, validate: {}, probe: { item in
                        let index = received.count
                        received.append(item)
                        if lag > 0 && index >= at {
                            return index < lag ? [] : packets[index - lag]
                        }
                        return packets[index]
                    }, send: { sent.append($0) })
            }
            if lag == 0 {
                #expect(try result.get() == requested)
                #expect(received == before + after)
            } else {
                #expect(throws: (any Error).self) { try result.get() }
            }
            #expect(sent.count == (lag == 0 || at >= 5 ? 1 : 0))
            if !sent.isEmpty { #expect(sent == [[0x86,3,0xE2,0xA0,0x19,0,6,0xE7]]) }
        }
    }
}

@Test func effectChangeUsesTheNewPresetsOwnReadings() throws {
    let original = try light()
    let other = try light(mode: 3, color: 7, brightness: 1, speed: 2)
    var actual = original
    var sent: [[UInt8]] = []
    let result = try LightingChange.effect(.colorShift).perform(baseline: original, read: { actual }, validate: {},
                                                              probe: { marker($0, mode: actual.mode) }) {
        sent.append($0)
        actual = other
    }
    #expect(result == other)
    #expect(LightingChange.effect(.off).allowed(on: other))
    #expect(LightingChange.brightness(.bright).allowed(on: other))
    let returned = try LightingChange.effect(.starryNight).perform(baseline: other, read: { actual }, validate: {},
                                                                  probe: { marker($0, mode: actual.mode) }) {
        sent.append($0)
        actual = original
    }
    #expect(returned == original)
    #expect(sent == [[0x86,3,0xE2,0xA0,0x19,0,3,0xE2], [0x86,3,0xE2,0xA0,0x19,0,6,0xE7]])
}

@Test func catalogueMatchesModelAndOnlyExposesActiveParameters() throws {
    #expect(LightingChange.effects.map(\.rawValue) == [1,3,4,5,6,7])
    #expect(AmbiglowMode(rawValue: 2) == nil)
    #expect(AmbiglowColor.allCases == [.rainbow, .white, .red, .rose, .magenta, .violet, .blue, .azure,
                                       .cyan, .aqua, .green, .pear, .yellow, .orange])
    #expect(AmbiglowBrightness.allCases == [.bright, .brighter, .brightest])
    #expect(AmbiglowSpeed.allCases == [.low, .normal, .high])
    for mode in AmbiglowMode.allCases {
        let baseline = try light(mode: mode.rawValue)
        #expect(LightingChange.brightness(.brighter).allowed(on: baseline) == (mode != .off))
        #expect(LightingChange.color(.red).allowed(on: baseline) == ![.off,.followVideo].contains(mode))
        #expect(LightingChange.speed(.high).allowed(on: baseline) == [3,4,5,6].contains(mode.rawValue))
        for destination in AmbiglowMode.allCases where destination != mode {
            var actual = baseline
            var sent: [[UInt8]] = []
            let result = try LightingChange.effect(destination).perform(
                baseline: baseline, read: { actual }, validate: {}, probe: { marker($0, mode: actual.mode) }
            ) {
                sent.append($0)
                actual = try light(mode: destination.rawValue)
            }
            let code = destination.rawValue
            #expect(sent == [[0x86,3,0xE2,0xA0,0x19,0,code,0xE1 ^ code]])
            #expect(result.mode == destination)
        }
    }
}

@Test(arguments: AmbiglowMode.allCases)
func exactParameterFramesAndInactiveRejection(mode: AmbiglowMode) throws {
    let m = mode.rawValue
    func check(_ change: LightingChange, _ suffix: [UInt8], _ before: AmbiglowSnapshot,
               _ after: AmbiglowSnapshot, _ active: Bool) throws {
        var actual = before
        var sent: [[UInt8]] = []
        let result = Result {
            try change.perform(baseline: before, read: { actual }, validate: {},
                probe: { _ in Issue.record("Unexpected effect sequence"); return [] }) {
                    sent.append($0)
                    actual = after
                }
        }
        if active {
            #expect(try result.get() == after)
            #expect(sent == [[0x86,3,0xE2,0xA0] + suffix])
        } else {
            #expect(throws: MonitorError.unsupported) { try result.get() }
            #expect(sent.isEmpty)
        }
    }
    for (index, color) in AmbiglowColor.allCases.enumerated() {
        let raw = UInt8(index)
        try check(.color(color), [0x1A,0,raw,0xE2 ^ raw], light(mode: m,color: raw == 0 ? 1 : 0),
                  light(mode: m,color: raw), ![0,1].contains(m))
    }
    for (index, value) in AmbiglowBrightness.allCases.enumerated() {
        let raw = UInt8(index)
        try check(.brightness(value), [0x1C,0,raw,0xE4 ^ raw], light(mode: m,brightness: raw == 0 ? 1 : 0),
                  light(mode: m,brightness: raw), m != 0)
    }
    for (index, value) in AmbiglowSpeed.allCases.enumerated() {
        let raw = UInt8(index)
        try check(.speed(value), [0x1D,0,raw,0xE5 ^ raw], light(mode: m,speed: raw == 0 ? 1 : 0),
                  light(mode: m,speed: raw), [3,4,5,6].contains(m))
    }
}

@Test func smartImageUsesOnlyKnownSDRChoices() throws {
    let modes = [0,1,3,4,5,6,7,8,11,14,31]
    #expect(Item.sdrProfiles.keys.sorted() == modes)
    #expect(modes.compactMap { Item.sdrProfiles[$0] } == [
        "Standard","FPS","Movie","Game 1","Game 2","Racing","RTS","Economy","LowBlue","EasyRead","Smart Uniformity"
    ])
    for mode in modes {
        let previous = mode == 31 ? 0 : 31
        var sent: [[UInt8]] = []
        var validations = 0
        try ProfileChange(requested: mode).perform(from: previous,
            read: { sample(.profile, UInt16(sent.isEmpty ? previous : mode), 31) },
            validate: { validations += 1 }, send: { sent.append($0) })
        #expect(sent == [[0x84,3,0xDC,0,UInt8(mode),0x64 ^ UInt8(mode)]])
        #expect(validations == 2)
    }
    for mode in -1...256 where !modes.contains(mode) {
        #expect(throws: MonitorError.unsupported) { try DDC.profile(mode) }
    }
}

@Test func smartImageRefusesUnknownHDRStaleAndFailedReplies() throws {
    for previous: Int? in [nil,32,33,34,35,36,38,0xE2,0xFF,1] {
        #expect(throws: MonitorError.unsafeBaseline) {
            try ProfileChange(requested: 1).perform(from: previous, read: { sample(.profile, 1, 31) },
                validate: {}, send: { _ in Issue.record("Unexpected preset change") })
        }
    }
    for reading in [sample(.profile,14,31), sample(.profile,31,255), sample(.profile,32,31)] {
        #expect(throws: MonitorError.unsafeBaseline) {
            try ProfileChange(requested: 1).perform(from: 31, read: { reading },
                validate: {}, send: { _ in Issue.record("Stale preset changed") })
        }
    }
    var sends = 0
    #expect(throws: MonitorError.updateNotConfirmed) {
        try ProfileChange(requested: 1).perform(from: 31, read: { sample(.profile,31,31) },
            validate: {}, send: { _ in sends += 1 })
    }
    #expect(sends == 1)
}

@Test func rejectsStaleAndOutOfDomainExtendedReplies() throws {
    let data: [Item: Reading] = [.profile: sample(.profile, 14, 31), .mbr: sample(.mbr, 3, 20),
                                 .mbrSync: sample(.mbrSync, 0, 1)]
    var order: [Item] = []
    let readings = try Readouts.checked([.profile, .mbr, .mbrSync]) { item in
        order.append(item)
        return try #require(data[item])
    }
    #expect(order == [.mbr, .mbrSync, .profile, .mbrSync, .mbr])
    #expect(readings.levelAvailability == [.brightness: .locked(.smartMBR), .contrast: .locked(.easyRead)])
    var count = 0
    #expect(throws: MonitorError.invalidReply) {
        try Readouts.checked([.profile, .mbr, .mbrSync]) { item in
            count += 1
            if count == 5 { return sample(.mbr, 0, 20) }
            return try #require(data[item])
        }
    }
    #expect(!Item.kvm.accepts(sample(.kvm, 3, 2)))
    #expect(!Item.horizontal.accepts(sample(.horizontal, 8, 7)))
    #expect(Item.sniper.accepts(sample(.sniper, 3, 2)))
    #expect(Item.colorSpace.accepts(sample(.colorSpace, 2, 1)))
    #expect(Item.size.accepts(sample(.size, 7, 0x107)))
    #expect(!Item.size.accepts(sample(.size, 8, 0x107)))
    #expect(Item.input.accepts(sample(.input, 0x2215, 0x2F12)))
    #expect(!Item.input.accepts(sample(.input, 0xFF15, 0x2F12)))
}

@Test func typedChangesAndReadback() throws {
    let changes: [(DetailChange, UInt16, UInt16, UInt8)] = [
        (.mute(true), 2, 2, 1), (.mute(false), 1, 2, 2), (.sharpness(6), 5, 10, 6),
        (.indicator(0), 2, 4, 0), (.resolutionNotice(true), 0, 2, 2), (.response(3), 0, 3, 3)
    ]
    for (change, previous, max, expected) in changes {
        let item = change.item
        let baseline = Readouts(values: [item: sample(item, previous, max), .profile: sample(.profile, 31, 31),
                                         .multiView: sample(.multiView, 0, 0x200)], lighting: nil)
        var sent: [[UInt8]] = []
        let value = try change.perform(baseline: baseline, read: { key in
            if !sent.isEmpty { return sample(key, UInt16(expected), max) }
            return try #require(baseline.values[key])
        }, validate: {}, send: { sent.append($0) })
        let packet = try #require(sent.first)
        #expect(sent.count == 1)
        #expect(Array(packet.prefix(5)) == [0x84, 3, item.code, 0, expected])
        #expect(packet.reduce(0x6E ^ 0x51, ^) == 0)
        #expect(value.current == expected)
        #expect(throws: MonitorError.updateNotConfirmed) {
            try change.perform(baseline: baseline, read: { try #require(baseline.values[$0]) }, validate: {}, send: { _ in })
        }
    }
}

@Test func refusesSurprisingMuteValuesAndStaleOrLockedChanges() {
    for current: UInt16 in [0, 3, 0x0102, 0x0201] {
        let baseline = Readouts(values: [.mute: sample(.mute, current, 2)], lighting: nil)
        #expect(throws: MonitorError.connectionChanged) {
            try DetailChange.mute(true).value(baseline: baseline, fresh: baseline)
        }
    }
    let baseline = Readouts(values: [.mute: sample(.mute, 2, 2), .sharpness: sample(.sharpness, 5, 10),
                                     .profile: sample(.profile, 32, 31), .response: sample(.response, 0, 3),
                                     .multiView: sample(.multiView, 0x200, 0x200)], lighting: nil)
    #expect(throws: MonitorError.unsafeBaseline) { try DetailChange.sharpness(4).value(baseline: baseline, fresh: baseline) }
    #expect(throws: MonitorError.unsafeBaseline) { try DetailChange.response(2).value(baseline: baseline, fresh: baseline) }
    #expect(throws: MonitorError.connectionChanged) {
        try DetailChange.mute(true).perform(baseline: baseline, read: { sample($0, 1, 2) },
            validate: {}, send: { _ in Issue.record("Stale value produced a write") })
    }
}

@Test func newSettingsSendOneTypedFrameAndConfirm() throws {
    let base: [Item: Reading] = [.profile: sample(.profile, 31, 31), .multiView: sample(.multiView, 0, 0x200),
                                 .sniper: sample(.sniper, 0, 2), .mbr: sample(.mbr, 0, 20)]
    let cases: [(DetailChange, UInt16, UInt16, UInt8)] = [
        (.transparency(2), 0, 4, 2), (.timeout(4), 2, 4, 4), (.smartContrast(true), 0, 255, 1),
        (.sRGB(true), 0, 1, 2), (.temperature(4), 5, 13, 4), (.crosshair(1), 0, 2, 1), (.shadowBoost(3), 0, 3, 3)
    ]
    for (change, previous, max, expected) in cases {
        let item = change.item
        var values = base
        values[item] = sample(item, previous, max)
        let baseline = Readouts(values: values, lighting: nil)
        var sent: [[UInt8]] = []
        let result = try change.perform(baseline: baseline, read: { key in
            if !sent.isEmpty && key == item { return sample(item, UInt16(expected), max) }
            return try #require(values[key])
        }, validate: {}, send: { sent.append($0) })
        let packet = try #require(sent.first)
        #expect(sent.count == 1)
        if item.extended {
            #expect(Array(packet.prefix(7)) == [0x86, 3, 0xE2, 0xA0, item.code, 0, expected])
        } else {
            #expect(Array(packet.prefix(5)) == [0x84, 3, item.code, 0, expected])
        }
        #expect(packet.reduce(0x6E ^ 0x51, ^) == 0)
        #expect(result.current == UInt16(expected))
        #expect(throws: MonitorError.updateNotConfirmed) {
            try change.perform(baseline: baseline, read: { try #require(values[$0]) }, validate: {}, send: { _ in })
        }
        if item.extended {
            // A lagging reply after the Set shows up as two different extension readings.
            var after = 0
            var lagged = false
            #expect(throws: MonitorError.invalidReply) {
                try change.perform(baseline: baseline, read: { key in
                    guard lagged, key == item else { return try #require(values[key]) }
                    after += 1
                    return after == 1 ? try #require(values[item]) : sample(item, UInt16(expected), max)
                }, validate: {}, send: { _ in lagged = true })
            }
        }
    }
}

@Test func newSettingsRefuseLockedPresetsAndUnknownValues() {
    func readouts(_ overrides: [Item: Reading]) -> Readouts {
        var values: [Item: Reading] = [
            .profile: sample(.profile, 31, 31), .multiView: sample(.multiView, 0, 0x200), .sniper: sample(.sniper, 0, 2),
            .mbr: sample(.mbr, 0, 20), .smartContrast: sample(.smartContrast, 0, 255), .colorSpace: sample(.colorSpace, 0, 1),
            .temperature: sample(.temperature, 5, 13), .crosshair: sample(.crosshair, 0, 2), .shadows: sample(.shadows, 0, 3),
            .transparency: sample(.transparency, 0, 4), .timeout: sample(.timeout, 2, 4)
        ]
        values.merge(overrides) { $1 }
        return Readouts(values: values, lighting: nil)
    }
    let refused: [(DetailChange, [Item: Reading], MonitorError)] = [
        (.sRGB(true), [.profile: sample(.profile, 14, 31)], .unsafeBaseline),
        (.temperature(4), [.profile: sample(.profile, 11, 31)], .unsafeBaseline),
        (.temperature(11), [:], .unsupported),
        (.temperature(9), [:], .unsupported),
        (.smartContrast(true), [.profile: sample(.profile, 32, 31)], .unsafeBaseline),
        (.smartContrast(true), [.multiView: sample(.multiView, 0x100, 0x200)], .unsafeBaseline),
        (.smartContrast(true), [.sniper: sample(.sniper, 1, 2)], .unsafeBaseline),
        (.smartContrast(true), [.mbr: sample(.mbr, 5, 20)], .unsafeBaseline),
        (.shadowBoost(1), [.profile: sample(.profile, 32, 31)], .unsafeBaseline),
        (.crosshair(1), [.multiView: sample(.multiView, 0x200, 0x200)], .unsafeBaseline),
        (.crosshair(3), [:], .outOfRange),
        (.transparency(5), [:], .outOfRange),
        (.timeout(-1), [:], .outOfRange)
    ]
    for (change, overrides, error) in refused {
        let data = readouts(overrides)
        #expect(throws: error) {
            try change.perform(baseline: data, read: { try #require(data.values[$0]) }, validate: {},
                               send: { _ in Issue.record("Refused change produced a write") })
        }
    }
    let baseline = readouts([:])
    let changedElsewhere = readouts([.transparency: sample(.transparency, 3, 4)])
    #expect(throws: MonitorError.connectionChanged) {
        try DetailChange.transparency(1).perform(baseline: baseline, read: { try #require(changedElsewhere.values[$0]) },
            validate: {}, send: { _ in Issue.record("Stale value produced a write") })
    }
}

private let editableChanges: [DetailChange] = [
    .mute(true), .sharpness(6), .indicator(0), .resolutionNotice(true), .response(3), .transparency(2),
    .timeout(4), .smartContrast(true), .sRGB(true), .temperature(4), .crosshair(1), .shadowBoost(3)
]

/// Readings across every condition a setting guard depends on, with and without the settings themselves.
private let availabilityGrid: [Readouts] = {
    let settings: [Item: Reading] = [
        .sharpness: sample(.sharpness, 5, 10), .smartContrast: sample(.smartContrast, 0, 255),
        .colorSpace: sample(.colorSpace, 0, 1), .response: sample(.response, 0, 3), .crosshair: sample(.crosshair, 0, 2),
        .shadows: sample(.shadows, 0, 3), .mute: sample(.mute, 2, 2), .led: sample(.led, 2, 4),
        .resolutionNotice: sample(.resolutionNotice, 0, 2), .transparency: sample(.transparency, 0, 4),
        .timeout: sample(.timeout, 2, 4)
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
            .response: sample(.response, 0, 3), .crosshair: sample(.crosshair, 0, 2), .shadows: sample(.shadows, 0, 3)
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
        (data([:]), .gamma, .unavailable)
    ]
    for (readouts, item, expected) in cases {
        #expect(readouts.availability(item) == expected, "\(item)")
    }
}

@Test func changesWriteExactlyWhenAvailabilitySaysEditable() {
    for change in editableChanges {
        let item = change.item
        for data in availabilityGrid where data[item] != nil {
            var sent = 0
            let availability = data.availability(item)
            do {
                _ = try change.perform(baseline: data, read: { key in
                    guard let reading = data.values[key] else { throw MonitorError.unsupported }
                    return reading
                }, validate: {}, send: { _ in sent += 1 })
                Issue.record("\(change) confirmed a write the fake monitor never applied")
            } catch {
                if availability == .editable {
                    #expect(sent == 1 && error as? MonitorError == .updateNotConfirmed, "\(change) with \(data.values)")
                } else {
                    #expect(sent == 0, "\(change) wrote while \(availability)")
                    if case .locked = availability, change.guards.allSatisfy({ data[$0] != nil }) {
                        #expect(error as? MonitorError == .unsafeBaseline)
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
    let fresh = Readouts(values: [.profile: sample(.profile, 31, 31), .multiView: sample(.multiView, 0, 0x200),
                                  .sniper: sample(.sniper, 0, 2), .mbr: sample(.mbr, 0, 20),
                                  .smartContrast: sample(.smartContrast, 0, 255)], lighting: nil)
    var values = fresh.values
    values[.sniper] = sample(.sniper, 1, 2)
    let baseline = Readouts(values: values, lighting: nil)
    #expect(throws: MonitorError.unsafeBaseline) {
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
        (readouts(profile: nil, mbr: 0, sync: 0), [.brightness: .unavailable, .contrast: .unavailable])
    ]
    for (data, expected) in cases {
        #expect(data.levelAvailability == expected, "\(data.values)")
    }
}
