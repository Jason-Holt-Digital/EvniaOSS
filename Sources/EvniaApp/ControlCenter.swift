import SwiftUI
import EvniaKit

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
        case .firmware: "cpu"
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
                        Text(simulated ? "Simulated" : "34M2C5601QA").font(.caption).foregroundStyle(.secondary)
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
                            if page == .lighting && model.snapshot != nil { model.loadLighting(force: true) }
                            else { model.refresh() }
                        }
                        .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                        .controlSize(.large).keyboardShortcut("r", modifiers: .command)
                        .disabled(model.refreshing || model.profileBusy || model.lightingBusy || model.shortcutBusy || Level.allCases.contains(where: model.pending))
                        .help("Refresh display readings (⌘R). Philips extensions are inferred from repeated replies.")
                    }
                }
                .padding(.horizontal, 22).padding(.top, 14)
                if page == .firmware {
                    Firmware()
                } else if model.snapshot == nil {
                    if model.refreshing {
                        ProgressView("Checking display…").frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ContentUnavailableView("Display unavailable", systemImage: "display",
                                               description: Text("Connect one Evnia 34M2C5601QA and refresh."))
                    }
                } else if page == .lighting {
                    LightingView(model: model)
                } else {
                    DetailContent(model: model, page: page)
                        .id(LoadKey(page: page, revision: model.revision,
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

private struct Firmware: View {
    var body: some View {
        Form {
            Section("Last seen in Windows · 16 December 2026") {
                LabeledContent("Monitor", value: "V100")
                LabeledContent("USB hub", value: "V0137")
            }
            Section("How to check for updates") {
                Text("These versions came from Precision Center, not a live check. This Mac doesn’t check or install firmware updates.")
                Text("Connect the display and USB data to a Windows PC. In Evnia Precision Center, choose Setup → Firmware Update.")
            }
        }.formStyle(.grouped)
    }
}

private struct DetailContent: View {
    let model: PanelModel
    let page: DetailPage
    @State private var data: Readouts?
    @State private var error: String?
    @State private var saving = false
    @State private var confirmSound = false

    var body: some View {
        Group {
            if let error {
                ContentUnavailableView("Refresh needed", systemImage: "exclamationmark.triangle",
                                       description: Text(error))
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
                .disabled(saving || model.profileBusy)
                .overlay(alignment: .topTrailing) {
                    if saving { ProgressView().controlSize(.small).padding() }
                }
            } else {
                ProgressView("Reading \(page.rawValue)…").controlSize(.small)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task {
            do { data = try await model.details(page) }
            catch { self.error = "The display didn’t return a consistent reading. Check the connection and try again." }
        }
    }

    private func apply(_ change: DetailChange) {
        guard let data, !saving else { return }
        let revision = model.revision
        saving = true
        Task {
            defer { saving = false }
            do { self.data = try await model.change(change, baseline: data, revision: revision) }
            catch { self.error = "The setting changed elsewhere or the display didn’t confirm the request. Refresh before editing." }
        }
    }

    @ViewBuilder private func picture(_ data: Readouts) -> some View {
        Section {
            SmartImageMenu(model: model, current: data[.profile], compact: false)
            level(.brightness, "Brightness")
            level(.contrast, "Contrast")
            if let raw = data[.sharpness], data.isSDR {
                Picker("Sharpness", selection: Binding(get: { raw }, set: { apply(.sharpness($0)) })) {
                    ForEach(0...10, id: \.self) { step in Text("\(step * 10)%").tag(step) }
                }
            } else { field(.sharpness, data) }
        } header: { Text("Adjustments") }
        Section {
            field(.smartContrast, data)
            field(.temperature, data)
            field(.gamma, data)
            field(.colorSpace, data)
        } header: { Text("Monitor settings") }
          footer: { Text("Change color on the monitor. EasyRead and LowBlue lock color settings.") }
    }

    @ViewBuilder private func level(_ level: Level, _ title: String) -> some View {
        LabeledContent(title) {
            if let lock = model.snapshot?.restrictions[level] {
                Label(lock, systemImage: "lock")
            } else if let value = model.value(level) {
                if model.pending(level) { ProgressView().controlSize(.mini) }
                Slider(value: Binding(get: { Double(value) }, set: { model.set(level, to: Int($0.rounded())) }),
                       in: 0...100) { Text(title) }.labelsHidden().frame(width: 180)
                    .accessibilityValue("\(value) percent").disabled(model.shortcutBusy)
                Text("\(value)%").foregroundStyle(.primary).monospacedDigit().frame(width: 44, alignment: .trailing)
            } else {
                Text(model.failed.contains(level) ? "Not confirmed. Refresh." : "Unavailable")
            }
        }
    }

    @ViewBuilder private func audio(_ data: Readouts) -> some View {
        Section("Monitor speakers") {
            if let raw = data[.mute] {
                Toggle("Mute speakers", isOn: Binding(get: { raw == 1 }, set: {
                    if $0 { apply(.mute(true)) } else { confirmSound = true }
                }))
                .toggleStyle(.switch)
                .confirmationDialog("Unmute the monitor speakers?", isPresented: $confirmSound,
                                    titleVisibility: .visible) {
                    Button("Unmute") { apply(.mute(false)) }
                    Button("Cancel", role: .cancel) {}
                }
            } else { field(.mute, data) }
            level(.volume, "Volume")
        }
        Section {
            field(.audioSource, data, stored: data[.multiView] == 0)
        } footer: { Text("Separate audio source selection requires MultiView.") }
    }

    @ViewBuilder private func gaming(_ data: Readouts) -> some View {
        Section {
            if let current = data[.response], data[.multiView] == 0 {
                Picker("SmartResponse", selection: Binding(get: { current }, set: { apply(.response($0)) })) {
                    ForEach(0..<4, id: \.self) { step in Text(["Off", "Fast", "Faster", "Fastest"][step]).tag(step) }
                }
            } else { field(.response, data) }
            field(.adaptiveSync, data)
            field(.mbr, data, stored: data[.adaptiveSync] == 1)
            field(.mbrSync, data, stored: data[.adaptiveSync] == 0)
            field(.lowLag, data, stored: data[.sniper] != 0)
        } header: { Text("Motion") }
          footer: { Text("Smart MBR uses strobing and can lock brightness. MultiView disables gaming adjustments.") }
        Section {
            field(.crosshair, data)
            field(.shadows, data, stored: !data.isSDR)
            field(.sniper, data, stored: !data.isSDR)
            if data[.sniper] != 0 { field(.sniperLocation, data) }
        } header: { Text("Overlays") }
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
                Text("SmartFrame requires SDR with MultiView and Smart Sniper off. Standard and EasyRead disable it.")
            }
        case .sources:
            Section("Video") { rows([.input, .automatic], data) }
            Section { rows([.usbMode, .kvm, .standby], data) }
            footer: {
                Text("USB and KVM changes can move peripherals or interrupt the connection. Change them on the monitor.")
            }
        case .multi:
            Section {
                field(.multiView, data)
                field(.input, data)
                if let packed = data[.input], data[.multiView] != 0 {
                    LabeledContent("Second source", value: [0x21: "HDMI 1", 0x22: "HDMI 2", 0x2F: "DisplayPort",
                                                          0x35: "USB-C 1"][packed >> 8] ?? "Unavailable")
                }
                if data[.multiView] == 0x100 { field(.pip, data) }
            } footer: { Text("Use the monitor menu to change the layout or swap sources. Switching can interrupt video.") }
        case .screen:
            Section {
                field(.scaling, data)
                field(.pixelOrbiting, data, stored: data[.multiView] != 0)
                field(.scan, data)
            } footer: { Text("Use the monitor menu to change screen geometry. Scaling and overscan can crop the desktop.") }
        case .menus:
            Section("Indicators") {
                if let value = data[.led] {
                    Picker("Indicator light", selection: Binding(get: { value }, set: { apply(.indicator($0)) })) {
                        Text("Off").tag(0)
                        ForEach(1...4, id: \.self) { Text("Level \($0)").tag($0) }
                    }
                } else { field(.led, data) }
                if let raw = data[.resolutionNotice] {
                    Toggle("Resolution notice", isOn: Binding(get: { raw == 2 }, set: { apply(.resolutionNotice($0)) }))
                        .toggleStyle(.switch)
                } else { field(.resolutionNotice, data) }
            }
            Section { rows([.language, .timeout, .transparency, .menuX, .menuY], data) }
            header: { Text("Monitor menu") }
        default: EmptyView()
        }
    }

    private func rows(_ items: [Item], _ data: Readouts) -> some View {
        ForEach(items, id: \.self) { item in field(item, data) }
    }

    private func field(_ item: Item, _ data: Readouts, stored: Bool = false) -> some View {
        LabeledContent(item.title, value: data.label(item) + (stored && data[item] != nil ? " (stored)" : ""))
            .help(item.extended ? "Read only. Inferred from repeated monitor replies." : "Read only on this Mac.")
    }
}
