#if DEBUG
package struct DemoReadouts: Sendable {
    private var values: [Item: (UInt16, UInt16)] = [
        .profile: (31,31), .sharpness: (5,10), .smartContrast: (0,255), .temperature: (5,13),
        .gamma: (120,255), .colorSpace: (0,1), .mute: (2,2), .audioSource: (2,3), .input: (0x2215,0x2F12),
        .multiView: (0,512), .automatic: (1,1), .pip: (0x102,0x403), .kvm: (0,2), .usbMode: (1,1),
        .standby: (0,1), .response: (0,3), .mbr: (0,20), .mbrSync: (0,1), .adaptiveSync: (1,1),
        .crosshair: (0,2), .shadows: (0,3), .sniper: (0,2), .sniperLocation: (0,1), .lowLag: (1,1),
        .frame: (0,1), .size: (1,0x107), .frameBrightness: (100,100), .frameContrast: (50,100),
        .horizontal: (0,7), .vertical: (0,7), .menuX: (50,100), .menuY: (50,100), .transparency: (0,4),
        .timeout: (2,4), .language: (2,255), .resolutionNotice: (0,2), .led: (2,4), .scaling: (42,8),
        .pixelOrbiting: (0,1), .scan: (0,2), .firmwareLevel: (0x0100, 0xC9),
        .mccsVersion: (0x0202, 0xFFFF), .usageHours: (136, 0), .verticalFrequency: (20010, 0xFFFF)
    ]

    private var lighting = AmbiglowSnapshot(mode: .starryNight, color: .blue, brightness: .brightest, speed: .low)
    private var saved: [AmbiglowMode: AmbiglowSnapshot] = [
        .colorShift: AmbiglowSnapshot(mode: .colorShift, color: .rainbow, brightness: .brighter, speed: .high)
    ]

    package init() {}

    package mutating func selectProfile(_ requested: Int) throws {
        guard Item.sdrProfiles[requested] != nil else { throw MonitorError.unsupported }
        values[.profile] = (UInt16(requested), 31)
        values[.sharpness] = (requested == 14 ? 3 : 5, 10)
    }

    package func snapshot(levels: [Level: Int]) throws -> PanelSnapshot {
        let modes = try Readouts.checked([.profile, .mbr, .mbrSync], read: reading)
        var result = PanelSnapshot(simulatedID: 1, levels: levels, input: 0x2215)
        result.profile = modes[.profile]
        result.levelAvailability = modes.levelAvailability
        return result
    }

    private func reading(_ item: Item) throws -> Reading {
        guard let (value, max) = values[item] else { throw MonitorError.unsupported }
        let echo: UInt8 = item.extended ? 0xE2 : item.code
        let reply: [UInt8] = [0x6E,0x88,2,0,echo,0,UInt8(max >> 8),UInt8(truncatingIfNeeded: max),
                               UInt8(value >> 8),UInt8(truncatingIfNeeded: value)]
        return try DDC.decode(reply + [reply.reduce(0x50, ^)], echo: echo)
    }

    package func read(_ page: DetailPage) throws -> Readouts {
        if page == .lighting {
            return Readouts(values: [:], lighting: lighting)
        }
        return try Readouts.checked(page.items, read: reading)
    }

    package mutating func apply(_ change: LightingChange, baseline: AmbiglowSnapshot) throws -> AmbiglowSnapshot {
        guard lighting == baseline, change.allowed(on: lighting) else { throw MonitorError.unsafeBaseline }
        var color = lighting.color, speed = lighting.speed, brightness = lighting.brightness
        switch change {
        case .effect(let mode):
            saved[lighting.mode] = lighting
            lighting = saved[mode] ?? AmbiglowSnapshot(
                mode: mode, color: AmbiglowItem.color.isAvailable(in: mode) ? .blue : nil,
                brightness: AmbiglowItem.brightness.isAvailable(in: mode) ? .brightest : nil,
                speed: AmbiglowItem.speed.isAvailable(in: mode) ? .low : nil)
            return lighting
        case .color(let value): color = value
        case .speed(let value): speed = value
        case .brightness(let value): brightness = value
        }
        lighting = AmbiglowSnapshot(mode: lighting.mode, color: color, brightness: brightness, speed: speed)
        return lighting
    }

    package mutating func apply(_ change: DetailChange, baseline: Readouts) throws -> Reading {
        let fresh = try Readouts.checked([change.item] + change.guards, read: reading)
        let updated = try change.value(baseline: baseline, fresh: fresh)
        values[change.item]?.0 = UInt16(updated)
        return try reading(change.item)
    }
}
#endif
