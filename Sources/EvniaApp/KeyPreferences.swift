import EvniaKit
import ServiceManagement
import SwiftUI

@Observable final class LoginItem {
    private(set) var status = SMAppService.mainApp.status
    private(set) var problem: String?
    var enabled: Bool { status == .enabled || status == .requiresApproval }

    func set(_ enabled: Bool) {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            problem = nil
        } catch {
            problem = error.localizedDescription
        }
        status = SMAppService.mainApp.status
    }

    func refresh() { status = SMAppService.mainApp.status }
}

extension BrightnessKeyRouter.System {
    static let preview = Self(trusted: { false }, focusedDisplay: { nil }, install: { _ in nil })
}

@Observable final class KeySettings {
    private let defaults: UserDefaults?
    let router: BrightnessKeyRouter
    let login: LoginItem?
    var updates: AppUpdates?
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
        login = defaults == nil ? nil : LoginItem()
        enabled = defaults?.bool(forKey: "focusedBrightnessKeys") ?? false
        router = BrightnessKeyRouter(
            target: { [weak model] in model?.readyID },
            adjust: { [weak model] id, step in model?.adjustBrightness(displayID: id, step: step) ?? false },
            system: system
        )
        refresh()
    }

    func refresh() {
        status = router.setEnabled(enabled)
        login?.refresh()
    }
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
                    Text("EvniaOSS needs access to find the focused window and handle brightness keys. It doesn’t record keystrokes.")
                        .foregroundStyle(.secondary)
                case .needsAccessibility:
                    Label("Allow EvniaOSS in Accessibility", systemImage: "hand.raised")
                    Text("In System Settings, open Privacy & Security → Accessibility. Allow EvniaOSS, then retry.")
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
                    Label(
                        ready ? "Ready when Evnia has focus" : "Waiting for Evnia",
                        systemImage: ready ? "checkmark.circle.fill" : "display")
                    Text("Turn this off to return all brightness keys to macOS. Accessibility permission stays unchanged.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if let login = settings.login {
                Divider()
                HStack {
                    Label("Open at login", systemImage: "power").font(.headline)
                    Spacer()
                    Toggle("Open at login", isOn: Binding(get: { login.enabled }, set: { login.set($0) }))
                        .toggleStyle(.switch).labelsHidden()
                }
                if login.status == .requiresApproval {
                    Text(
                        "Allow \(Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "this app") in System Settings → General → Login Items."
                    )
                    .font(.callout).foregroundStyle(.secondary)
                } else if let problem = login.problem {
                    Text(problem).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let updates = settings.updates {
                Divider()
                HStack {
                    Label("Updates", systemImage: "arrow.down.circle").font(.headline)
                    Spacer()
                    Button("Check for Updates…") { updates.check() }.buttonStyle(.glass)
                }
            }
        }
    }
}
