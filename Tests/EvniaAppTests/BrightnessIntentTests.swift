import AppIntents
import EvniaKit
import Testing

@testable import EvniaApp

@MainActor
private final class IntentDisplay {
    var brightness = 52
    var reads = 0
    var requested: [Int] = []
    var failure: (any Error)?
    var ignoreWrite = false

    var actions: EvniaBrightnessActions {
        EvniaBrightnessActions(
            get: {
                if let failure = self.failure { throw failure }
                self.reads += 1
                return self.brightness
            },
            set: { value in
                if let failure = self.failure { throw failure }
                self.requested.append(value)
                if !self.ignoreWrite { self.brightness = value }
                return self.brightness
            }
        )
    }

    func get() async throws -> Int? {
        EvniaBrightnessActions.registered = actions
        defer { EvniaBrightnessActions.registered = nil }
        return try await GetEvniaBrightness().perform().value
    }

    func set(_ value: Int) async throws -> Int? {
        EvniaBrightnessActions.registered = actions
        defer { EvniaBrightnessActions.registered = nil }
        let intent = SetEvniaBrightness()
        intent.percent = value
        return try await intent.perform().value
    }
}

@Suite(.serialized)
@MainActor
struct BrightnessIntentTests {
    @Test func coldStartUsesRegisteredCallbacks() async throws {
        let f = IntentDisplay()
        let get = GetEvniaBrightness()
        let set = SetEvniaBrightness()
        set.percent = 81
        await #expect(throws: BrightnessShortcutError.unavailable) { try await get.perform() }
        await #expect(throws: BrightnessShortcutError.unavailable) { try await set.perform() }
        EvniaBrightnessActions.registered = f.actions
        defer { EvniaBrightnessActions.registered = nil }
        #expect(f.reads == 0)
        #expect(f.requested.isEmpty)
        #expect(try await get.perform().value == 52)
        #expect(try await set.perform().value == 81)
        #expect(try await GetEvniaBrightness().perform().value == 81)
        #expect(f.requested == [81])
        #expect(f.reads == 2)
    }

    @Test func explicitSetAndFreshRead() async throws {
        let f = IntentDisplay()
        #expect(try await f.get() == 52)
        f.brightness = 0
        #expect(try await f.get() == 0)
        #expect(f.requested.isEmpty)
        for value in [100, 25, 0] {
            #expect(try await f.set(value) == value)
            #expect(try await f.get() == value)
        }
        #expect(f.requested == [100, 25, 0])
    }

    @Test func invalidInputOrReadingNeverBecomesAChange() async {
        let f = IntentDisplay()
        for value in [-1, 101] {
            await #expect(throws: BrightnessShortcutError.outOfRange) { try await f.set(value) }
            f.brightness = value
            await #expect(throws: BrightnessShortcutError.unavailable) { try await f.get() }
        }
        #expect(f.requested.isEmpty)
    }

    @Test func mismatchedReadbackDoesNotReturnRequestedValueOrRetry() async {
        let f = IntentDisplay()
        f.ignoreWrite = true
        await #expect(throws: BrightnessShortcutError.notConfirmed) { try await f.set(30) }
        #expect(f.requested == [30])
        #expect(f.brightness == 52)
    }

    @Test func modeLockBusyOrChangedDisplayRejectsSet() async {
        let f = IntentDisplay()
        let failures: [(MonitorError, BrightnessShortcutError)] = [
            (.unsafeBaseline, .locked), (.busy, .busy), (.connectionChanged, .disconnected),
            (.targetMissing, .disconnected), (.ambiguousTarget, .unavailable),
            (.serviceUnavailable, .disconnected), (.unsupported, .unavailable),
            (.updateNotConfirmed, .notConfirmed), (.invalidReply, .notConfirmed),
            (.transport(-1), .notConfirmed), (.outOfRange, .outOfRange),
        ]
        for (error, expected) in failures {
            f.failure = error
            await #expect(throws: expected) { try await f.set(42) }
            #expect(expected.errorDescription?.isEmpty == false)
        }
        #expect(f.requested.isEmpty)
    }

    @Test func changeFailuresMapToWhatTheShortcutSays() async {
        let f = IntentDisplay()
        let failures: [(ChangeFailure, BrightnessShortcutError)] = [
            (.refused(.notAllowed), .locked), (.refused(.staleBaseline), .notChanged),
            (.refused(.outOfRange), .outOfRange), (.refused(.unsupported), .unavailable),
            (.refused(.disconnected(.connectionChanged)), .disconnected),
            (.refused(.disconnected(.targetMissing)), .disconnected),
            (.refused(.unreadable(.invalidReply)), .unavailable),
            (.unconfirmed(.updateNotConfirmed), .notConfirmed), (.unconfirmed(.connectionChanged), .disconnected),
            (.unconfirmed(.transport(-1)), .notConfirmed), (.unconfirmed(nil), .notConfirmed),
        ]
        for (failure, expected) in failures {
            f.failure = failure
            await #expect(throws: expected, "\(failure)") { try await f.set(42) }
        }
        f.failure = ChangeFailure.refused(.cancelled)
        await #expect(throws: CancellationError.self) { try await f.set(42) }
        #expect(f.requested.isEmpty)
    }

    @Test func readFailureNeverReturnsZero() async {
        let f = IntentDisplay()
        for error in [MonitorError.invalidReply, .transport(-1), .ambiguousTarget] {
            f.failure = error
            await #expect(throws: BrightnessShortcutError.unavailable) { try await f.get() }
        }
        f.failure = MonitorError.targetMissing
        await #expect(throws: BrightnessShortcutError.disconnected) { try await f.get() }
        #expect(f.requested.isEmpty)
    }

    @Test func cancellationBeforeInvocationDoesNotSend() async {
        let f = IntentDisplay()
        let task = Task { @MainActor in try await f.set(30) }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(f.requested.isEmpty)
    }
}
