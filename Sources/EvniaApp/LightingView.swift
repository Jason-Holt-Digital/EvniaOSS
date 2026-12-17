import EvniaKit
import SwiftUI

extension AmbiglowMode {
    var label: String {
        switch self {
        case .off: "Off"
        case .followVideo: "Follow Video"
        case .colorShift: "Color Shift"
        case .colorWave: "Color Wave"
        case .colorBreathing: "Color Breathing"
        case .starryNight: "Starry Night"
        case .staticMode: "Static Mode"
        }
    }

    var symbol: String {
        switch self {
        case .off: "lightbulb.slash"
        case .followVideo: "play.rectangle"
        case .colorShift: "circle.hexagongrid"
        case .colorWave: "water.waves"
        case .colorBreathing: "wind"
        case .starryNight: "moon.stars.fill"
        case .staticMode: "lightbulb.fill"
        }
    }
}

extension AmbiglowColor {
    var swatch: Color {
        switch self {
        case .rainbow: .indigo
        case .white: .white
        case .red: .red
        case .rose: Color(red: 1, green: 0.39, blue: 0.49)
        case .magenta: .pink
        case .violet: .purple
        case .blue: .blue
        case .azure: Color(red: 0.1, green: 0.65, blue: 1)
        case .cyan: .cyan
        case .aqua: .mint
        case .green: .green
        case .pear: Color(red: 0.7, green: 0.87, blue: 0.13)
        case .yellow: .yellow
        case .orange: .orange
        }
    }
}

struct QuickLighting: View {
    let model: PanelModel
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 12) {
            Button {
                if failed {
                    model.loadLighting(force: true)
                } else {
                    withAnimation(reduceMotion ? nil : .smooth(duration: 0.18)) { expanded.toggle() }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: model.lighting?.mode.symbol ?? "lightbulb.max")
                        .foregroundStyle(.indigo).frame(width: 18)
                    Text("Ambiglow").fontWeight(.medium)
                    Spacer(minLength: 4)
                    if model.isRunning(.lighting) { ProgressView().controlSize(.mini) }
                    if let light = model.lighting {
                        if !expanded, let color = light.color {
                            ColorDot(color: color).help("Stored color: \(color.name)")
                        }
                        if !expanded { Text(light.mode.label) }
                        Image(systemName: expanded ? "chevron.up" : "chevron.down")
                            .font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    } else if failed {
                        Label(
                            model.notice(.lighting) == .couldNotConfirm ? "Refresh" : "Retry",
                            systemImage: "arrow.clockwise")
                    } else {
                        Text("Checking…").foregroundStyle(.secondary)
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(model.lighting == nil && !failed)
            .accessibilityLabel("Ambiglow")
            .accessibilityValue(summary)
            .accessibilityHint(failed ? "Read the lights again" : "Show or hide rear lighting controls")
            .keyboardShortcut("l", modifiers: .command)
            if let light = model.lighting, expanded {
                LightingControls(model: model, light: light, compact: true)
            }
            if let message = LightingView.message(model.notice(.lighting)) {
                Text(message).font(.callout).foregroundStyle(.secondary)
            }
        }
        .onChange(of: model.canStart(.lighting), initial: true) { _, ready in
            if ready { model.loadLighting() }
        }
    }

    private var failed: Bool {
        model.lighting == nil && model.notice(.lighting) != nil
    }

    private var summary: String {
        guard let light = model.lighting else { return failed ? "Unavailable" : "Checking" }
        let color = light.color.map { ", stored color \($0.name)" } ?? ""
        return light.mode.label + color + (expanded ? ", expanded" : ", collapsed")
    }
}

private struct LightingControls: View {
    let model: PanelModel
    let light: AmbiglowSnapshot
    let compact: Bool

    var body: some View {
        Group {
            if compact {
                VStack(spacing: 0) { rows }
                    .padding(.leading, 25)
            } else {
                rows
            }
        }
        .disabled(!model.supportsLightingEdits || !model.canStart(.lighting))
        if !model.supportsLightingEdits {
            Text("Read only. Change Ambiglow on the monitor.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private var rows: some View {
        DisplayMenu(
            title: "Effect", current: light.mode, options: LightingChange.effects,
            separate: .off, label: \.label
        ) {
            model.changeLighting(.effect($0), from: light)
        }
        if let color = light.color {
            if compact { Divider() }
            DisplayMenu(
                title: "Stored color", current: color, options: AmbiglowColor.allCases,
                swatch: color, label: \.name
            ) {
                model.changeLighting(.color($0), from: light)
            }
        }
        if let brightness = light.brightness {
            if compact { Divider() }
            DisplayMenu(title: "Rear brightness", current: brightness, options: AmbiglowBrightness.allCases) {
                model.changeLighting(.brightness($0), from: light)
            }
        }
        if let speed = light.speed {
            if compact { Divider() }
            DisplayMenu(title: "Speed", current: speed, options: AmbiglowSpeed.allCases) {
                model.changeLighting(.speed($0), from: light)
            }
        }
    }
}

struct DisplayMenu<Value: Hashable>: View {
    let title: String
    let current: Value
    let options: [Value]
    var separate: Value?
    var swatch: AmbiglowColor?
    var symbol: String?
    var label: (Value) -> String = { String(describing: $0).capitalized }
    let select: (Value) -> Void

    var body: some View {
        Menu {
            Picker(
                title,
                selection: Binding(
                    get: { current },
                    set: { value in
                        if value != current { select(value) }
                    })
            ) {
                ForEach(options, id: \.self) { option in Text(label(option)).tag(option) }
                if let separate {
                    Divider()
                    Text(label(separate)).tag(separate)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 8) {
                if let symbol { Image(systemName: symbol).frame(width: 18) }
                Text(title)
                Spacer(minLength: 3)
                if let swatch { ColorDot(color: swatch) }
                Text(label(current)).fontWeight(.medium)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary)
            }
            .font(.body)
            .frame(maxWidth: .infinity, minHeight: 34)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .menuIndicator(.hidden)
        .menuStyle(.button).buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label(current))
    }
}

private struct ColorDot: View {
    let color: AmbiglowColor
    var body: some View {
        Circle().fill(
            color == .rainbow
                ? AnyShapeStyle(
                    AngularGradient(
                        colors: [.red, .yellow, .green, .blue, .purple, .red], center: .center
                    )) : AnyShapeStyle(color.swatch.gradient)
        )
        .overlay(Circle().stroke(.white.opacity(0.25), lineWidth: 0.6))
        .frame(width: 14, height: 14)
        .accessibilityHidden(true)
    }
}

extension AmbiglowColor {
    fileprivate var name: String { String(describing: self).capitalized }
}

struct LightingView: View {
    let model: PanelModel

    var body: some View {
        Group {
            if let light = model.lighting {
                Form {
                    Section {
                        effectHeader(light)
                            .listRowInsets(EdgeInsets())
                    }
                    Section {
                        LightingControls(model: model, light: light, compact: false)
                    } header: {
                        HStack {
                            Text("Rear lighting")
                            Spacer()
                            if model.isRunning(.lighting) {
                                ProgressView().controlSize(.small)
                                Text("Checking…")
                            } else if model.notice(.lighting) == .notChanged {
                                Text("Not changed")
                            }
                        }
                    } footer: {
                        if light.color != nil && light.mode != .staticMode {
                            Text("Some effects ignore the stored color.")
                        }
                    }
                }.formStyle(.grouped)
            } else if model.notice(.lighting) == .couldNotConfirm {
                ContentUnavailableView(
                    "Couldn’t confirm", systemImage: "lightbulb.slash",
                    description: Text("The monitor didn’t confirm the Ambiglow change. Refresh to see its lights."))
            } else if model.notice(.lighting) != nil {
                ContentUnavailableView(
                    "Lights unavailable", systemImage: "lightbulb.slash",
                    description: Text("Check Ambiglow on the monitor and refresh."))
            } else {
                ProgressView("Reading Ambiglow…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: model.canStart(.lighting), initial: true) { _, ready in
            if ready { model.loadLighting() }
        }
    }

    static func message(_ notice: ChangeNotice?) -> String? {
        switch notice {
        case .notChanged: "Not changed."
        case .couldNotConfirm: "Couldn’t confirm. Refresh to see the lights."
        case .readFailed: "Lights unavailable. Check the monitor and retry."
        case nil: nil
        }
    }

    private func effectHeader(_ light: AmbiglowSnapshot) -> some View {
        let effect = light.mode
        return HStack(spacing: 16) {
            Image(systemName: effect.symbol)
                .font(.system(size: 31, weight: .medium))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("Current effect").font(.callout)
                Text(effect.label).font(.title.weight(.semibold))
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 22)
        .frame(minHeight: 106)
        .background {
            let ink = Color(red: 0.06, green: 0.08, blue: 0.19)
            if effect == .off {
                ink
            } else {
                MeshGradient(
                    width: 3, height: 3,
                    points: [
                        [0, 0], [0.45, 0], [1, 0],
                        [0, 0.5], [0.74, 0.94], [1, 0.12],
                        [0, 1], [0.6, 1], [1, 1],
                    ], colors: [ink, ink, .indigo, ink, .indigo, .purple, ink, .blue, light.color?.swatch ?? .cyan])
                if effect == .starryNight {
                    Canvas { context, size in
                        for i in 1...58 {
                            let radius: CGFloat = i.isMultiple(of: 9) ? 1.6 : 0.8
                            let x = size.width * (0.44 + 0.56 * CGFloat((i * 43) % 59) / 59)
                            let y = size.height * CGFloat((i * i * 19) % 83) / 83
                            let star = CGRect(x: x, y: y, width: radius * 2, height: radius * 2)
                            context.fill(Path(ellipseIn: star), with: .color(.white.opacity(i.isMultiple(of: 3) ? 0.95 : 0.47)))
                        }
                    }.accessibilityHidden(true)
                }
            }
        }
        .clipShape(.rect(cornerRadius: 13))
        .help("Effect artwork is illustrative. The monitor reports settings, not the light it emits.")
    }
}
