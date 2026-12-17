import Foundation

package enum DetailPage: String, CaseIterable, Sendable {
    case picture = "Picture", gaming = "Gaming", frame = "SmartFrame", lighting = "Ambiglow"
    case audio = "Sound", sources = "Input & USB", multi = "MultiView", screen = "Screen"
    case menus = "On-screen menu", firmware = "Firmware"

    package var items: [Item] {
        switch self {
        case .picture: [.profile, .sharpness, .smartContrast, .gamma, .temperature, .colorSpace]
        case .gaming: [.profile, .multiView, .adaptiveSync, .mbr, .mbrSync, .response, .lowLag,
                       .crosshair, .shadows, .sniper, .sniperLocation]
        case .frame: [.profile, .multiView, .sniper, .frame, .size, .frameBrightness,
                      .frameContrast, .horizontal, .vertical]
        case .lighting, .firmware: []
        case .audio: [.mute, .multiView, .audioSource]
        case .sources: [.input, .automatic, .usbMode, .kvm, .standby]
        case .multi: [.multiView, .input, .pip]
        case .screen: [.multiView, .scaling, .pixelOrbiting, .scan]
        case .menus: [.menuX, .menuY, .transparency, .timeout, .language, .resolutionNotice, .led]
        }
    }
}

package enum Item: UInt32, Sendable {
    case profile = 0xDC, sharpness = 0x87, smartContrast = 0xF0, gamma = 0x72, temperature = 0x14
    case colorSpace = 0xE2A020, adaptiveSync = 0xE2A040, mbr = 0xE2A002, mbrSync = 0xE2A003
    case response = 0xEB, lowLag = 0xE2A007, crosshair = 0xE2A004, shadows = 0xE2A044
    case sniper = 0xE2A006, sniperLocation = 0xE2A025, frame = 0xE2A008, size = 0xE2A009
    case frameBrightness = 0xE2A00A, frameContrast = 0xE2A00B, horizontal = 0xE2A00C, vertical = 0xE2A00D
    case mute = 0x8D, audioSource = 0xE0, input = 0x60, automatic = 0xED
    case usbMode = 0xE2A012, kvm = 0xE2A015, standby = 0xE2A013, multiView = 0xA5, pip = 0xEC
    case scaling = 0x86, pixelOrbiting = 0x54, scan = 0xDA, menuX = 0xE2A00E, menuY = 0xE2A00F
    case transparency = 0xE2A010, timeout = 0xE2A011, language = 0xCC, resolutionNotice = 0xE9, led = 0xF2

    package var extended: Bool { rawValue > 0xFF }
    var code: UInt8 { UInt8(truncatingIfNeeded: rawValue) }

    // The Philips maxima are signatures, not universal upper bounds.
    func accepts(_ reading: Reading) -> Bool {
        let value = Int(reading.current)
        let max = Int(reading.maximum)
        guard reading.reply[5] == 0 else { return false }
        switch self {
        case .profile: return Self.sdrProfiles[value] != nil || [32, 33, 34, 35, 36, 38].contains(value)
        case .sharpness: return max == 10 && value <= 10
        case .smartContrast, .automatic: return value <= 1
        case .gamma: return [0x50, 0x64, 0x78, 0x8C, 0xA0].contains(value)
        case .temperature: return [2,4,5,6,7,8,10,11].contains(value)
        case .colorSpace: return max == 1 && [0,2].contains(value)
        case .adaptiveSync, .mbrSync, .lowLag, .sniperLocation, .frame, .usbMode, .standby:
            return max == 1 && value <= 1
        case .mbr: return max == 20 && value <= 20
        case .response: return max == 3 && value <= 3
        case .crosshair, .kvm: return max == 2 && value <= 2
        case .shadows: return max == 3 && value <= 3
        case .sniper: return max == 2 && value <= 3
        case .size: return max == 0x107 && (1...7).contains(value)
        case .horizontal, .vertical: return max > 0 && max <= 100 && value <= max
        case .frameBrightness, .frameContrast, .menuX, .menuY:
            return max == 100 && value <= 100
        case .mute: return max == 2 && [1,2].contains(value)
        case .audioSource: return [1,2,3,5].contains(value)
        case .input: return [0x0F,0x11,0x12,0x15].contains(value & 255)
            && [0,0x21,0x22,0x2F,0x35].contains(value >> 8)
        case .multiView: return [0, 0x100, 0x200].contains(value)
        case .pip: return (1...4).contains(value >> 8) && (1...3).contains(value & 255)
        case .scaling: return (0x29...0x2F).contains(value)
        case .pixelOrbiting: return value <= 1
        case .scan, .resolutionNotice: return max == 2 && (value == 0 || value == 2)
        case .transparency: return max == 4 && value <= 4
        case .timeout: return max == 4 && value <= 4
        case .language: return [1,2,3,4,5,6,7,8,9,10,11,12,13,14,18,20,22,23,26,30,36].contains(value)
        case .led: return max == 4 && value <= 4
        }
    }

    package static let sdrProfiles: [Int: String] = [
        0: "Standard", 1: "FPS", 3: "Movie", 4: "Game 1", 5: "Game 2", 6: "Racing", 7: "RTS",
        8: "Economy", 11: "LowBlue", 14: "EasyRead", 31: "Smart Uniformity"
    ]
}

package struct Readouts: Sendable {
    package let values: [Item: Reading]
    package let lighting: AmbiglowSnapshot?
    package subscript(_ item: Item) -> Int? { values[item].map { Int($0.current) } }

    package var isSDR: Bool { self[.profile].map { Item.sdrProfiles[$0] != nil } ?? false }

    var restrictions: [Level: String] {
        var locks: [Level: String] = [:]
        if self[.profile] == 14 { locks[.contrast] = "EasyRead" }
        if self[.profile] == nil { locks[.contrast] = "Check preset" }
        if self[.profile] == nil { locks[.brightness] = "Check preset" }
        else if self[.mbr] == nil || self[.mbrSync] == nil { locks[.brightness] = "Check Smart MBR" }
        else if self[.mbr] != 0 || self[.mbrSync] != 0 { locks[.brightness] = "Smart MBR" }
        return locks
    }

    static func checked(_ items: [Item], read: (Item) throws -> Reading) throws -> Self {
        var readings: [Item: Reading] = [:]
        let extended = items.filter(\.extended)
        let standard = items.filter { !$0.extended }
        // Reverse the extended requests across a standard reply so the first predecessor changes too.
        let order = extended + (standard.isEmpty ? [.profile] : standard) + extended.reversed()
        var seen = Set<Item>()
        for item in order {
            try Task.checkCancellation()
            let result: Reading
            do { result = try read(item) }
            catch MonitorError.unsupported where !item.extended { continue }
            guard item.accepts(result) else {
                if item.extended { throw MonitorError.invalidReply }
                continue
            }
            if !seen.insert(item).inserted, readings[item] != result { throw MonitorError.invalidReply }
            readings[item] = result
        }
        return Self(values: readings, lighting: nil)
    }
}

struct ProfileChange {
    let requested: Int

    func perform(from previous: Int?, read: () throws -> Reading, validate: () throws -> Void,
                 send: ([UInt8]) throws -> Void) throws {
        let packet = try DDC.profile(requested)
        guard let previous, Item.sdrProfiles[previous] != nil, requested != previous else {
            throw MonitorError.unsafeBaseline
        }
        func matches(_ expected: Int) throws -> Bool {
            let current = try read()
            return Item.profile.accepts(current) && current.maximum == 31 && current.current == expected
        }
        guard try matches(previous) else { throw MonitorError.unsafeBaseline }
        try validate()
        try Task.checkCancellation()
        try send(packet)
        guard try matches(requested) else { throw MonitorError.updateNotConfirmed }
        try validate()
    }
}

package enum DetailChange: Sendable {
    case mute(Bool), sharpness(Int), indicator(Int), resolutionNotice(Bool), response(Int)

    package var item: Item {
        switch self {
        case .mute: .mute
        case .sharpness: .sharpness
        case .indicator: .led
        case .resolutionNotice: .resolutionNotice
        case .response: .response
        }
    }

    func value(baseline: Readouts, fresh: Readouts) throws -> UInt8 {
        guard let current = fresh.values[item], item.accepts(current), current == baseline.values[item]
        else { throw MonitorError.connectionChanged }
        switch self {
        case .mute(let muted): return muted ? 1 : 2
        case .indicator(let level):
            guard (0...4).contains(level) else { throw MonitorError.outOfRange }
            return UInt8(level)
        case .resolutionNotice(let enabled): return enabled ? 2 : 0
        case .response(let step):
            guard fresh[.multiView] == 0, baseline[.multiView] == 0, (0...3).contains(step)
            else { throw MonitorError.unsafeBaseline }
            return UInt8(step)
        case .sharpness(let step):
            guard let profile = fresh[.profile], profile == baseline[.profile],
                  Item.sdrProfiles[profile] != nil, (0...10).contains(step)
            else { throw MonitorError.unsafeBaseline }
            return UInt8(step)
        }
    }

    func perform(baseline: Readouts, read: (Item) throws -> Reading, validate: () throws -> Void,
                 send: ([UInt8]) throws -> Void) throws -> Reading {
        var items = [item]
        if item == .sharpness { items.append(.profile) }
        if item == .response { items.append(.multiView) }
        let fresh = try Readouts.checked(items, read: read)
        let packet = try DDC.adjustment(self, baseline: baseline, fresh: fresh)
        try validate()
        try Task.checkCancellation()
        if let old = fresh.values[item], old.current == packet[4] { return old }
        try send(packet)
        let checked = try read(item)
        try validate()
        guard item.accepts(checked), checked.current == packet[4] else { throw MonitorError.updateNotConfirmed }
        return checked
    }
}
