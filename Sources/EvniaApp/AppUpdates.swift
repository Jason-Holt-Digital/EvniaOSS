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
/// Sparkle opens a scheduled update alert behind the app in use. Floating keeps the alert on top.
private final class UpdateFocus: NSObject, SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem,
                                                   state: SPUUserUpdateState) {
        guard handleShowingUpdate else { return }
        // Sparkle shows the alert right after this call returns.
        DispatchQueue.main.async {
            let sparkle = Bundle(for: SPUStandardUpdaterController.self)
            for window in NSApp.windows where window.isVisible {
                if let controller = window.windowController, Bundle(for: type(of: controller)) == sparkle {
                    window.level = .floating
                    window.orderFrontRegardless()
                }
            }
        }
    }
}
