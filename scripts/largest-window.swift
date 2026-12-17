import CoreGraphics

guard CommandLine.arguments.count == 2, let pid = Int32(CommandLine.arguments[1]) else {
    fatalError("Usage: swift largest-window.swift PID")
}
let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
func area(_ window: [String: Any]) -> Double {
    let bounds = window[kCGWindowBounds as String] as? [String: Double] ?? [:]
    return (bounds["Width"] ?? 0) * (bounds["Height"] ?? 0)
}
guard let window = windows
    .filter({ ($0[kCGWindowOwnerPID as String] as? Int32) == pid })
    .max(by: { area($0) < area($1) }),
    let id = window[kCGWindowNumber as String] as? Int
else { fatalError("No window for process \(pid)") }
print(id)
