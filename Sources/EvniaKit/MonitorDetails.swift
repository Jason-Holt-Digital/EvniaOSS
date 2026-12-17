import Foundation

package enum DetailPage: String, CaseIterable, Sendable {
    case picture = "Picture"
    case gaming = "Gaming"
    case frame = "SmartFrame"
    case lighting = "Ambiglow"
    case audio = "Sound"
    case sources = "Input & USB"
    case multi = "MultiView"
    case screen = "Screen"
    case menus = "On-screen menu"
    case firmware = "About"

    package var items: [Item] {
        switch self {
        case .picture:
            [
                .profile, .sharpness, .smartContrast, .gamma, .temperature, .colorSpace,
                .multiView, .sniper, .mbr,
            ]
        case .gaming:
            [
                .profile, .multiView, .adaptiveSync, .mbr, .mbrSync, .response, .lowLag,
                .crosshair, .shadows, .sniper, .sniperLocation,
            ]
        case .frame:
            [
                .profile, .multiView, .sniper, .frame, .size, .frameBrightness,
                .frameContrast, .horizontal, .vertical,
            ]
        case .lighting: []
        case .firmware: [.firmwareLevel, .mccsVersion, .usageHours, .verticalFrequency]
        case .audio: [.mute, .multiView, .audioSource]
        case .sources: [.input, .automatic, .usbMode, .kvm, .standby]
        case .multi: [.multiView, .input, .pip]
        case .screen: [.multiView, .scaling, .pixelOrbiting, .scan]
        case .menus: [.menuX, .menuY, .transparency, .timeout, .language, .resolutionNotice, .led]
        }
    }
}

package enum Item: UInt32, CaseIterable, Sendable {
    case profile = 0xDC
    case sharpness = 0x87
    case smartContrast = 0xF0
    case gamma = 0x72
    case temperature = 0x14
    case colorSpace = 0xE2A020
    case adaptiveSync = 0xE2A040
    case mbr = 0xE2A002
    case mbrSync = 0xE2A003
    case response = 0xEB
    case lowLag = 0xE2A007
    case crosshair = 0xE2A004
    case shadows = 0xE2A044
    case sniper = 0xE2A006
    case sniperLocation = 0xE2A025
    case frame = 0xE2A008
    case size = 0xE2A009
    case frameBrightness = 0xE2A00A
    case frameContrast = 0xE2A00B
    case horizontal = 0xE2A00C
    case vertical = 0xE2A00D
    case mute = 0x8D
    case audioSource = 0xE0
    case input = 0x60
    case automatic = 0xED
    case usbMode = 0xE2A012
    case kvm = 0xE2A015
    case standby = 0xE2A013
    case multiView = 0xA5
    case pip = 0xEC
    case scaling = 0x86
    case pixelOrbiting = 0x54
    case scan = 0xDA
    case menuX = 0xE2A00E
    case menuY = 0xE2A00F
    case transparency = 0xE2A010
    case timeout = 0xE2A011
    case language = 0xCC
    case resolutionNotice = 0xE9
    case led = 0xF2
    case firmwareLevel = 0xC9
    case mccsVersion = 0xDF
    case usageHours = 0xC0
    case verticalFrequency = 0xAE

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
        case .temperature: return [2, 4, 5, 6, 7, 8, 10, 11].contains(value)
        case .colorSpace: return max == 1 && [0, 2].contains(value)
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
        case .mute: return max == 2 && [1, 2].contains(value)
        case .audioSource: return [1, 2, 3, 5].contains(value)
        case .input:
            return [0x0F, 0x11, 0x12, 0x15].contains(value & 255)
                && [0, 0x21, 0x22, 0x2F, 0x35].contains(value >> 8)
        case .multiView: return [0, 0x100, 0x200].contains(value)
        case .pip: return (1...4).contains(value >> 8) && (1...3).contains(value & 255)
        case .scaling: return (0x29...0x2F).contains(value)
        case .pixelOrbiting: return value <= 1
        case .scan, .resolutionNotice: return max == 2 && (value == 0 || value == 2)
        case .transparency: return max == 4 && value <= 4
        case .timeout: return max == 4 && value <= 4
        case .language: return [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 18, 20, 22, 23, 26, 30, 36].contains(value)
        case .led: return max == 4 && value <= 4
        case .firmwareLevel, .mccsVersion, .verticalFrequency: return value != 0
        case .usageHours: return true
        }
    }

    package static let sdrProfiles: [Int: String] = [
        0: "Standard", 1: "FPS", 3: "Movie", 4: "Game 1", 5: "Game 2", 6: "Racing", 7: "RTS",
        8: "Economy", 11: "LowBlue", 14: "EasyRead", 31: "Smart Uniformity",
    ]
}

package struct Readouts: Sendable {
    package let values: [Item: Reading]
    package let lighting: AmbiglowSnapshot?
    /// Read from an Unconfirmed model: nothing here can change, and its Locks are unknown.
    package var viewOnly = false
    package subscript(_ item: Item) -> Int? { values[item].map { Int($0.current) } }

    package var isSDR: Bool { self[.profile].map { Item.sdrProfiles[$0] != nil } ?? false }

    /// Whether a Level can change with these readings. Volume never depends on them.
    func availability(_ level: Level) -> Availability {
        guard level != .volume, !viewOnly else { return .editable }
        guard let profile = self[.profile] else { return .unavailable }
        if level == .contrast { return profile == 14 ? .locked(.easyRead) : .editable }
        guard let mbr = self[.mbr], let sync = self[.mbrSync] else { return .unavailable }
        return mbr == 0 && sync == 0 ? .editable : .locked(.smartMBR)
    }

    /// The Levels these readings make read only; Levels missing from the result are editable.
    var levelAvailability: [Level: Availability] {
        var result: [Level: Availability] = [:]
        for level in Level.allCases {
            let availability = availability(level)
            if availability != .editable { result[level] = availability }
        }
        return result
    }

    /// Whether All controls can change `item` with these readings, and if not, why.
    package func availability(_ item: Item) -> Availability {
        guard !viewOnly else { return self[item] == nil ? .unavailable : .viewOnly }
        guard let requirements = item.requirements, self[item] != nil else { return .unavailable }
        for requirement in requirements {
            if let unmet = requirement.unmet(in: self) { return unmet }
        }
        return .editable
    }

    /// `viewOnly` reads an Unconfirmed model, whose Philips extension replies may not match the
    /// Confirmed model's: an extension Setting with a reply it doesn't accept is hidden instead of failing the read.
    static func checked(_ items: [Item], read: (Item) throws -> Reading, viewOnly: Bool = false) throws -> Self {
        var readings: [Item: Reading] = [:]
        let extended = items.filter(\.extended)
        let standard = items.filter { !$0.extended }
        // Reverse the extended requests across a standard reply so the first predecessor changes too.
        let order = extended + (standard.isEmpty ? [.profile] : standard) + extended.reversed()
        var seen = Set<Item>()
        var hidden = Set<Item>()
        for item in order {
            try Task.checkCancellation()
            let result: Reading
            do { result = try read(item) } catch MonitorError.unsupported where !item.extended { continue }
            guard item.accepts(result) else {
                if item.extended && !viewOnly { throw MonitorError.invalidReply }
                hidden.insert(item)
                continue
            }
            if !seen.insert(item).inserted, readings[item] != result { throw MonitorError.invalidReply }
            readings[item] = result
        }
        return Self(values: viewOnly ? readings.filter { !hidden.contains($0.key) } : readings, lighting: nil, viewOnly: viewOnly)
    }
}

/// Another setting the user can see makes this one read only.
package enum Lock: Sendable, Equatable {
    case needsSDR
    /// EasyRead or LowBlue.
    case colorPreset
    /// EasyRead alone, which locks contrast.
    case easyRead
    case multiView, smartSniper, smartMBR
}

package enum Availability: Sendable, Equatable {
    case editable
    case locked(Lock)
    /// Read only on this Mac, or a reading it depends on is missing or outside what the app offers.
    case unavailable
    /// Shown but never changed, because the Monitor is an Unconfirmed model. Its Locks are unknown.
    case viewOnly
}

enum Requirement {
    case sdr, notColorPreset, listedTemperature
    case off(Item, Lock)

    var read: Item? {
        switch self {
        case .sdr, .notColorPreset: .profile
        case .listedTemperature: nil
        case .off(let item, _): item
        }
    }

    func unmet(in readouts: Readouts) -> Availability? {
        switch self {
        case .sdr:
            guard readouts[.profile] != nil else { return .unavailable }
            return readouts.isSDR ? nil : .locked(.needsSDR)
        case .notColorPreset:
            guard let profile = readouts[.profile] else { return .unavailable }
            return [11, 14].contains(profile) ? .locked(.colorPreset) : nil
        case .listedTemperature:
            guard let preset = readouts[.temperature] else { return .unavailable }
            return DetailChange.temperatures.contains(preset) ? nil : .unavailable
        case .off(let item, let lock):
            guard let value = readouts[item] else { return .unavailable }
            return value == 0 ? nil : .locked(lock)
        }
    }
}

extension Item {
    /// What must hold before this app may change the item; nil for items it only reads.
    var requirements: [Requirement]? {
        switch self {
        case .mute, .led, .resolutionNotice, .transparency, .timeout: []
        case .sharpness, .shadows: [.sdr]
        case .colorSpace: [.sdr, .notColorPreset]
        case .temperature: [.sdr, .notColorPreset, .listedTemperature]
        case .response, .crosshair: [.off(.multiView, .multiView)]
        case .smartContrast: [.sdr, .off(.multiView, .multiView), .off(.sniper, .smartSniper), .off(.mbr, .smartMBR)]
        default: nil
        }
    }
}

struct ProfileChange {
    let requested: Int

    func perform(from previous: Int?, on monitor: ConnectedMonitor) throws {
        let packet = try DDC.profile(requested)
        guard let previous, Item.sdrProfiles[previous] != nil, requested != previous else {
            throw Refusal.notAllowed
        }
        func matches(_ expected: Int) throws -> Bool {
            let current = try monitor.detail(.profile)
            return Item.profile.accepts(current) && current.maximum == 31 && current.current == expected
        }
        guard try matches(previous) else { throw Refusal.staleBaseline }
        try monitor.validate()
        try Task.checkCancellation()
        try monitor.send(packet, settle: .seconds(1))
        guard try matches(requested) else { throw MonitorError.updateNotConfirmed }
        try monitor.validate()
    }
}

package enum DetailChange: Sendable {
    case mute(Bool)
    case sharpness(Int)
    case indicator(Int)
    case resolutionNotice(Bool)
    case response(Int)
    case transparency(Int)
    case timeout(Int)
    case smartContrast(Bool)
    case sRGB(Bool)
    case temperature(Int)
    case crosshair(Int)
    case shadowBoost(Int)

    package var item: Item {
        switch self {
        case .mute: .mute
        case .sharpness: .sharpness
        case .indicator: .led
        case .resolutionNotice: .resolutionNotice
        case .response: .response
        case .transparency: .transparency
        case .timeout: .timeout
        case .smartContrast: .smartContrast
        case .sRGB: .colorSpace
        case .temperature: .temperature
        case .crosshair: .crosshair
        case .shadowBoost: .shadows
        }
    }

    /// Presets the monitor accepts from this app. User RGB and anything unread stay out.
    package static let temperatures = [2, 4, 5, 6, 7, 8, 10]

    /// Readings each change needs besides its own item, so guards use fresh values.
    var guards: [Item] {
        var reads: [Item] = []
        for requirement in item.requirements ?? [] {
            if let read = requirement.read, !reads.contains(read) { reads.append(read) }
        }
        return reads
    }

    func value(baseline: Readouts, fresh: Readouts) throws -> UInt8 {
        guard let current = fresh.values[item], item.accepts(current), current == baseline.values[item]
        else { throw Refusal.staleBaseline }
        guard baseline.availability(item) == .editable, fresh.availability(item) == .editable
        else { throw Refusal.notAllowed }
        func level(_ value: Int, _ range: ClosedRange<Int>) throws -> UInt8 {
            guard range.contains(value) else { throw MonitorError.outOfRange }
            return UInt8(value)
        }
        switch self {
        case .mute(let muted): return muted ? 1 : 2
        case .indicator(let value): return try level(value, 0...4)
        case .resolutionNotice(let enabled): return enabled ? 2 : 0
        case .response(let step):
            guard (0...3).contains(step) else { throw MonitorError.outOfRange }
            return UInt8(step)
        case .sharpness(let step):
            guard fresh[.profile] == baseline[.profile] else { throw Refusal.staleBaseline }
            guard (0...10).contains(step) else { throw MonitorError.outOfRange }
            return UInt8(step)
        case .transparency(let value), .timeout(let value): return try level(value, 0...4)
        case .crosshair(let value): return try level(value, 0...2)
        case .shadowBoost(let value): return try level(value, 0...3)
        case .smartContrast(let enabled): return enabled ? 1 : 0
        case .sRGB(let enabled): return enabled ? 2 : 0
        case .temperature(let preset):
            guard Self.temperatures.contains(preset) else { throw MonitorError.unsupported }
            return UInt8(preset)
        }
    }

    func perform(baseline: Readouts, on monitor: ConnectedMonitor) throws -> Reading {
        let fresh = try Readouts.checked([item] + guards, read: monitor.detail)
        let value = try value(baseline: baseline, fresh: fresh)
        let packet = DDC.adjustment(item, to: value)
        try monitor.validate()
        try Task.checkCancellation()
        if let old = fresh.values[item], old.current == UInt16(value) { return old }
        try monitor.send(packet, settle: .milliseconds(100))
        func confirms(_ reading: Reading) -> Bool { item.accepts(reading) && reading.current == UInt16(value) }
        let checked: Reading?
        if item.extended {
            // Philips extension replies don't echo the item; a standard read between two
            // matching extension reads exposes a reply that lags behind the request.
            checked = try Readouts.checked([item], read: monitor.detail).values[item]
        } else {
            // Some Settings, such as SmartResponse, report the new value only after the first read.
            // Standard replies name their Setting, so later reads can't confirm a different one. Reads only: never resend.
            var reading = try monitor.detail(item)
            var reads = 1
            while !confirms(reading), reads < Self.standardReadbackReads {
                reading = try monitor.detail(item, wait: .laterReadback)
                reads += 1
            }
            checked = reading
        }
        try monitor.validate()
        guard let checked, confirms(checked) else { throw MonitorError.updateNotConfirmed }
        return checked
    }

    /// The most Readback reads for one standard Setting Change.
    static let standardReadbackReads = 3
}
