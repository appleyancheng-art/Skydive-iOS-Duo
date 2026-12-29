import AppIntents
import OSLog

/// The widget needs this type to draw its button, but it always runs in the app.
///
/// The microphone only starts while Skydive is open, and iOS won't open an app on
/// a locked iPhone. So begin in the background: the first try makes iOS ask for
/// Face ID or the passcode, and a second try follows once the iPhone is unlocked.
struct StartCarPlayIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Skydive on CarPlay"
    static let description = IntentDescription("Open Skydive and start sharing your CarPlay screen and microphone with OpenAI using your sharing preferences.")
    static var supportedModes: IntentModes { [.background,.foreground(.dynamic)] }
    // Runs while locked only to wait. Nothing is shared until Skydive is open.
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var allowedExecutionTargets: IntentExecutionTargets { .main }
    /// Set by the app at launch. Stay empty in the widget.
    @MainActor static var start: (() -> Void)?
    @MainActor static var unlocked: (() -> Bool)?

    @MainActor func perform() async throws -> some IntentResult {
        let log = Logger(subsystem:"com.skydive.carplay",category:"start")
        // iOS ends a background intent after about 30 seconds.
        let deadline = ContinuousClock.now.advanced(by:.seconds(25))
        do {
            try await continueInForeground(alwaysConfirm:false)
        } catch {
            log.notice("Not opened yet: \(error.localizedDescription,privacy:.public)")
            var locked = false
            while true {
                try await Task.sleep(for:.milliseconds(200))
                guard ContinuousClock.now < deadline else { log.notice("Not unlocked in time"); throw error }
                // Files stay readable for a few seconds after locking, so wait
                // for the change rather than trusting the first answer.
                if Self.unlocked?() != true { locked = true } else if locked { break }
            }
            log.notice("Unlocked, trying again")
            try await continueInForeground(alwaysConfirm:false)
        }
        log.notice("Opened")
        Self.start?()
        return .result()
    }
}
