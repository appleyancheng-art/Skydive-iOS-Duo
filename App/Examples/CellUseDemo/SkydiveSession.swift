import AVFAudio
import SwiftUI

/// The one session shared by the iPhone and CarPlay screens. CarPlay can open
/// Skydive on a locked iPhone, when the iPhone screen doesn't exist yet.
@MainActor @Observable final class SkydiveSession {
    static let shared = SkydiveSession()
    let model = ProbeModel()
    let account = GlideAccount()
    let live = GlideLive()
    var problem = ""
    /// The iPhone screen shows phone setup when this is set.
    var needsSetup = false
    private(set) var starting = false
    /// What the current start waits for, if the user can help.
    private(set) var wait: StartNetwork.Wait?
    /// The phone is connected and shows the chosen screen, so cellular data may come back.
    private(set) var linked = false
    /// iOS refused the phone connection because of cellular data.
    @ObservationIgnored private(set) var blocked = false
    @ObservationIgnored private let network = StartNetwork.shared
    @ObservationIgnored private var startTask: Task<Void,Never>?
    @ObservationIgnored private var startingCar = false
    @ObservationIgnored private var phonePhase = ScenePhase.background
    @ObservationIgnored private(set) var carInFront = false
    @ObservationIgnored private var applied: ScenePhase?

    /// Off unless the user turns it on: starting shares the car's screen and microphone.
    static let startOnOpenKey = "skydive.startOnCarOpen"

    // MARK: Which screen is in front

    func phoneChanged(_ phase: ScenePhase) {
        phonePhase = phase
        if phase == .active {
            account.restoreIfNeeded()
            // Files can't be saved while the iPhone is locked.
            ReplyInbox.shared.retry()
            live.diagnostics.retry()
        }
        applyPhase()
    }

    func carChanged(inFront: Bool) {
        let opened = inFront && !carInFront
        carInFront = inFront
        applyPhase()
        if inFront { SkydiveLaunch.shared.startOnCarScreen() }
        if opened, UserDefaults.standard.bool(forKey:Self.startOnOpenKey) { startFromCar() }
    }

    private func applyPhase() {
        // Skydive on the car screen keeps a CarPlay session in front. It must not
        // affect an iPhone session, which only touches the phone after Skydive leaves it.
        let phase = carInFront && (startingCar || live.car) ? .active : phonePhase
        guard phase != applied else { return }
        applied = phase
        if phase == .background {
            // Leaving is what the user was asked to do.
            if starting && (wait == .reopen || wait == .lockPhone) { CellularAutomation.expect() }
            else if starting && startingCar { problem = String(localized:"Stay in Skydive while the session connects.") }
            startTask?.cancel()
            live.background(true)
        }
        if phase == .active { live.background(false) }
        model.sceneChanged(isBackground:phase == .background,streamingAudio:live.streaming)
    }

    // MARK: Start and stop

    /// Start from the CarPlay screen. Permissions and setup need the iPhone.
    func startFromCar() {
        guard !starting, !live.active, !account.busy else { return }
        account.restoreIfNeeded()
        let saved = UserDefaults.standard
        guard account.signedIn else {
            problem = UIApplication.shared.isProtectedDataAvailable
                ? String(localized:"Finish setup in Skydive on your iPhone.") : String(localized:"Unlock this iPhone and try again.")
            return
        }
        guard saved.bool(forKey:"glide.connectedOnce"), saved.bool(forKey:"skydive.shareConsent.v2"),
              AVAudioApplication.shared.recordPermission == .granted else {
            problem = String(localized:"Finish setup in Skydive on your iPhone.")
            return
        }
        start(car:true)
    }

    func start(car: Bool) {
        guard !starting, !live.active, account.signedIn else { return }
        ReplyReader.shared.stop()
        problem = ""
        starting = true
        linked = false
        blocked = false
        wait = nil
        startingCar = car
        applyPhase()
        let tap = ProcessInfo.processInfo.systemUptime
        StartLog.shared.begin(self,car:car)
        startTask = Task {
            defer { starting = false; startingCar = false; blocked = false; wait = nil; startTask = nil }
            do {
                guard !Task.isCancelled else { return }
                var meter = Task { await account.usage() }
                // Checked alongside, so a normal start doesn't take longer.
                var online = Task { await StartNetwork.online() }
                let cellular = network.onCellular
                do {
                    defer { online.cancel(); skydive_capture_hold(false) }
                    let retried = try await linkPhone(online)
                    // Before cellular data comes back: switching screens fails after it.
                    if car {
                        StartLog.shared.openingCarPlay()
                        try await model.openCarPlay()
                    }
                    // From here on cellular data can return at any time.
                    if retried { skydive_capture_hold(true) }
                    linked = true
                    if retried || network.onCellular != cellular {
                        // That answer came from another network.
                        online.cancel()
                        online = Task { await StartNetwork.online() }
                    }
                    if await !isOnline(online) {
                        try await waitForInternet()
                        meter.cancel()
                        meter = Task { await account.usage() }
                    }
                    if retried { try await resumeScreen() }
                }
                catch {
                    meter.cancel()
                    if linked {
                        skydive_carplay_select(false)
                        if model.hasSession && !model.closing { await model.stop() }
                    }
                    throw error
                }
                guard !Task.isCancelled, applied == .active, !model.backgrounded, account.signedIn else {
                    meter.cancel()
                    skydive_carplay_select(false)
                    if !model.closing { await model.stop() }
                    return
                }
                // iOS can't show permission prompts on a locked iPhone.
                live.start(model,account,meter:meter,tappedAt:tap,car:car,prompts:phonePhase == .active)
                if !live.active { skydive_carplay_select(false) }
            } catch {
                StartLog.shared.failed(error,device:model.lastFailure)
                guard !Task.isCancelled, !(error is CancellationError) else { return }
                explain(error)
            }
        }
    }

    func cancelStart() { startTask?.cancel() }

    /// A running automation makes the change itself.
    private func ask(_ change: StartNetwork.Wait) { wait = CellularAutomation.running || (blocked && CellularAutomation.waiting > 0) ? nil : change }

    /// Connect to the phone. While iOS refuses because of cellular data, say so and
    /// keep trying: turning it off is enough to go on. True if it took more than one try.
    private func linkPhone(_ online: Task<Bool,Never>) async throws -> Bool {
        let begin = ContinuousClock.now, deadline = begin.advanced(by:.seconds(60))
        var others = 0, retried = false, again = false
        while true {
            do {
                try await model.restorePhone()
                wait = nil
                blocked = false
                return retried
            } catch GlideReconnectError.unavailable where retried && !again {
                // A connection made just as the network changed can stay silent.
                again = true
                StartLog.shared.failed(GlideReconnectError.unavailable,device:model.lastFailure)
                try await Task.sleep(for:.milliseconds(300))
            } catch GlideReconnectError.refused {
                let cellular = network.onCellular
                // Say so before the automation switches cellular data for nothing. Where
                // the service works without a VPN, the start goes on.
                if !retried && cellular && !network.fullVPN {
                    let reachable = await online.value
                    try Task.checkCancellation()
                    if !reachable && !network.fullVPN { throw GlideReconnectError.vpnOff }
                }
                retried = true
                blocked = cellular
                wait = nil
                // A start as soon as Skydive opens can be ahead of the automation.
                if cellular && ContinuousClock.now - begin > .seconds(4) {
                    // While Skydive is on the iPhone's screen, opening it in the car
                    // doesn't count as opening it, so the automation doesn't run.
                    ask(!CellularAutomation.ready ? .cellularOff : carInFront && phonePhase == .active ? .lockPhone : .reopen)
                }
                // The VPN needs a moment to move to the other network.
                if !cellular { others += 1 }
                guard ContinuousClock.now < deadline, others < 8 else { throw GlideReconnectError.refused }
                for _ in 0..<10 {
                    try await Task.sleep(for:.milliseconds(200))
                    if cellular && !network.onCellular { break }
                }
            }
        }
    }

    /// The first check may still be running. Ask for help only if it takes long.
    private func isOnline(_ check: Task<Bool,Never>) async -> Bool {
        let hint = Task {
            try await Task.sleep(for:.milliseconds(1500))
            ask(network.missing)
        }
        defer { hint.cancel() }
        let online = await check.value
        if online { wait = nil }
        return online
    }

    /// The phone stays connected during this wait.
    private func waitForInternet() async throws {
        let deadline = ContinuousClock.now.advanced(by:.seconds(60))
        while await !StartNetwork.online() {
            try Task.checkCancellation()
            guard model.hasSession else { throw GlideReconnectError.dropped }
            guard ContinuousClock.now < deadline else { throw GlideReconnectError.offline }
            ask(network.missing)
            try await Task.sleep(for:.milliseconds(500))
        }
        try Task.checkCancellation()
        wait = nil
    }

    /// Take screenshots again once the network has settled, and check that they arrive.
    private func resumeScreen() async throws {
        try await network.settle()
        skydive_capture_hold(false)
        let resumed = Date(), deadline = ContinuousClock.now.advanced(by:.seconds(8))
        while model.latestFrame.map({ $0.metadata.receivedAt <= resumed }) ?? true {
            guard model.hasSession, ContinuousClock.now < deadline else { throw GlideReconnectError.dropped }
            try await Task.sleep(for:.milliseconds(40))
        }
    }

    /// For the automation: until the phone is connected, the start ends or time is up.
    func waitForLink() async {
        let begin = ContinuousClock.now
        while ContinuousClock.now < begin.advanced(by:.seconds(25)) {
            if live.active || (starting && linked) { return }
            // Opening the app takes a moment before the start begins.
            if !starting && ContinuousClock.now > begin.advanced(by:.seconds(4)) { return }
            do { try await Task.sleep(for:.milliseconds(100)) } catch { return }
        }
    }

    func stop() {
        cancelStart()
        live.stop()
        // After stopping, so that the end of a reply can't resume the session.
        ReplyReader.shared.stop()
    }

    private func explain(_ error: Error) {
        switch error as? GlideReconnectError {
        case .pairing, .choose:
            needsSetup = true
            if startingCar { problem = String(localized:"Finish setup in Skydive on your iPhone.") }
        case .tunnel: problem = String(localized:"回环未通，请确认 Clash Mi 等应用的 10.7.0.1 回环已生效。")
        case .network: problem = String(localized:"Check Wi-Fi and Skydive’s Local Network permission, then try again.")
        case .geometry: problem = "屏幕方向或尺寸尚未稳定，请保持当前屏幕亮起并重试。"
        case .blackScreen: problem = "捕获到黑屏，请保持目标屏幕亮起再试。"
        case .carPlay: problem = String(localized:"CarPlay isn’t connected. Connect it and try again, or choose iPhone.")
        case .refused:
            problem = network.onCellular
                ? String(localized:"iOS blocks phone control while the VPN uses cellular. Turn off cellular data, start again, then turn it on once connected.")
                : network.fullVPN
                ? String(localized:"Skydive couldn’t reach this iPhone. Check Wi-Fi and tap Start to retry.")
                : String(localized:"Your VPN app is off. Turn it on, then tap Start again.")
        case .vpnOff: problem = String(localized:"Your VPN app is off. Turn it on, then tap Start again.")
        case .dropped: problem = String(localized:"The iPhone connection was lost. Reopen Skydive, then tap Start.")
        case .offline: problem = String(localized:"Check your network and start another session.")
        case .busy: problem = String(localized:"Phone control is busy. Try again in a moment.")
        default:
            switch model.lastFailure {
            case .needsPairing, .corruptPairingRecord, .peerAuthenticationFailed:
                problem = String(localized:"Skydive couldn’t verify your pairing. Open Settings, then Phone control to pair again.")
            case .developerModeDisabled: problem = String(localized:"Turn on Developer Mode in Settings under Privacy & Security.")
            case .deviceLocked: problem = String(localized:"Unlock this iPhone and try again.")
            default: problem = String(localized:"Skydive couldn’t reach this iPhone. Check Wi-Fi and tap Start to retry.")
            }
        }
    }

    // MARK: CarPlay screen

    var carScreen: CarPlayScreen {
        CarPlayScreen(.init(starting:starting,wait:wait?.title ?? "",active:live.active,connected:live.connected,paused:live.paused,
                            audioReady:live.audioReady,issue:live.issue,note:live.note?.kind,
                            problem:problem.isEmpty ? live.message : problem))
    }

    func perform(_ action: CarPlayScreen.Action) {
        switch action {
        case .start: startFromCar()
        case .stop: stop()
        case .pause: ReplyReader.shared.stop(); live.pause()
        case .resume: live.resumeFromButton(model)
        }
    }

    /// Read a reply in the car, or stop if it is being read. A live session pauses so
    /// the assistant doesn't hear its own answer, and listens again afterwards.
    func readAloud(_ reply: SavedReply) {
        let reader = ReplyReader.shared
        let same = reader.reading == reply.id
        // Ending the current reply resumes the session that it paused.
        reader.stop()
        guard !same, !starting, !live.active || live.streaming || live.paused else { return }
        let pausing = live.streaming
        if pausing { live.pause() }
        reader.read(reply) { [self] in
            if pausing && live.paused && live.issue == nil { live.resume(model) }
        }
    }

    func stopReading() { ReplyReader.shared.stop() }
}
