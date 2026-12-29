import AppIntents
import Foundation
import Observation

// Handoff survives a cold launch in memory only. Never start sharing later
// from an old shortcut request or resume an explicitly paused session.
@MainActor @Observable final class SkydiveLaunch {
    static let shared = SkydiveLaunch()
    enum Target { case chosen, carPlay }
    private(set) var pending: Date?
    private var car = false

    func request(car: Bool = false) {
        self.car = car; pending = Date()
        startOnCarScreen()
    }
    /// With CarPlay connected, iOS may open Skydive there instead of on the iPhone.
    func startOnCarScreen() {
        let session = SkydiveSession.shared
        guard car, pending != nil, session.carInFront, consume() != nil else { return }
        session.startFromCar()
    }
    func consume() -> Target? {
        guard let pending else { return nil }
        self.pending = nil
        guard (0...10).contains(-pending.timeIntervalSinceNow) else { return nil }
        return car ? .carPlay : .chosen
    }
}

struct StartSkydiveIntent: AppIntent {
    static let title: LocalizedStringResource = "Start Skydive"
    static let description = IntentDescription("Open Skydive and start sharing your screen and microphone with OpenAI using your sharing preferences.")
    static var supportedModes: IntentModes { .foreground(.immediate) }
    static var authenticationPolicy: IntentAuthenticationPolicy { .requiresLocalDeviceAuthentication }

    @MainActor func perform() async throws -> some IntentResult {
        SkydiveLaunch.shared.request()
        return .result()
    }
}

struct SkydiveShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartSkydiveIntent(), phrases: [
            "Start \(.applicationName)",
            "Start a session in \(.applicationName)"
        ], shortTitle: "Start Skydive", systemImageName: "waveform")
    }
}
