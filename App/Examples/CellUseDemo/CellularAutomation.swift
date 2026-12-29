import AppIntents
import Foundation

/// For an automation that runs in the background when Skydive opens, also on a locked
/// iPhone. It waits for a start that iOS refuses over cellular. Only then does the
/// automation turn cellular data off, run `WaitForPhoneIntent` and turn it on again.
struct NeedsCellularOffIntent: AppIntent {
    static let title: LocalizedStringResource = "Check if Cellular Must Be Off"
    static let description = IntentDescription("Waits up to 25 seconds for you to start a session. The result is true if cellular data must be turned off for Skydive to connect.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor func perform() async throws -> some IntentResult & ReturnsValue<Bool> {
        .result(value:await CellularAutomation.waitUntilNeeded())
    }
}

/// Never throws and never starts anything, so cellular data always comes back on.
struct WaitForPhoneIntent: AppIntent {
    static let title: LocalizedStringResource = "Wait Until Phone Is Connected"
    static let description = IntentDescription("Waits up to 25 seconds until Skydive controls this phone. Turn cellular data on after this action.")
    static var supportedModes: IntentModes { .background }
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }

    @MainActor func perform() async throws -> some IntentResult {
        await SkydiveSession.shared.waitForLink()
        return .result()
    }
}

/// Apps can't switch cellular data, but an automation can. It runs in the background
/// each time Skydive opens, waits for a start that iOS refuses, and switches it.
@MainActor enum CellularAutomation {
    private static var last: ContinuousClock.Instant?
    /// It switches cellular data by itself, so nobody has to be asked.
    static var running: Bool { last.map { ContinuousClock.now - $0 < .seconds(15) } ?? false }

    private static let key = "skydive.cellularAutomation"
    /// An automation ran the last time Skydive opened. It only waits for a while, and
    /// opening Skydive again runs it again.
    static var ready: Bool { UserDefaults.standard.bool(forKey:key) }
    /// If it doesn't run after Skydive reopens, the next start asks for something else.
    static func expect() { UserDefaults.standard.set(false,forKey:key) }

    /// An automation is waiting, which needs neither the iPhone's screen nor a tap.
    private(set) static var waiting = 0

    fileprivate static func waitUntilNeeded() async -> Bool {
        let session = SkydiveSession.shared
        waiting += 1
        UserDefaults.standard.set(true,forKey:key)
        defer { waiting -= 1 }
        // iOS ends a background intent after about 30 seconds.
        let deadline = ContinuousClock.now.advanced(by:.seconds(25))
        while ContinuousClock.now < deadline, !session.live.active {
            // Opening Skydive twice runs two automations. Only one may switch.
            if session.blocked && !running {
                last = .now
                StartLog.shared.shortcut("automation")
                return true
            }
            do { try await Task.sleep(for:.milliseconds(100)) } catch { return false }
        }
        return false
    }
}
