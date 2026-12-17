import CDisplay
import EvniaKit
import Foundation

func show(_ label: String, _ reading: Reading) {
    let bytes = reading.reply.map { String(format: "%02X", $0) }.joined(separator: " ")
    print("\(label): current=\(reading.current) max=\(reading.maximum) reply=\(bytes)")
}

do {
    switch Array(CommandLine.arguments.dropFirst()) {
    case []:
        let snapshot = try await Evnia.shared.snapshot()
        print("Matched one Philips Evnia 34M2C5601QA (PHLC461)")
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
        let hex = { (value: Int?, width: Int) in value.map { String(format: "%0\(width)X", $0) } ?? "none" }
        let levels = Level.allCases.map { "\($0) \(panel.levels[$0].map(String.init) ?? "none")" }
        print("Panel: \(levels.joined(separator: ", ")), SmartImage \(hex(panel.profile, 2)), input \(hex(panel.input.map(Int.init), 4)), availability \(panel.levelAvailability.isEmpty ? "all editable" : "\(panel.levelAvailability)")")
        guard let light = try await device.details(.lighting, on: panel).lighting else { throw MonitorError.invalidReply }
        print("Ambiglow: \(light.mode), color \(light.color.map { "\($0)" } ?? "none"), brightness \(light.brightness.map { "\($0)" } ?? "none"), speed \(light.speed.map { "\($0)" } ?? "none")")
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
        print("Usage: evnia [--read | --probe | --verify-brightness=100:95:100]")
        exit(2)
    }
} catch MonitorError.restoreUnconfirmed {
    print("URGENT: restoration unconfirmed. Check the EvniaOSS menu and restore brightness to 100.")
    exit(3)
} catch {
    print("Evnia: \(error)")
    exit(1)
}
