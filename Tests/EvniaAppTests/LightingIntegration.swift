#if DEBUG && EVNIA_VERIFY
import CDisplay
import Darwin
import EvniaKit
import Foundation
import Testing

@MainActor @Test func authorizedLightingCheck() async throws {
    let action = ProcessInfo.processInfo.environment["EVNIA_SINGLE_TRIAL"]
    guard action == "read-lighting" || action == "static-to-starry-once", watchForInterruption()
    else { throw MonitorError.unsafeBaseline }
    let lock = open(
        "/tmp/evnia-phlc461-rear-brightness.lock",
        O_RDWR | O_CREAT | O_NOFOLLOW | O_EXLOCK | O_NONBLOCK | O_CLOEXEC, 0o600)
    guard lock >= 0 else { throw MonitorError.busy }
    defer { close(lock) }
    let model = PanelModel()
    let brightness = try await model.freshBrightness()
    let current = try #require(model.snapshot)
    print("Brightness \(brightness), contrast \(current.levels[.contrast] ?? -1), volume \(current.levels[.volume] ?? -1)")
    func observed(_ phase: String) async throws -> AmbiglowSnapshot {
        while model.isRunning(.lighting) { try await Task.sleep(for: .milliseconds(20)) }
        let state = try #require(model.lighting)
        print(
            "\(phase): \(state.mode), color \(String(describing: state.color)), brightness \(String(describing: state.brightness)), speed \(String(describing: state.speed))"
        )
        return state
    }
    model.loadLighting()
    let baseline = try await observed("Fresh app reading")
    guard action == "static-to-starry-once" else { return }
    guard baseline.mode == .staticMode, baseline.color == .blue, baseline.brightness == .brightest,
        baseline.speed == nil, model.supportsLightingEdits, !interrupted(), !Task.isCancelled
    else { throw MonitorError.unsafeBaseline }
    model.changeLighting(.effect(.starryNight), from: baseline)
    let result = try await observed("App readback")
    try #require(result.mode == .starryNight)
    try await Task.sleep(for: .seconds(3))
    let later = try await Evnia.shared.details(.lighting, on: current)
    try #require(later.lighting == result)
    print("Independent fresh connection: same Starry Night snapshot after 3 seconds")
}
#endif
