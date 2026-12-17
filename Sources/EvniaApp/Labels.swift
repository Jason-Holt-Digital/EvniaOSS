import EvniaKit
import Foundation

extension Item {
    var title: String {
        switch self {
        case .profile: "SmartImage"
        case .sharpness: "Sharpness"
        case .smartContrast: "Smart Contrast"
        case .gamma: "Gamma"
        case .temperature: "Color temperature"
        case .colorSpace: "Color space"
        case .adaptiveSync: "Adaptive Sync"
        case .mbr: "Smart MBR"
        case .mbrSync: "Smart MBR Sync"
        case .response: "SmartResponse"
        case .lowLag: "Low input lag"
        case .crosshair: "Crosshair"
        case .shadows: "ShadowBoost"
        case .sniper: "Smart Sniper"
        case .sniperLocation: "Zoom position"
        case .frame: "SmartFrame"
        case .size: "Frame size"
        case .frameBrightness: "Frame brightness"
        case .frameContrast: "Frame contrast"
        case .horizontal, .menuX: "Horizontal position"
        case .vertical, .menuY: "Vertical position"
        case .mute: "Mute speakers"
        case .audioSource: "Audio source"
        case .input: "Current input"
        case .automatic: "Auto source"
        case .usbMode: "USB-C mode"
        case .kvm: "KVM"
        case .standby: "USB standby"
        case .multiView: "MultiView"
        case .pip: "Inset"
        case .scaling: "Smart Size"
        case .pixelOrbiting: "Pixel orbiting"
        case .scan: "Overscan"
        case .transparency: "Transparency"
        case .timeout: "Timeout"
        case .language: "Language"
        case .resolutionNotice: "Resolution notice"
        case .led: "Indicator light"
        case .firmwareLevel: "Firmware"
        case .mccsVersion: "DDC/CI version"
        case .usageHours: "Usage"
        case .verticalFrequency: "Refresh rate"
        }
    }
}

extension Item {
    static func temperatureName(_ value: Int) -> String {
        [
            2: "Native", 4: "5000 K", 5: "6500 K", 6: "7500 K", 7: "8200 K", 8: "9300 K",
            10: "11500 K", 11: "User RGB",
        ][value] ?? "Unavailable"
    }
}

extension Readouts {
    func label(_ item: Item) -> String {
        guard let value = self[item] else { return "Unavailable" }
        func choice(_ names: [String], offset: Int = 0) -> String {
            let i = value - offset
            return names.indices.contains(i) ? names[i] : "Unavailable"
        }
        switch item {
        case .profile: return Item.sdrProfiles[value] ?? "HDR · \(String(format: "0x%02X", value))"
        case .sharpness: return "\(value * 10)%"
        case .gamma: return String(format: "%.1f", 1.0 + Double(value) / 100)
        case .temperature: return Item.temperatureName(value)
        case .firmwareLevel: return String(format: "V%d%02X", value >> 8, value & 0xFF)
        case .mccsVersion: return "MCCS \(value >> 8).\(value & 0xFF)"
        case .usageHours: return "\(value) hours"
        case .verticalFrequency: return String(format: "%.2f Hz", Double(value) / 100)
        case .colorSpace: return value == 2 ? "sRGB" : "Standard"
        case .response: return choice(["Off", "Fast", "Faster", "Fastest"])
        case .mbr, .shadows, .transparency, .led: return value == 0 ? "Off" : "Level \(value)"
        case .crosshair: return choice(["Off", "On", "Smart"])
        case .sniper: return choice(["Off", "1×", "1.5×", "2×"])
        case .sniperLocation: return choice(["Center", "Top"])
        case .size, .horizontal, .vertical: return "\(value)"
        case .frameBrightness, .frameContrast, .menuX, .menuY: return "\(value)%"
        case .mute: return value == 1 ? "On" : "Off"
        case .audioSource: return [1: "HDMI 1", 2: "HDMI 2", 3: "DisplayPort", 5: "USB-C 1"][value] ?? "Unavailable"
        case .input: return [15: "DisplayPort", 17: "HDMI 1", 18: "HDMI 2", 21: "USB-C 1"][value & 255] ?? "Unavailable"
        case .usbMode: return choice(["High resolution · USB 2.0", "High data speed · USB 3.2"])
        case .kvm: return value == 0 ? "Auto" : "Manual · source unverified"
        case .multiView: return [0: "Off", 0x100: "Picture in picture", 0x200: "Side by side"][value] ?? "Unavailable"
        case .pip: return String(format: "Stored layout · 0x%04X", value)
        case .scaling: return choice(["Aspect", "Full 16:9", "1:1 16:9", "Full square", "1:1 square", "24.5″", "27″"], offset: 41)
        case .pixelOrbiting: return value == 0 ? "On" : "Off"
        case .timeout: return choice(["5 seconds", "10 seconds", "20 seconds", "30 seconds", "60 seconds"])
        case .language:
            let language = [
                1: "繁體中文", 2: "English", 3: "Français", 4: "Deutsch", 5: "Italiano", 6: "日本語",
                7: "한국어", 8: "Português", 9: "Русский", 10: "Español", 11: "Svenska", 12: "Türkçe",
                13: "简体中文", 14: "Português (Brasil)", 18: "Čeština", 20: "Nederlands",
                22: "Suomi", 23: "Ελληνικά", 26: "Magyar", 30: "Polski", 36: "Українська",
            ]
            return language[value] ?? "Unavailable"
        default: return value == 0 ? "Off" : "On"
        }
    }
}

extension Lock {
    var label: String {
        switch self {
        case .needsSDR: "HDR"
        case .colorPreset: "EasyRead or LowBlue"
        case .easyRead: "EasyRead"
        case .multiView: "MultiView"
        case .smartSniper: "Smart Sniper"
        case .smartMBR: "Smart MBR"
        }
    }
}

extension PanelModel {
    /// The Monitor is an Unconfirmed model: experimental, Levels only, Locks unknown.
    var isUnconfirmedModel: Bool {
        guard let support = snapshot?.support else { return false }
        return support != .confirmed
    }

    func unavailableLabel(_ level: Level) -> String {
        if snapshot?.availability(level) == .unavailable && notice(.profile) == .couldNotConfirm { return "Refresh SmartImage" }
        return notice(.level(level)) == .couldNotConfirm ? "Couldn’t confirm. Refresh." : "Unavailable"
    }

    func notChanged(_ subject: ChangeSubject) -> Bool {
        notice(subject) == .notChanged
    }
    var problemTitle: String {
        switch problem {
        case .ambiguousTarget: "Multiple displays found"
        case .targetMissing: "Display disconnected"
        default: "Display not responding"
        }
    }

    var problemDetail: String {
        switch problem {
        case .ambiguousTarget: "Connect only one matching Evnia."
        case .targetMissing: "Connect your Evnia to this Mac. Controls will appear automatically."
        default: "Check the connection and DDC/CI in the monitor menu, then refresh."
        }
    }
}
