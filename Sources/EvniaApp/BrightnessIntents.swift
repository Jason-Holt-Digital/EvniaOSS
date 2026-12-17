import AppIntents
import EvniaKit
import Foundation

@MainActor
struct EvniaBrightnessActions {
    let get: @MainActor () async throws -> Int
    let set: @MainActor (Int) async throws -> Int

    static var registered: Self?

    static func register(model: PanelModel) {
        registered = Self(
            get: { try await model.freshBrightness() },
            set: { try await model.setBrightnessAndConfirm($0) })
    }

    static func run(setting percent: Int? = nil) async throws -> Int {
        try Task.checkCancellation()
        guard let registered else { throw BrightnessShortcutError.unavailable }
        do {
            if let percent {
                guard (0...100).contains(percent) else { throw BrightnessShortcutError.outOfRange }
                let confirmed = try await registered.set(percent)
                guard confirmed == percent else { throw BrightnessShortcutError.notConfirmed }
                return confirmed
            }
            let current = try await registered.get()
            guard (0...100).contains(current) else { throw BrightnessShortcutError.unavailable }
            return current
        } catch let failure as ChangeFailure {
            switch failure {
            case .refused(.notAllowed): throw BrightnessShortcutError.locked
            case .refused(.staleBaseline): throw BrightnessShortcutError.notChanged
            case .refused(.outOfRange): throw BrightnessShortcutError.outOfRange
            case .refused(.unsupported), .refused(.unreadable): throw BrightnessShortcutError.unavailable
            case .refused(.cancelled): throw CancellationError()
            case .refused(.disconnected(let reason)): throw shortcutError(reason, reading: percent == nil)
            case .unconfirmed(let reason?): throw shortcutError(reason, reading: percent == nil)
            case .unconfirmed(nil): throw BrightnessShortcutError.notConfirmed
            }
        } catch let error as MonitorError {
            throw shortcutError(error, reading: percent == nil)
        }
    }

    private static func shortcutError(_ error: MonitorError, reading: Bool) -> BrightnessShortcutError {
        switch error {
        case .busy: .busy
        case .unsafeBaseline: .locked
        case .outOfRange: .outOfRange
        case .connectionChanged, .targetMissing, .serviceUnavailable: .disconnected
        case .ambiguousTarget, .unsupported: .unavailable
        case .updateNotConfirmed: .notConfirmed
        default: reading ? .unavailable : .notConfirmed
        }
    }
}

nonisolated enum BrightnessShortcutError: LocalizedError, CustomLocalizedStringResourceConvertible {
    case outOfRange, unavailable, disconnected, locked, notChanged, notConfirmed, busy

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .outOfRange: "Enter a whole number from 0 to 100."
        case .unavailable: "Couldn’t read brightness. Check that one supported Evnia is connected and awake."
        case .disconnected: "Display disconnected. Connect your Evnia and try again."
        case .locked: "Not changed. The current display mode locks brightness. Change modes on the Evnia first."
        case .notChanged: "Not changed. The Evnia changed while the shortcut ran. Try again."
        case .notConfirmed: "Couldn’t confirm the Evnia’s brightness. Check its current value."
        case .busy: "Not changed. Another display change is in progress. Try again when it finishes."
        }
    }

    var errorDescription: String? { String(localized: localizedStringResource) }
}

struct GetEvniaBrightness: AppIntent {
    static var title: LocalizedStringResource { "Get Evnia Brightness" }
    static var description: IntentDescription {
        "Read the connected Evnia’s brightness as a percentage from 0 to 100."
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        .result(value: try await EvniaBrightnessActions.run())
    }
}

struct SetEvniaBrightness: AppIntent {
    static var title: LocalizedStringResource { "Set Evnia Brightness" }
    static var description: IntentDescription {
        "Set the connected Evnia’s brightness and return the percentage it confirms."
    }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresAuthentication }

    @Parameter(
        title: "Brightness (%)", controlStyle: .field, inclusiveRange: (0, 100),
        inputConnectionBehavior: .never)
    var percent: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Set Evnia brightness to \(\.$percent)%")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Int> {
        .result(value: try await EvniaBrightnessActions.run(setting: percent))
    }
}
