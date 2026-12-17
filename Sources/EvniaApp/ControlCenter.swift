import EvniaKit
import SwiftUI

extension DetailPage {
    var symbol: String {
        switch self {
        case .picture: "photo.on.rectangle"
        case .gaming: "gamecontroller"
        case .frame: "viewfinder"
        case .lighting: "lightbulb.max"
        case .audio: "speaker.wave.2"
        case .sources: "cable.connector"
        case .multi: "rectangle.split.2x1"
        case .screen: "display"
        case .menus: "menubar.rectangle"
        case .firmware: "info.circle"
        }
    }
}

struct ControlCenter: View {
    let model: PanelModel
    let simulated: Bool
    @State private var page: DetailPage = .picture

    var body: some View {
        NavigationSplitView {
            List(selection: $page) {
                Section("Display") {
                    links([.picture, .lighting, .audio, .gaming, .frame])
                }
                Section("Connections") {
                    links([.sources, .multi])
                }
                Section("Monitor") {
                    links([.screen, .menus, .firmware])
                }
            }
            .safeAreaInset(edge: .bottom) {
                HStack(spacing: 9) {
                    MonitorGlyph(online: model.snapshot != nil)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Evnia").font(.headline)
                        Text(simulated ? "Simulated" : model.snapshot?.model ?? "34M2C5601QA").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }.padding(16)
            }
            .navigationSplitViewColumnWidth(min: 190, ideal: 205, max: 240)
        } detail: {
            VStack(spacing: 0) {
                HStack {
                    Text(page.rawValue).font(.title.weight(.semibold))
                    Spacer()
                    if simulated {
                        Label("Simulated display", systemImage: "testtube.2").foregroundStyle(.secondary)
                    }
                    if page != .firmware {
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            if page == .lighting && model.snapshot != nil { model.loadLighting(force: true) } else { model.refresh() }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                        .controlSize(.large).keyboardShortcut("r", modifiers: .command)
                        .disabled(model.isRunning(.refresh) || !model.canStart(.refresh))
                        .help("Refresh display readings (⌘R). Philips extensions are inferred from repeated replies.")
                    }
                }
                .padding(.horizontal, 22).padding(.top, 14)
                if model.isUnconfirmedModel, let name = model.snapshot?.model {
                    UnconfirmedModelBanner(model: name).padding(.horizontal, 22).padding(.top, 12)
                }
                if page == .firmware && model.snapshot == nil {
                    Firmware(model: model, data: nil, simulated: simulated)
                } else if model.snapshot == nil {
                    if model.isRunning(.refresh) {
                        ProgressView("Checking display…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView(
                            model.problemTitle, systemImage: "display",
                            description: Text(model.problemDetail))
                    }
                } else if page == .lighting {
                    LightingView(model: model)
                } else if page == .firmware {
                    AboutDevice(model: model, simulated: simulated).id(model.revision)
                } else {
                    DetailContent(model: model, page: page)
                        .id(
                            LoadKey(
                                page: page, revision: model.revision,
                                audio: page == .audio ? model.audioRevision : 0))
                }
            }
        }
        .frame(minWidth: 720, minHeight: 535)
    }

    private struct LoadKey: Hashable {
        let page: DetailPage
        let revision, audio: Int
    }

    private func links(_ pages: [DetailPage]) -> some View {
        ForEach(pages, id: \.self) { item in
            Label(item.rawValue, systemImage: item.symbol).tag(item)
        }
    }
}

private struct AboutDevice: View {
    let model: PanelModel
    let simulated: Bool
    @State private var data: Readouts?

    var body: some View {
        Firmware(model: model, data: data, simulated: simulated)
            .task { data = try? await model.details(.firmware) }
    }
}

private struct Firmware: View {
    let model: PanelModel
    let data: Readouts?
    let simulated: Bool
    @State private var showSerial = false

    var body: some View {
        Form {
            if let snapshot = model.snapshot {
                Section("This display") {
                    LabeledContent("Model", value: "Philips Evnia \(snapshot.model)")
                    LabeledContent("Serial number") {
                        // Simulated snapshots carry a display ID that no real display has.
                        let serial = simulated ? 0 : CGDisplaySerialNumber(snapshot.displayID)
                        if serial == 0 {
                            Text("Not reported")
                        } else {
                            Text(showSerial ? String(serial) : "•••• " + String(String(serial).suffix(2)))
                                .monospacedDigit().textSelection(.enabled)
                            Button(showSerial ? "Hide" : "Show") { showSerial.toggle() }
                                .buttonStyle(.borderless)
                        }
                    }
                    ForEach([Item.firmwareLevel, .usageHours, .mccsVersion], id: \.self, content: reading)
                    if !simulated, let mode = CGDisplayCopyDisplayMode(snapshot.displayID) {
                        LabeledContent("Resolution", value: "\(mode.pixelWidth) × \(mode.pixelHeight)")
                    }
                    reading(.verticalFrequency)
                    LabeledContent("Input", value: model.inputName)
                    LabeledContent("SmartImage", value: snapshot.profile.flatMap { Item.sdrProfiles[$0] } ?? "HDR or unavailable")
                    if let light = model.lighting { LabeledContent("Ambiglow", value: light.mode.label) }
                }
            }
            if !model.isUnconfirmedModel {
                Section {
                    LabeledContent("USB hub", value: "V0137")
                } header: {
                    Text("Last seen in Precision Center · 16 December 2026")
                } footer: {
                    Text("The USB hub version can only be read on Windows.")
                }
            }
            Section("How to check for updates") {
                Text("This Mac doesn’t check or install firmware updates.")
                Text("Connect the display and USB data to a Windows PC. In Evnia Precision Center, choose Setup → Firmware Update.")
            }
        }.formStyle(.grouped)
    }

    private func reading(_ item: Item) -> some View {
        LabeledContent(
            item.title,
            value: data.flatMap { $0[item] == nil ? nil : $0.label(item) }
                ?? (data == nil ? "Reading…" : "Not reported"))
    }
}

private struct DetailContent: View {
    let model: PanelModel
    let page: DetailPage
    @State private var data: Readouts?
    @State private var error: (title: String, detail: String)?
    @State private var notChanged = false
    @State private var confirmSound = false

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView(
                    error.title, systemImage: "exclamationmark.triangle",
                    description: Text(error.detail))
            } else if let data {
                Form {
                    switch page {
                    case .picture: picture(data)
                    case .audio: audio(data)
                    case .gaming: gaming(data)
                    default: readOnly(data)
                    }
                }
                .formStyle(.grouped)
                .disabled(!model.canStart(.setting))
                .overlay(alignment: .topTrailing) {
                    if model.isRunning(.setting) {
                        ProgressView().controlSize(.small).padding()
                    } else if notChanged {
                        Text("Not changed").font(.callout).foregroundStyle(.secondary).padding()
                    }
                }
            } else {
                ProgressView("Reading \(page.rawValue)…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            do { data = try await model.details(page) } catch {
                self.error = (
                    "Refresh needed",
                    "The display didn’t return a consistent reading. Check the connection and try again."
                )
            }
        }
    }

    private func apply(_ change: DetailChange) {
        guard let data, model.canStart(.setting) else { return }
        let revision = model.revision
        notChanged = false
        Task {
            do {
                self.data = try await model.change(change, baseline: data, revision: revision)
                // A second edit in the same frame can be refused by the gate while this one runs.
                notChanged = false
            } catch OperationFailure.refused(let refusal) {
                notChanged = true
                if refusal == .staleBaseline, let fresh = try? await model.details(page) { self.data = fresh }
            } catch OperationFailure.disconnected {
                // The model has disconnected; the window shows the disconnected Monitor.
            } catch {
                self.error = (
                    "Couldn’t confirm",
                    "The display didn’t confirm the change. Refresh to see its current settings."
                )
            }
        }
    }

    @ViewBuilder private func picture(_ data: Readouts) -> some View {
        Section {
            SmartImageMenu(model: model, current: data[.profile], compact: false)
            level(.brightness, "Brightness")
            level(.contrast, "Contrast")
            if let raw = editable(.sharpness, data) {
                Picker("Sharpness", selection: Binding(get: { raw }, set: { apply(.sharpness($0)) })) {
                    ForEach(0...10, id: \.self) { step in Text("\(step * 10)%").tag(step) }
                }
            } else {
                field(.sharpness, data)
            }
        } header: {
            Text("Adjustments")
        }
        Section {
            if let raw = editable(.smartContrast, data) {
                Toggle("Smart Contrast", isOn: Binding(get: { raw == 1 }, set: { apply(.smartContrast($0)) }))
                    .toggleStyle(.switch)
            } else {
                field(.smartContrast, data)
            }
            if let raw = editable(.temperature, data) {
                Picker("Color temperature", selection: Binding(get: { raw }, set: { apply(.temperature($0)) })) {
                    ForEach(DetailChange.temperatures, id: \.self) { Text(Item.temperatureName($0)).tag($0) }
                }
            } else {
                field(.temperature, data)
            }
            field(.gamma, data)
            if let raw = editable(.colorSpace, data) {
                Picker("Color space", selection: Binding(get: { raw }, set: { apply(.sRGB($0 == 2)) })) {
                    Text("Standard").tag(0)
                    Text("sRGB").tag(2)
                }
            } else {
                field(.colorSpace, data)
            }
        } header: {
            Text("Color")
        } footer: {
            if !data.viewOnly {
                Text("EasyRead and LowBlue lock color settings. Smart Contrast needs MultiView, Smart Sniper and Smart MBR off.")
            }
        }
    }

    @ViewBuilder private func level(_ level: Level, _ title: String) -> some View {
        LabeledContent(title) {
            if case .locked(let lock) = model.snapshot?.availability(level) {
                Label(lock.label, systemImage: "lock")
            } else if model.snapshot?.availability(level) == .editable, let value = model.value(level) {
                if model.pending(level) { ProgressView().controlSize(.mini) }
                if model.notChanged(.level(level)) { Text("Not changed").foregroundStyle(.secondary) }
                Slider(
                    value: Binding(get: { Double(value) }, set: { model.set(level, to: Int($0.rounded())) }),
                    in: 0...100
                ) { Text(title) }.labelsHidden().frame(width: 180)
                    .accessibilityValue("\(value) percent").disabled(!model.canStart(.level))
                Text("\(value)%").foregroundStyle(.primary).monospacedDigit().frame(width: 44, alignment: .trailing)
            } else {
                Text(model.unavailableLabel(level))
            }
        }
    }

    @ViewBuilder private func audio(_ data: Readouts) -> some View {
        Section("Monitor speakers") {
            if let raw = editable(.mute, data) {
                Toggle(
                    "Mute speakers",
                    isOn: Binding(
                        get: { raw == 1 },
                        set: {
                            if $0 { apply(.mute(true)) } else { confirmSound = true }
                        })
                )
                .toggleStyle(.switch)
                .confirmationDialog(
                    "Unmute the monitor speakers?", isPresented: $confirmSound,
                    titleVisibility: .visible
                ) {
                    Button("Unmute") { apply(.mute(false)) }
                    Button("Cancel", role: .cancel) {}
                }
            } else {
                field(.mute, data)
            }
            level(.volume, "Volume")
        }
        Section {
            field(.audioSource, data, stored: data[.multiView] == 0)
        } footer: {
            if !data.viewOnly { Text("Separate audio source selection requires MultiView.") }
        }
    }

    @ViewBuilder private func gaming(_ data: Readouts) -> some View {
        Section {
            if let current = editable(.response, data) {
                Picker("SmartResponse", selection: Binding(get: { current }, set: { apply(.response($0)) })) {
                    ForEach(0..<4, id: \.self) { step in Text(["Off", "Fast", "Faster", "Fastest"][step]).tag(step) }
                }
            } else {
                field(.response, data)
            }
            field(.adaptiveSync, data)
            field(.mbr, data, stored: data[.adaptiveSync] == 1)
            field(.mbrSync, data, stored: data[.adaptiveSync] == 0)
            field(.lowLag, data, stored: data[.sniper] != 0)
        } header: {
            Text("Motion")
        } footer: {
            if !data.viewOnly { Text("Smart MBR uses strobing and can lock brightness. MultiView disables gaming adjustments.") }
        }
        Section {
            if let raw = editable(.crosshair, data) {
                Picker("Crosshair", selection: Binding(get: { raw }, set: { apply(.crosshair($0)) })) {
                    ForEach(0...2, id: \.self) { Text(["Off", "On", "Smart"][$0]).tag($0) }
                }
            } else {
                field(.crosshair, data)
            }
            if let raw = editable(.shadows, data) {
                Picker("ShadowBoost", selection: Binding(get: { raw }, set: { apply(.shadowBoost($0)) })) {
                    Text("Off").tag(0)
                    ForEach(1...3, id: \.self) { Text("Level \($0)").tag($0) }
                }
            } else {
                field(.shadows, data, stored: !data.isSDR)
            }
            field(.sniper, data, stored: !data.isSDR)
            if data[.sniper] != 0 { field(.sniperLocation, data) }
        } header: {
            Text("Overlays")
        }
    }

    @ViewBuilder private func readOnly(_ data: Readouts) -> some View {
        switch page {
        case .frame:
            Section {
                field(.frame, data)
                if data[.frame] == 1 {
                    rows([.size, .frameBrightness, .frameContrast, .horizontal, .vertical], data)
                }
            } footer: {
                if !data.viewOnly { Text("SmartFrame requires SDR with MultiView and Smart Sniper off. Standard and EasyRead disable it.") }
            }
        case .sources:
            Section("Video") { rows([.input, .automatic], data) }
            Section {
                rows([.usbMode, .kvm, .standby], data)
            } footer: {
                Text("USB and KVM changes can move peripherals or interrupt the connection. Change them on the monitor.")
            }
        case .multi:
            Section {
                field(.multiView, data)
                field(.input, data)
                if let packed = data[.input], data[.multiView] != 0 {
                    LabeledContent(
                        "Second source",
                        value: [
                            0x21: "HDMI 1", 0x22: "HDMI 2", 0x2F: "DisplayPort",
                            0x35: "USB-C 1",
                        ][packed >> 8] ?? "Unavailable")
                }
                if data[.multiView] == 0x100 { field(.pip, data) }
            } footer: {
                Text("Use the monitor menu to change the layout or swap sources. Switching can interrupt video.")
            }
        case .screen:
            Section {
                field(.scaling, data)
                field(.pixelOrbiting, data, stored: data[.multiView] != 0)
                field(.scan, data)
            } footer: {
                Text("Use the monitor menu to change screen geometry. Scaling and overscan can crop the desktop.")
            }
        case .menus:
            Section("Indicators") {
                if let value = editable(.led, data) {
                    Picker("Indicator light", selection: Binding(get: { value }, set: { apply(.indicator($0)) })) {
                        Text("Off").tag(0)
                        ForEach(1...4, id: \.self) { Text("Level \($0)").tag($0) }
                    }
                } else {
                    field(.led, data)
                }
                if let raw = editable(.resolutionNotice, data) {
                    Toggle("Resolution notice", isOn: Binding(get: { raw == 2 }, set: { apply(.resolutionNotice($0)) }))
                        .toggleStyle(.switch)
                } else {
                    field(.resolutionNotice, data)
                }
            }
            Section {
                if let raw = editable(.transparency, data) {
                    Picker("Transparency", selection: Binding(get: { raw }, set: { apply(.transparency($0)) })) {
                        Text("Off").tag(0)
                        ForEach(1...4, id: \.self) { Text("Level \($0)").tag($0) }
                    }
                } else {
                    field(.transparency, data)
                }
                if let raw = editable(.timeout, data) {
                    Picker("Timeout", selection: Binding(get: { raw }, set: { apply(.timeout($0)) })) {
                        ForEach(0...4, id: \.self) {
                            Text(["5 seconds", "10 seconds", "20 seconds", "30 seconds", "60 seconds"][$0]).tag($0)
                        }
                    }
                } else {
                    field(.timeout, data)
                }
                rows([.language, .menuX, .menuY], data)
            } header: {
                Text("Monitor menu")
            } footer: {
                Text("Open the monitor menu with the joystick to see transparency and position.")
            }
        default: EmptyView()
        }
    }

    private func editable(_ item: Item, _ data: Readouts) -> Int? {
        data.availability(item) == .editable ? data[item] : nil
    }

    private func rows(_ items: [Item], _ data: Readouts) -> some View {
        ForEach(items, id: \.self) { item in field(item, data) }
    }

    private func field(_ item: Item, _ data: Readouts, stored: Bool = false) -> some View {
        LabeledContent(item.title, value: data.label(item) + (stored && data[item] != nil ? " (stored)" : ""))
            .help(
                data.viewOnly
                    ? "View only on this model."
                    : item.extended ? "Read only. Inferred from repeated monitor replies." : "Read only on this Mac.")
    }
}

/// The warning every All controls page shows on an Unconfirmed model.
private struct UnconfirmedModelBanner: View {
    let model: String

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text("View only on the \(model)").fontWeight(.semibold)
                Text(
                    "Experimental support, not tested on this model. Only brightness, contrast and volume change, and the monitor’s locks are unknown. Provided as is, without warranty. Use at your own risk."
                )
                .font(.callout).foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 10))
        .accessibilityElement(children: .combine)
    }
}
