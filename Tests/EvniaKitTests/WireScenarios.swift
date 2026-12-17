import Testing

@testable import EvniaKit

/// What a wire-log scenario can touch: the actor under test and the simulated monitor behind it.
struct WireBench {
    let evnia: Evnia
    let monitor: SimulatedMonitor
}

struct WireScenario: Sendable, CustomTestStringConvertible {
    let name: String
    let prepare: @Sendable (SimulatedMonitor) -> Void
    let run: @Sendable (WireBench, PanelSnapshot) async throws -> Void

    var testDescription: String { name }

    init(
        _ name: String, prepare: @escaping @Sendable (SimulatedMonitor) -> Void = { _ in },
        run: @escaping @Sendable (WireBench, PanelSnapshot) async throws -> Void
    ) {
        self.name = name
        self.prepare = prepare
        self.run = run
    }

    static let all: [WireScenario] = [
        WireScenario("snapshot") { bench, _ in _ = try await bench.evnia.snapshot() },
        WireScenario("poll") { bench, _ in _ = try await bench.evnia.poll() },
        WireScenario("details picture") { bench, panel in _ = try await bench.evnia.details(.picture, on: panel) },
        WireScenario("details gaming") { bench, panel in _ = try await bench.evnia.details(.gaming, on: panel) },
        WireScenario("details menus") { bench, panel in _ = try await bench.evnia.details(.menus, on: panel) },
        WireScenario("read Ambiglow") { bench, panel in _ = try await bench.evnia.details(.lighting, on: panel) },
        WireScenario("contrast to 40") { bench, panel in _ = try await bench.evnia.change(.contrast, by: .absolute(40), on: panel) },
        WireScenario("brightness down 5") { bench, panel in _ = try await bench.evnia.change(.brightness, by: .delta(-5), on: panel) },
        WireScenario("volume to 30") { bench, panel in _ = try await bench.evnia.change(.volume, by: .absolute(30), on: panel) },
        WireScenario(
            "brightness refused under Smart MBR",
            prepare: { $0[code: 0xE2A002]?.current = 5 },
            run: { bench, panel in _ = try await bench.evnia.change(.brightness, by: .absolute(60), on: panel) }
        ),
        WireScenario("SmartImage to Standard") { bench, panel in _ = try await bench.evnia.selectProfile(0, on: panel) },
        WireScenario("mute") { bench, panel in
            let baseline = try await bench.evnia.details(.audio, on: panel)
            bench.monitor.forgetSteps()
            _ = try await bench.evnia.apply(.mute(true), baseline: baseline, on: panel)
        },
        WireScenario("sharpness to 4") { bench, panel in
            let baseline = try await bench.evnia.details(.picture, on: panel)
            bench.monitor.forgetSteps()
            _ = try await bench.evnia.apply(.sharpness(4), baseline: baseline, on: panel)
        },
        WireScenario("crosshair on") { bench, panel in
            let baseline = try await bench.evnia.details(.gaming, on: panel)
            bench.monitor.forgetSteps()
            _ = try await bench.evnia.apply(.crosshair(1), baseline: baseline, on: panel)
        },
        WireScenario("sharpness refused after a change elsewhere") { bench, panel in
            let baseline = try await bench.evnia.details(.picture, on: panel)
            bench.monitor[code: 0x87]?.current = 7
            bench.monitor.forgetSteps()
            _ = try await bench.evnia.apply(.sharpness(4), baseline: baseline, on: panel)
        },
        WireScenario("Ambiglow colour to red") { bench, panel in
            let baseline = try #require(try await bench.evnia.details(.lighting, on: panel).lighting)
            bench.monitor.forgetSteps()
            _ = try await bench.evnia.setRear(.color(.red), baseline: baseline, on: panel)
        },
        WireScenario("Ambiglow effect to Starry Night") { bench, panel in
            let baseline = try #require(try await bench.evnia.details(.lighting, on: panel).lighting)
            bench.monitor.forgetSteps()
            _ = try await bench.evnia.setRear(.effect(.starryNight), baseline: baseline, on: panel)
        },
        WireScenario("probe") { bench, _ in _ = try await bench.evnia.probe() },
        WireScenario("verify brightness") { bench, _ in _ = try await bench.evnia.verifyBrightness() },
    ]

    /// Runs on a fresh monitor and returns the wire transcript plus how the operation ended.
    func transcript() async -> [String] {
        let monitor = SimulatedMonitor()
        prepare(monitor)
        let evnia = Evnia(simulating: monitor)
        do {
            let panel = try await evnia.poll()
            monitor.forgetSteps()
            try await run(WireBench(evnia: evnia, monitor: monitor), panel)
            return monitor.transcript + ["→ ok"]
        } catch {
            return monitor.transcript + ["→ \(error)".replacing("EvniaKit.", with: "")]
        }
    }
}
