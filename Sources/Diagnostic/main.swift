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
        print("Usage: evnia [--verify-brightness=100:95:100]")
        exit(2)
    }
} catch MonitorError.restoreUnconfirmed {
    print("URGENT: restoration unconfirmed. Check the Evnia menu and restore brightness to 100.")
    exit(3)
} catch {
    print("Evnia: \(error)")
    exit(1)
}
