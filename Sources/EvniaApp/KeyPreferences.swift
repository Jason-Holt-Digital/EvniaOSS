import SwiftUI
import EvniaKit

extension BrightnessKeyRouter.System {
    static let preview = Self(trusted: { false }, focusedDisplay: { nil }, install: { _ in nil })
}

@Observable final class KeySettings {
    private let defaults: UserDefaults?
    let router: BrightnessKeyRouter
    var showPreferences = false
    private(set) var status = BrightnessKeyRouter.Status.off
    var enabled: Bool {
        didSet {
            defaults?.set(enabled, forKey: "focusedBrightnessKeys")
            refresh()
        }
    }

    init(model: PanelModel, defaults: UserDefaults?, system: BrightnessKeyRouter.System) {
        self.defaults = defaults
        enabled = defaults?.bool(forKey: "focusedBrightnessKeys") ?? false
        router = BrightnessKeyRouter(
            target: { [weak model] in model?.readyID },
            adjust: { [weak model] id, step in model?.adjustBrightness(displayID: id, step: step) ?? false },
            system: system
        )
        refresh()
    }

    func refresh() { status = router.setEnabled(enabled) }
}

struct KeyPreferences: View {
    @Bindable var settings: KeySettings
    let ready: Bool
    let back: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Button("Back", systemImage: "chevron.left", action: back)
                    .labelStyle(.iconOnly).buttonStyle(.glass).buttonBorderShape(.circle)
                    .controlSize(.large).keyboardShortcut(.cancelAction)
                Text("Settings").font(.title3.weight(.semibold))
            }
            HStack {
                Label("Brightness keys", systemImage: "keyboard").font(.headline)
                Spacer()
                Toggle("Brightness keys", isOn: $settings.enabled)
                    .toggleStyle(.switch).labelsHidden()
            }
            Text("Adjust Evnia in 5% steps when the active window is on this display. Elsewhere, your keys work as usual.")
                .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                switch settings.status {
                case .off:
                    Label("Accessibility required", systemImage: "hand.raised")
                    Text("Evnia needs access to find the focused window and handle brightness keys. It doesn’t record keystrokes.")
                        .foregroundStyle(.secondary)
                case .needsAccessibility:
                    Label("Allow Evnia in Accessibility", systemImage: "hand.raised")
                    Text("In System Settings, open Privacy & Security → Accessibility. Allow Evnia, then retry.")
                        .foregroundStyle(.secondary)
                    HStack {
                        Button("Open Accessibility") {
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                        Button("Retry") { settings.refresh() }
                    }.buttonStyle(.glass)
                case .unavailable:
                    Label("macOS kept control of the keys", systemImage: "exclamationmark.triangle")
                    Button("Retry") { settings.refresh() }.buttonStyle(.glass)
                case .active:
                    Label(ready ? "Ready when Evnia has focus" : "Waiting for Evnia",
                          systemImage: ready ? "checkmark.circle.fill" : "display")
                    Text("Turn this off to return all brightness keys to macOS. Accessibility permission stays unchanged.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
        }
    }
}
