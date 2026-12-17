import Testing
@testable import EvniaKit

// Ambiglow wire steps through the Simulated monitor: every frame written, plus the Settle wait after a Set.
// WireLogTests pins the full transcripts (Target checks, Get waits) for the default Ambiglow scenarios.
private func frames(_ monitor: SimulatedMonitor) -> [String] {
    monitor.transcript.filter { $0.hasPrefix("write") || $0 == "wait 200ms" || $0 == "wait 1800ms" }
        .map { $0.replacingOccurrences(of: "write ", with: "") }
}

private func monitor(_ effect: AmbiglowMode) -> SimulatedMonitor {
    let monitor = SimulatedMonitor()
    monitor[code: 0xE2A019]?.current = UInt16(effect.rawValue)
    return monitor
}

private let brightnessMarker = "82 01 10 AC", volumeMarker = "82 01 62 DE"
private let mode = "84 01 E2 A0 19 E1", color = "84 01 E2 A0 1A E2"
private let rear = "84 01 E2 A0 1C E4", speed = "84 01 E2 A0 1D E5"

private func read(_ effect: AmbiglowMode) -> [String] {
    switch effect {
    case .off: [brightnessMarker, mode, volumeMarker, mode]
    case .followVideo: [brightnessMarker, mode, rear, volumeMarker, mode, rear]
    case .staticMode: [brightnessMarker, mode, rear, color, volumeMarker, mode, color, rear]
    case .colorShift, .colorWave, .colorBreathing, .starryNight:
        [brightnessMarker, mode, rear, color, speed, color, rear, volumeMarker, mode, speed]
    }
}

private let markersBeforeEffect = [brightnessMarker, mode, volumeMarker, mode, brightnessMarker]
private let markersAfterEffect = [volumeMarker, mode, brightnessMarker, mode, volumeMarker]

@Test(arguments: AmbiglowMode.allCases)
func ambiglowReadWire(effect: AmbiglowMode) async throws {
    let monitor = monitor(effect)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    monitor.forgetSteps()
    let snapshot = try #require(try await evnia.details(.lighting, on: panel).lighting)
    #expect(snapshot.mode == effect)
    #expect(frames(monitor) == read(effect))
}

@Test(arguments: [
    (AmbiglowMode.starryNight, LightingChange.brightness(.bright), Optional("86 03 E2 A0 1C 00 00 E4")),
    (.starryNight, .speed(.high), "86 03 E2 A0 1D 00 02 E7"),
    (.staticMode, .color(.azure), "86 03 E2 A0 1A 00 07 E5"),
    (.starryNight, .color(.blue), nil),
    (.starryNight, .effect(.off), "86 03 E2 A0 19 00 00 E1"),
    (.off, .effect(.followVideo), "86 03 E2 A0 19 00 01 E0"),
])
func ambiglowChangeWire(from effect: AmbiglowMode, change: LightingChange, set: String?) async throws {
    let monitor = monitor(effect)
    let evnia = Evnia(simulating: monitor)
    let panel = try await evnia.poll()
    let baseline = try #require(try await evnia.details(.lighting, on: panel).lighting)
    monitor.forgetSteps()
    let result = try await evnia.setRear(change, baseline: baseline, on: panel)
    let expected: [String] = switch (change, set) {
    case (_, nil): read(effect)
    case (.effect(let destination), let set?):
        read(effect) + markersBeforeEffect + [set, "wait 1800ms"] + markersAfterEffect + read(destination)
    case (_, let set?): read(effect) + [set, "wait 200ms"] + read(effect)
    }
    #expect(frames(monitor) == expected)
    #expect(result != baseline || set == nil)
}
func reply(_ value: UInt8, max: UInt8) -> [UInt8] {
    let bytes: [UInt8] = [0x6E, 0x88, 2, 0, 0xE2, 0, 0, max, 0, value]
    return bytes + [bytes.reduce(0x50, ^)]
}

func marker(_ probe: LightingChange.Probe, mode: AmbiglowMode) -> [UInt8] {
    let bytes: [UInt8] = switch probe {
    case .brightness: [0x6E, 0x88, 2, 0, 0x10, 0, 0, 100, 0, 100]
    case .volume: [0x6E, 0x88, 2, 0, 0x62, 0, 0, 100, 0, 50]
    case .mode: [0x6E, 0x88, 2, 0, 0xE2, 0, 0, 5, 0, mode.rawValue]
    }
    return bytes + [bytes.reduce(0x50, ^)]
}
