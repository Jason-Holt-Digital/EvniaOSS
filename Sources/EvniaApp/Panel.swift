import SwiftUI
import EvniaKit

struct Panel: View {
    let model: PanelModel
    let settings: KeySettings
    let fixture: Bool
    let expand: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        VStack(spacing: 17) {
            if fixture {
                Label("Simulated display", systemImage: "testtube.2")
                    .font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            if settings.showPreferences {
                KeyPreferences(settings: settings, ready: model.readyID != nil) { showSettings(false) }
            } else {
                header
                if model.snapshot != nil {
                    VStack(spacing: 13) {
                        VStack(spacing: 4) {
                            level(.brightness, title: "Brightness", symbol: "sun.max.fill")
                            SmartImageMenu(model: model, current: model.snapshot?.profile, compact: true)
                        }
                        level(.contrast, title: "Contrast", symbol: "circle.lefthalf.filled")
                        level(.volume, title: "Volume", symbol: "speaker.wave.2.fill")
                    }
                    HStack {
                        Label("Input", systemImage: "cable.connector")
                        Spacer()
                        Text(model.inputName).fontWeight(.medium)
                    }
                    .accessibilityElement(children: .combine)
                    QuickLighting(model: model)
                } else {
                    connectionStatus
                }
                Divider()
                HStack {
                    Button("All controls", systemImage: "slider.horizontal.3", action: expand)
                        .buttonStyle(.glass)
                        .keyboardShortcut("o", modifiers: .command)
                    Spacer()
                    Button("Settings", systemImage: "gearshape") { showSettings(true) }
                        .keyboardShortcut(",", modifiers: .command)
                        .labelStyle(.iconOnly).help("Settings (⌘,)")
                    Divider().frame(height: 13).padding(.horizontal, 4)
                    Button("Quit EvniaOSS") { NSApplication.shared.terminate(nil) }
                        .keyboardShortcut("q", modifiers: .command)
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .padding(.top, -5)
            }
        }
        .padding(20)
        .frame(width: 344)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            if opaque { Color(nsColor: .windowBackgroundColor) }
            else {
                // The popover's glass takes on the brightness of what's behind it while its content keeps
                // the system appearance, so labels lose contrast over very dark or light windows.
                // A material follows the appearance instead.
                Rectangle().fill(.thickMaterial)
                if model.snapshot != nil {
                    RadialGradient(colors: [.indigo.opacity(0.13), .clear], center: .topLeading,
                                   startRadius: 0, endRadius: 275)
                }
            }
        }
        .onDisappear { settings.showPreferences = false }
    }

    private func showSettings(_ show: Bool) {
        withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { settings.showPreferences = show }
    }

    private var header: some View {
        HStack(spacing: 12) {
            MonitorGlyph(online: model.snapshot != nil)
            VStack(alignment: .leading, spacing: 2) {
                Text("Philips Evnia").font(.system(size: 16, weight: .semibold))
                Text("34M2C5601QA").font(.subheadline).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            Spacer()
            Button("Refresh", systemImage: "arrow.clockwise") { model.refresh() }
                .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                .controlSize(.large).help("Refresh display readings (⌘R)")
                .keyboardShortcut("r", modifiers: .command)
                .disabled(model.isRunning(.refresh) || !model.canStart(.refresh))
        }
    }

    @ViewBuilder private func level(_ level: Level, title: String, symbol: String) -> some View {
        if case .locked(let lock) = model.snapshot?.availability(level) {
            HStack {
                Text(title)
                Spacer()
                Label(lock.label, systemImage: "lock").foregroundStyle(.secondary)
            }
        } else if model.snapshot?.availability(level) == .editable, let value = model.value(level) {
            let hero = level == .brightness
            VStack(spacing: 3) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).frame(width: 18)
                        .font(.system(size: hero ? 17 : 14, weight: .medium))
                        .foregroundStyle(hero ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                    Text(title).font(hero ? .system(size: 15, weight: .semibold) : .body.weight(.medium))
                    Spacer()
                    if model.pending(level) { ProgressView().controlSize(.mini) }
                    if model.notChanged(.level(level)) { Text("Not changed").font(.caption).foregroundStyle(.secondary) }
                    Text("\(value)%")
                        .font(hero ? .system(size: 20, weight: .semibold, design: .rounded) : .body.weight(.medium))
                        .foregroundStyle(hero ? .primary : .secondary).monospacedDigit()
                }.accessibilityHidden(true)
                Slider(value: Binding(get: { Double(value) }, set: { model.set(level, to: Int($0.rounded())) }),
                       in: 0...100) { Text(title) }
                    .labelsHidden()
                    .accessibilityValue(model.notChanged(.level(level)) ? "\(value) percent, not changed" : "\(value) percent")
                    .controlSize(hero ? .extraLarge : .large)
                    .tint(.accentColor)
                    .disabled(!model.canStart(.level))
            }
        } else {
            unavailable(title, level: level)
        }
    }

    private func unavailable(_ title: String, level: Level) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text(model.unavailableLabel(level))
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var connectionStatus: some View {
        VStack(spacing: 8) {
            if model.isRunning(.refresh) {
                ProgressView().controlSize(.small)
                Text("Checking display…")
            } else {
                Text(model.problem == .ambiguousTarget ? "Multiple displays found" :
                        model.problem == .targetMissing ? "Display disconnected" : "Display not responding")
                    .font(.headline)
                Text(model.problem == .ambiguousTarget ? "Connect only one matching Evnia." :
                        model.problem == .targetMissing ? "Connect your Evnia to this Mac. Controls will appear automatically." :
                        "Check the connection and DDC/CI in the monitor menu, then refresh.")
                    .multilineTextAlignment(.center).foregroundStyle(.secondary)
            }
        }.frame(maxWidth: .infinity, minHeight: 115).padding(.horizontal, 12)
    }
}

struct SmartImageMenu: View {
    let model: PanelModel
    let current: Int?
    let compact: Bool

    var body: some View {
        if model.isRunning(.profile) {
            HStack {
                Text("SmartImage")
                Spacer()
                ProgressView().controlSize(.mini)
                Text("Applying…")
            }.frame(minHeight: 34)
        } else if let current, Item.sdrProfiles[current] != nil, current == model.snapshot?.profile,
                  model.notice(.profile) != .couldNotConfirm {
            let revision = model.revision
            DisplayMenu(title: "SmartImage", current: current, options: Item.sdrProfiles.keys.sorted(),
                        symbol: compact ? "photo.on.rectangle" : nil,
                        label: { Item.sdrProfiles[$0] ?? "Unavailable" }) {
                model.selectProfile($0, from: current, revision: revision)
            }
            .disabled(!model.canSelectProfile)
            .help("Choose an SDR picture preset. The monitor may change brightness, contrast and color.")
            if model.notChanged(.profile) {
                Text("Not changed").font(.caption).foregroundStyle(.secondary)
            }
        } else {
            LabeledContent("SmartImage", value: unavailable).frame(minHeight: 34)
        }
    }

    private var unavailable: String {
        if model.notice(.profile) == .couldNotConfirm { return "Couldn’t confirm. Refresh." }
        guard let current else { return "Unavailable" }
        if current != model.snapshot?.profile { return "Refresh needed" }
        return "HDR · Use monitor"
    }
}

struct MonitorGlyph: View {
    let online: Bool

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 4, style: .continuous)
                .fill(.black.gradient)
                .frame(width: 58, height: 27)
                .overlay {
                    if online {
                        MeshGradient(width: 3, height: 3, points: [
                            [0,0], [0.5,0], [1,0],
                            [0,0.8], [0.55,0.44], [1,0.18],
                            [0,1], [0.5,1], [1,1]
                        ], colors: [.indigo, .purple, .pink, .cyan, .blue, .orange,
                                    .blue, .indigo, .purple])
                        .clipShape(.rect(cornerRadius: 2.5)).padding(2)
                    }
                }
            Rectangle().frame(width: 5, height: 4)
            Capsule().frame(width: 21, height: 2)
        }
        .foregroundStyle(.secondary)
        .accessibilityHidden(true)
    }
}
