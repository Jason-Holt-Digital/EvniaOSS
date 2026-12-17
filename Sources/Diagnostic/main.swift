import AppKit
import CDisplay
import EvniaKit
import Foundation

/// Apps that talk to displays over DDC/CI. Two programs on one monitor can take each other's replies.
func runningDisplayTools() -> [String] {
    let names: Set = ["EvniaOSS", "MonitorControl", "BetterDisplay", "Lunar"]
    return NSWorkspace.shared.runningApplications.compactMap(\.localizedName).filter(names.contains).sorted()
}

func macDescription() -> String {
    var size = 0
    sysctlbyname("hw.model", nil, &size, nil, 0)
    var model = [CChar](repeating: 0, count: max(size, 1))
    sysctlbyname("hw.model", &model, &size, nil, 0)
    let name = String(decoding: model.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }, as: UTF8.self)
    return "\(name.isEmpty ? "unknown model" : name), \(ProcessInfo.processInfo.operatingSystemVersionString)"
}

func show(_ label: String, _ reading: Reading) {
    let bytes = reading.reply.map { String(format: "%02X", $0) }.joined(separator: " ")
    print("\(label): current=\(reading.current) max=\(reading.maximum) reply=\(bytes)")
}

do {
    switch Array(CommandLine.arguments.dropFirst()) {
    case []:
        let snapshot = try await Evnia.shared.snapshot()
        print("Matched one Philips Evnia")
        var unavailable = false
        for item in snapshot {
            switch item.value {
            case .success(let reading): show("\(item.feature)", reading)
            case .failure(let reason):
                print("\(item.feature): unavailable (\(reason))")
                unavailable = true
            }
        }
        if unavailable { exit(1) }
    case ["--read"]:
        // Read-only: the same checked reads the menu app uses, with no Set commands.
        let device = Evnia.shared
        let panel = try await device.poll()
        print(
            "Model: \(panel.model), \(panel.support == .confirmed ? "confirmed" : "unconfirmed, view-only except brightness, contrast and volume")"
        )
        let hex = { (value: Int?, width: Int) in value.map { String(format: "%0\(width)X", $0) } ?? "none" }
        let levels = Level.allCases.map { "\($0) \(panel.levels[$0].map(String.init) ?? "none")" }
        print(
            "Panel: \(levels.joined(separator: ", ")), SmartImage \(hex(panel.profile, 2)), input \(hex(panel.input.map(Int.init), 4)), availability \(panel.levelAvailability.isEmpty ? "all editable" : "\(panel.levelAvailability)")"
        )
        if let light = try? await device.details(.lighting, on: panel).lighting {
            print(
                "Ambiglow: \(light.mode), color \(light.color.map { "\($0)" } ?? "none"), brightness \(light.brightness.map { "\($0)" } ?? "none"), speed \(light.speed.map { "\($0)" } ?? "none")"
            )
        } else if panel.support == .confirmed {
            throw MonitorError.invalidReply
        } else {
            print("Ambiglow: not listed or not readable on this model")
        }
        for page in [DetailPage.picture, .gaming, .menus] {
            let data = try await device.details(page, on: panel)
            print("\(page.rawValue): \(page.items.map { "\($0) \(data[$0].map(String.init) ?? "none")" }.joined(separator: ", "))")
        }
    case ["--probe"]:
        // Read-only Get requests from a fixed allowlist; prints the raw 11-byte replies.
        for reply in try await Evnia.shared.probe() {
            if let bytes = reply.bytes {
                print("\(reply.label): \(bytes.map { String(format: "%02X", $0) }.joined(separator: " "))")
            } else {
                print("\(reply.label): error \(reply.error.map { "\($0)" } ?? "unknown")")
            }
        }
    case ["--report"]:
        // Read-only: Get and Capabilities requests only, and DDC traffic only to Philips displays.
        let tools = runningDisplayTools()
        guard tools.isEmpty else {
            print("Quit \(tools.joined(separator: ", ")) first, then run the report again.")
            exit(1)
        }
        FileHandle.standardError.write(Data("Reading displays (read-only). This takes under a minute.\n".utf8))
        print(try await Evnia.shared.report().markdown(mac: macDescription()), terminator: "")
    case ["--verify-brightness=100:95:100"]:
        guard watchForInterruption() else { throw CancellationError() }
        let check = try await Evnia.shared.verifyBrightness()
        print("Matched one Philips Evnia 34M2C5601QA (PHLC461)")
        show("stable original", check.before)
        show("temporary", check.dimmed)
        show("restored", check.restored)
        show("independent confirmation", check.confirmed)
        print("Restore attempts: \(check.restoreAttempts)")
    default:
        print("Usage: evnia [--read | --probe | --report | --verify-brightness=100:95:100]")
        exit(2)
    }
} catch MonitorError.restoreUnconfirmed {
    print("URGENT: restoration unconfirmed. Check the EvniaOSS menu and restore brightness to 100.")
    exit(3)
} catch {
    print("Evnia: \(error)")
    exit(1)
}
