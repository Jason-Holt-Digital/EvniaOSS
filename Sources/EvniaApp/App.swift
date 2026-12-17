import AppKit
import EvniaKit
import SwiftUI

@main
final class MenuApp: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private lazy var model = PanelModel()
    private var keys: KeySettings?
    private var updates: AppUpdates?
    private var detailsWindow: NSWindow?
    private var previousApp: NSRunningApplication?
    #if DEBUG
    private var testWindow: NSPanel?
    #endif

    static func main() {
        let application = NSApplication.shared
        let delegate = MenuApp()
        application.delegate = delegate
        application.setActivationPolicy(.accessory)
        withExtendedLifetime(delegate) { application.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let button = item.button else { return }
        button.image = statusIcon()
        button.setAccessibilityLabel("EvniaOSS display controls")
        button.toolTip = "EvniaOSS display controls"
        button.target = self
        button.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        #if EVNIA_PAUSED
        let controller = NSHostingController(rootView: PausedPanel())
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        updates = AppUpdates()
        #else
        #if DEBUG
        let args = CommandLine.arguments
        if args.contains("--dark") { NSApp.appearance = NSAppearance(named: .darkAqua) }
        if args.contains("--light") { NSApp.appearance = NSAppearance(named: .aqua) }
        popover.appearance = NSApp.appearance
        #if EVNIA_FIXTURE
        let fixture = true
        #else
        let fixture = args.contains("--simulated") || args.contains("--offline")
        #endif
        let preview = fixture || args.contains("--preview-live")
        if preview {
            model = PanelModel(device: PreviewDevice(offline: args.contains("--offline"), live: !fixture,
                                                    noLighting: args.contains("--no-lighting")))
        }
        let settings = KeySettings(model: model, defaults: preview ? nil : .standard,
                                   system: preview ? .preview : .live)
        updates = args.contains("--updates") ? AppUpdates() : nil
        #else
        let fixture = false
        let settings = KeySettings(model: model, defaults: .standard, system: .live)
        updates = AppUpdates()
        #endif
        settings.updates = updates
        EvniaBrightnessActions.register(model: model)
        keys = settings
        let menu = NSMenu()
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit EvniaOSS", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let applicationItem = NSMenuItem()
        applicationItem.submenu = appMenu
        menu.addItem(applicationItem)
        NSApp.mainMenu = menu
        let root = Panel(model: model, settings: settings, fixture: fixture) { [weak self] in
            self?.showControls(simulated: fixture, background: fixture)
        }
        let controller = NSHostingController(rootView: root)
        controller.sizingOptions = [.preferredContentSize]
        popover.contentViewController = controller
        NotificationCenter.default.addObserver(self, selector: #selector(recheck),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        let center = NSWorkspace.shared.notificationCenter
        for event in [NSWorkspace.didWakeNotification, NSWorkspace.screensDidWakeNotification] {
            center.addObserver(self, selector: #selector(recheck), name: event, object: nil)
        }
        for event in [NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification] {
            center.addObserver(self, selector: #selector(sleeping), name: event, object: nil)
        }
        center.addObserver(self, selector: #selector(appActivated),
            name: NSWorkspace.didActivateApplicationNotification, object: nil)
        remember(NSWorkspace.shared.frontmostApplication)
        model.refresh()
        #if !DEBUG
        button.performClick(nil)
        #endif
        #if DEBUG
        if preview {
            Task {
                try? await Task.sleep(for: .milliseconds(700))
                if args.contains("--details") {
                    showControls(simulated: fixture, background: true)
                } else if fixture && args.contains("--test-window") {
                    // NSPopover is not an AXWindow. Host the same controls in a nonactivating
                    // test panel for background accessibility checks, never with live DDC.
                    let window = NSPanel(contentRect: .zero, styleMask: [.titled, .nonactivatingPanel],
                                         backing: .buffered, defer: false)
                    window.title = "Simulated Evnia"
                    window.contentViewController = NSHostingController(rootView: root)
                    window.center()
                    window.orderBack(nil)
                    testWindow = window
                } else {
                    button.performClick(nil)
                }
                if args.contains("--settings") { settings.showPreferences = true }
                try? await Task.sleep(for: .seconds(testWindow == nil && detailsWindow == nil ? 35 : 160))
                NSApp.terminate(nil)
            }
        }
        #endif
        #endif
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { item.button?.performClick(nil) }
        return true
    }

    private func showControls(simulated: Bool, background: Bool = false) {
        popover.performClose(nil)
        if detailsWindow == nil {
            let root = ControlCenter(model: model, simulated: simulated)
            let window = NSWindow(contentViewController: NSHostingController(rootView: root))
            window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
            window.title = "EvniaOSS"
            window.setContentSize(NSSize(width: 810, height: 565))
            window.center()
            window.isReleasedWhenClosed = false
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            detailsWindow = window
        }
        if background {
            detailsWindow?.orderBack(nil)
        } else {
            NSApp.activate()
            detailsWindow?.makeKeyAndOrderFront(nil)
        }
    }

    @objc private func sleeping() { model.disconnect() }

    // Opening EvniaOSS from Finder, the Dock or Spotlight activates it before the panel opens, so the app to
    // hand back to has to be remembered from earlier activations.
    @objc private func appActivated(_ notification: Notification) {
        remember(notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)
    }

    private func remember(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        previousApp = app
    }

    @objc private func recheck() {
        model.disconnect()
        model.refresh(after: .milliseconds(550))
    }

    @objc private func toggle() {
        guard let button = item.button else { return }
        if popover.isShown {
            popover.performClose(nil)
        } else {
            #if !EVNIA_PAUSED
            keys?.refresh()
            model.refresh()
            #endif
            NSApp.activate()
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            // A status item's popover doesn't become key on its own, so its controls would draw in the
            // inactive (greyed) style until hovered.
            popover.contentViewController?.view.window?.makeKey()
        }
    }

    // Brightness keys follow the focused window, so an active EvniaOSS with no window open leaves them
    // with no display to act on. Hand activation back unless the panel opened All controls or another window.
    func popoverDidClose(_ notification: Notification) {
        guard NSApp.isActive, !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) else { return }
        previousApp?.activate()
    }

    private func statusIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 23, height: 18), flipped: false) { _ in
            NSColor.black.set()
            let bezel = NSBezierPath(roundedRect: NSRect(x: 1, y: 4, width: 21, height: 13), xRadius: 2.4, yRadius: 2.4)
            bezel.lineWidth = 1.4
            bezel.stroke()
            NSBezierPath(roundedRect: NSRect(x: 7, y: 0.75, width: 9, height: 1.5), xRadius: 0.75, yRadius: 0.75).fill()
            NSImage(systemSymbolName: "sun.max.fill", accessibilityDescription: nil)?
                .draw(in: NSRect(x: 6.5, y: 5.5, width: 10, height: 10))
            return true
        }
        image.isTemplate = true
        return image
    }
}

#if EVNIA_PAUSED
private struct PausedPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                MonitorGlyph(online: false)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Philips Evnia").font(.title3.weight(.semibold))
                    Text("34M2C5601QA").font(.subheadline).foregroundStyle(.secondary)
                }
            }
            Divider()
            Label("Monitor access paused", systemImage: "pause.circle.fill").font(.headline)
            Text("This build doesn’t read or change the display. Use the monitor menu to check Ambiglow.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Quit EvniaOSS") { NSApplication.shared.terminate(nil) }
                    .buttonStyle(.glass).keyboardShortcut("q", modifiers: .command)
            }
        }.padding(20).frame(width: 320)
    }
}
#endif

#if DEBUG
private actor PreviewDevice: PanelDevice {
    let offline: Bool
    let live: Bool
    let noLighting: Bool
    nonisolated var supportsLightingEdits: Bool { !live && !offline && !noLighting }
    private let simulated: Evnia

    init(offline: Bool, live: Bool, noLighting: Bool) {
        self.offline = offline
        self.live = live
        self.noLighting = noLighting
        let monitor = SimulatedMonitor()
        for (feature, value) in [(Feature.brightness, 67), (.contrast, 52), (.volume, 28)] {
            monitor[code: UInt32(feature.rawValue)]?.current = UInt16(value)
        }
        monitor[code: 0xE2A019]?.current = UInt16(AmbiglowMode.starryNight.rawValue)
        simulated = Evnia(simulating: monitor)
    }

    private var device: Evnia {
        get throws {
            guard !offline else { throw MonitorError.targetMissing }
            return live ? Evnia.shared : simulated
        }
    }

    func poll() async throws -> PanelSnapshot {
        try await device.poll()
    }

    func selectProfile(_ requested: Int, on snapshot: PanelSnapshot) async throws -> PanelSnapshot {
        guard !live else { throw MonitorError.unsupported }
        return try await device.selectProfile(requested, on: snapshot)
    }

    func change(_ level: Level, by edit: Edit, on snapshot: PanelSnapshot) async throws -> Int {
        guard !live else { throw MonitorError.unsupported }
        return try await device.change(level, by: edit, on: snapshot)
    }

    func details(_ page: DetailPage, on snapshot: PanelSnapshot) async throws -> Readouts {
        if noLighting && page == .lighting { throw MonitorError.unsupported }
        return try await device.details(page, on: snapshot)
    }

    func apply(_ change: DetailChange, baseline: Readouts, on snapshot: PanelSnapshot) async throws -> Reading {
        guard !live else { throw MonitorError.unsupported }
        return try await device.apply(change, baseline: baseline, on: snapshot)
    }

    func setRear(_ change: LightingChange, baseline: AmbiglowSnapshot,
                 on snapshot: PanelSnapshot) async throws -> AmbiglowSnapshot {
        guard supportsLightingEdits else { throw MonitorError.unsupported }
        return try await device.setRear(change, baseline: baseline, on: snapshot)
    }
}
#endif
