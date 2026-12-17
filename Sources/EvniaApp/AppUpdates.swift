import AppKit
import Sparkle

/// Finds, downloads and installs App updates with Sparkle, on a schedule and on request.
final class AppUpdates {
    private let focus = UpdateFocus()
    private let controller: SPUStandardUpdaterController

    init() {
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil,
                                                  userDriverDelegate: focus)
    }

    func check() {
        controller.checkForUpdates(nil)
    }
}

/// EvniaOSS has no Dock icon and macOS won't activate it unless the user just clicked it, so
/// Sparkle opens a scheduled update alert behind the app in use. The alert floats until it first
/// becomes key, then drops back to the normal level.
private final class UpdateFocus: NSObject, SPUStandardUserDriverDelegate {
    private var lowering: NSObjectProtocol?

    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard handleShowingUpdate, !state.userInitiated else { return }
        // Sparkle shows the alert right after this call returns.
        DispatchQueue.main.async { [self] in
            let sparkle = Bundle(for: SPUStandardUpdaterController.self)
            guard let alert = NSApp.windows.first(where: { window in
                guard window.isVisible, let controller = window.windowController else { return false }
                return Bundle(for: type(of: controller)) == sparkle
            }) else { return }
            alert.level = .floating
            alert.orderFrontRegardless()
            stopLowering()
            lowering = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification,
                                                              object: alert, queue: .main) { [weak self, weak alert] _ in
                MainActor.assumeIsolated {
                    alert?.level = .normal
                    self?.stopLowering()
                }
            }
        }
    }

    private func stopLowering() {
        if let lowering { NotificationCenter.default.removeObserver(lowering) }
        lowering = nil
    }
}
