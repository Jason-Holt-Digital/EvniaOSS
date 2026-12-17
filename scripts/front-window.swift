import CoreGraphics
import Foundation

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else {
    FileHandle.standardError.write(Data("Usage: swift front-window.swift PID\n".utf8))
    exit(2)
}
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
func rank(_ window: [String: Any]) -> (Int, Double) {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    let layer = window[kCGWindowLayer as String] as? Int ?? 0
    return (layer, (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0))
}
// The menu panel floats above the All controls window, so prefer the highest layer, then the largest.
guard
    let window =
        windows
        .filter({ ($0[kCGWindowOwnerPID as String] as? Int32) == pid })
        .max(by: { rank($0) < rank($1) }),
    let id = window[kCGWindowNumber as String] as? Int
else {
    FileHandle.standardError.write(Data("No window for process \(pid)\n".utf8))
    exit(1)
}
print(id)
