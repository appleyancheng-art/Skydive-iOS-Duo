import AVFoundation
import UIKit
import UserNotifications
import CellUse
import CellUseRuntime
import DeviceHubClient
import DeviceHubCore
import DeviceHubMedia
import Foundation
@preconcurrency import WebRTC

private struct IncomingEvent: Sendable {
    let data: Data
    let arrival: Double
}

private struct IncomingFeedback: Sendable {
    let feedback: FastFeedback
    let arrival: Double
}

private final class Events: NSObject, RTCDataChannelDelegate {
    let stream: AsyncStream<IncomingEvent>
    let feedbackStream: AsyncStream<IncomingFeedback>
    let queue = CommandQueue()
    private let sink: AsyncStream<IncomingEvent>.Continuation
    private let feedbackSink: AsyncStream<IncomingFeedback>.Continuation
    override init() {
        (stream,sink) = AsyncStream.makeStream(of:IncomingEvent.self,bufferingPolicy:.bufferingOldest(128))
        (feedbackStream,feedbackSink) = AsyncStream.makeStream(of:IncomingFeedback.self,bufferingPolicy:.bufferingOldest(256))
        super.init()
    }
    func dataChannelDidChangeState(_ dataChannel: RTCDataChannel) {
        if dataChannel.readyState == .closed {
            sink.finish()
            feedbackSink.finish()
        }
    }
    func dataChannel(_ dataChannel: RTCDataChannel, didReceiveMessageWith buffer: RTCDataBuffer) {
        let arrival = ProcessInfo.processInfo.systemUptime
        if let fast = ReplyPipeline.extractFastFeedback(from:buffer.data) {
            if case .ignore = fast { return }
            if case .dropped = feedbackSink.yield(IncomingFeedback(feedback:fast,arrival:arrival)) {
                if case .inkBatch = fast {
                    queue.add(.other,at:arrival)
                    if case .dropped = sink.yield(IncomingEvent(data:buffer.data,arrival:arrival)) { sink.finish() }
                }
            }
            return
        }
        queue.add(CommandQueue.kind(buffer.data),at:arrival)
        if case .dropped = sink.yield(IncomingEvent(data:buffer.data,arrival:arrival)) { sink.finish() }
    }
    func finish() {
        sink.finish()
        feedbackSink.finish()
    }
}

@MainActor @Observable final class GlideLive {
    private static let ssl: Void = { RTCInitializeSSL() }()
    @ObservationIgnored private var capture: SkydiveAudio?
    @ObservationIgnored private var callFactory: RTCPeerConnectionFactory?
    private(set) var active = false
    private(set) var connected = false
    private(set) var message = ""
    private(set) var note: SessionNote?
    private var lastHelp: (text:String, time:Double)?
    private var lastServerReplyAt = -Double.infinity
    private var noteExpiry: Task<Void,Never>?
    private var acceptingNotesSince = Double.infinity

    private func display(_ next: SessionNote?, arrival: Double? = nil) {
        guard streaming else { return }
        let now = ProcessInfo.processInfo.systemUptime
        if ReplyPipeline.shouldIgnoreDisplay(
            incoming:next,
            current:note,
            isLocal:arrival == nil,
            sinceLastServerReply:now - lastServerReplyAt
        ) { return }
        if let next, next.kind == .help, arrival == nil {
            if let lastHelp, lastHelp.text == next.text, now - lastHelp.time < 15 { return }
            lastHelp = (next.text,now)
        }
        // Each saved screenshot gets its own notice, even with the same text.
        guard note != next || arrival != nil || next?.kind == .done else { return }
        let start = ProcessInfo.processInfo.systemUptime
        noteExpiry?.cancel()
        note = next
        // Anything the assistant says may be a question. Its progress labels show that it works.
        if let next, let arrival, next.kind == .help, approval == .confirm { textDraft.question(arrival:arrival) }
        if let next, arrival != nil {
            if next.kind == .progress { autoContinue.heard(at:start) } else { autoContinue.spoke() }
        }
        if let next, next.needsAlert, arrival != nil {
            lastServerReplyAt = start
        }
        var islandRequested: Bool?
        if let next {
            let hidePreview = next.hidesPreview && UserDefaults.standard.bool(forKey:"replies.private")
            let preview = next.islandPreview(hidden:hidePreview)
            if next.needsAlert {
                let requested = activity.requestReply(preview,hidden:hidePreview)
                islandRequested = requested
                if !requested && leftApp {
                    deliverFallbackNotification(preview,hidden:hidePreview)
                }
            } else {
                activity.update(.feedback(preview))
            }
        } else {
            activity.update(audioReady ? .sharing : .ready)
        }
        diagnostics.record(.feedback,.processed,since:start,arrival:arrival,
            notice:next.flatMap { GlideReport.Notice(rawValue:$0.kind.rawValue) } ?? .cleared,
            islandRequested:islandRequested)
        guard let next else { return }
        let lifetime: Int = switch next.kind {
        case .reply: 24
        case .help: 18
        case .done: 8
        case .progress: 5
        }
        noteExpiry = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(lifetime)) } catch { return }
            self?.display(nil)
        }
    }

    /// Wait while an expanded alert covers a touch, which would open Skydive
    /// instead. After a long wait, ask for a new command from a new image.
    private func avoidIsland(_ points: [CGPoint], issue: inout GlideReport.Result) async throws {
        let wait = activity.expandedFor
        guard !car, leftApp, wait > 0,
              points.contains(where:{ IslandDispatchState.covers($0,landscape:cursor.width > cursor.height) }) else { return }
        let previous = issue
        issue = .oldView
        try await Task.sleep(for:.seconds(wait),clock:.continuous)
        guard wait <= 1 else { throw GlideError("The Dynamic Island covered that point.") }
        issue = previous
    }

    private func deliverFallbackNotification(_ preview: SessionNote, hidden: Bool) {
        let title = SessionActivity.alertTitle(for:preview.kind,hidden:hidden)
        let body = hidden ? String(localized:"Open Skydive to read the reply.") : preview.text
        Task {
            guard await NotificationAccess.allowed() else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            content.interruptionLevel = .active
            let request = UNNotificationRequest(
                identifier:"skydive-reply-\(UUID().uuidString)",
                content:content,
                trigger:nil
            )
            try? await UNUserNotificationCenter.current().add(request)
        }
    }

    private func clearNotes() {
        lastHelp = nil
        lastServerReplyAt = -Double.infinity
        acceptingNotesSince = .infinity
        noteExpiry?.cancel()
        noteExpiry = nil
        note = nil
    }
    private(set) var issue: ControlIssue? {
        didSet { activity.setIssue(issue) }
    }
    private(set) var inputs = 0
    @ObservationIgnored private let activity = SessionActivity()
    private var run: Task<Void,Never>?
    private var pump: Task<Void,Never>?
    private var feedbackPump: Task<Void,Never>?
    private var heartbeat: Task<Void,Never>?
    private var audioMonitor: Task<Void,Never>?
    private(set) var audioReady = false
    private(set) var quietInput = false
    private weak var frameModel: ProbeModel?
    private var peer: RTCPeerConnection?
    private var channel: RTCDataChannel?
    private var events: Events?
    private var cursor = GlideCursor(width:720,height:1560)
    private var receipts: [String:[String:Any]] = [:]
    @ObservationIgnored let diagnostics = GlideDiagnostics()
    @ObservationIgnored private let frameGate = SignalGate()
    @ObservationIgnored private var audioObserver: NSObjectProtocol?
    private var failure: GlideReport.End = .connectionFailed
    private var origin = 0.0
    private var frameTime = Date.distantPast
    private var lastAction = Date.distantPast
    private var checking = false
    private var generation = UUID()
    private var device: DeviceSession?
    private var originalSize = CGSize.zero
    private var screenTurn: Int32 = 0
    /// This session operates CarPlay rather than the phone's own screen.
    private(set) var car = false
    // Phone touches could land on Skydive itself. CarPlay touches can't.
    private var outsideApp: Bool { car || leftApp }
    private var touchAllowed: Bool { car || (leftApp && frameModel?.backgrounded == true) }
    @ObservationIgnored private let launcher = PairedLauncher()
    private var failedLaunches = Set<QuickLaunch>()
    private var sendGuard = SendGuard()
    private var appSwitcher = AppSwitcherGesture()
    private var textDraft = DuoText.Draft()
    private var approval = ActionApproval.confirm
    private var inputOrientation: ScreenOrientation {
        guard !car else { return .portrait }
        return screenTurn == 90 ? .landscapeRight : (screenTurn == 270 ? .landscapeLeft : .portrait)
    }
    private var leftApp = false
    private var shareAfter = Date.distantFuture

    private(set) var paused = false
    private(set) var failedInputs = 0
    private var transition = UUID()
    private var microphone: RTCAudioTrack?
    private var contactTimeout: Task<Void,Never>?
    private var scrollInFlight = false
    private var feedback = NavigationFeedback()
    private var chain = TapChain()
    private var autoContinue = AutoContinue()
    /// Nil unless the person turned on long tasks.
    @ObservationIgnored private var phrases = [Data]()
    /// The next command is another tap, so its predecessor needn't wait for animations.
    private var tapFollows = false
    @ObservationIgnored private var renderer: SkydiveRenderer?
    private var contactStart = 0.0
    private var lastMovement = 0.0
    private var touching = false

    private func cancelContact() {
        contactTimeout?.cancel()
        contactTimeout = nil
        guard touching || cursor.dragStart != nil else { return }
        cursor = cursor.cleared
        textDraft.clear()
        cursor.discardScrollAnchor()
        transition = UUID()
        frameGate.signal()
        if touching, let device { Task { try? await device.command(.releaseAllInput) } }
        touching = false
    }

    private func resetTouchTimeout() {
        contactTimeout?.cancel()
        contactTimeout = Task { [weak self] in
            do { try await Task.sleep(for:.seconds(6)) } catch { return }
            self?.cancelContact()
        }
    }


    private weak var usageAccount: GlideAccount?
    private var armed = false
    private var autoResume: Task<Void,Never>?
    private var interruptionLease = UIBackgroundTaskIdentifier.invalid
    var streaming: Bool { connected && armed }

    private(set) var needsUnmute = false

    func resumeFromButton(_ model: ProbeModel) {
        guard paused else { return }
        if needsUnmute {
            do { try AVAudioApplication.shared.setInputMuted(false) }
            catch { message = String(localized:"Couldn’t unmute Skydive."); return }
        }
        resume(model)
    }

    /// Resuming in the background is only for a call or alarm that has ended.
    @discardableResult
    func resume(_ model: ProbeModel, afterInterruption: Bool = false) -> Bool {
        // Ending a reply can resume by itself. The check below then ends this call.
        ReplyReader.shared.stop()
        guard connected, afterInterruption || (!leftApp && !model.backgrounded), !armed,
              let device, model.session?.id == device.id else { return false }
        textDraft.clear()
        cursor.discardScrollAnchor()
        transition = UUID()
        needsUnmute = false
        paused = false
        armed = true
        shareAfter = Date()
        frameTime = .distantPast
        do {
            try PhoneMic.activateShared(car:car)
        } catch {
            if afterInterruption { holdAudio() } else { audioFailed() }
            return false
        }
        microphone?.isEnabled = true
        guard capture?.startCapture() == true else {
            recordInput()
            if afterInterruption { holdAudio() } else { audioFailed() }
            return false
        }
        endInterruption()
        diagnostics.sharing(true)
        acceptingNotesSince = ProcessInfo.processInfo.systemUptime
        issue = nil
        activity.ensureActive()
        activity.update(.ready)
        if let capture { activity.follow(capture) }
        monitorAudio()
        return true
    }

    // Stay paused with the session open so the user can still resume it.
    private func holdAudio() {
        armed = false
        paused = true
        shareAfter = .distantFuture
        microphone?.isEnabled = false
        capture?.stopCapture()
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
    }

    private func interrupted() {
        pause()
        issue = .interrupted
        message = ControlIssue.interrupted.hint
        // Without audio iOS suspends the app, which drops the connection.
        // Ask for time so that a short call can end first.
        guard interruptionLease == .invalid else { return }
        interruptionLease = UIApplication.shared.beginBackgroundTask(withName:"Interruption") { [weak self] in
            MainActor.assumeIsolated { self?.endInterruption() }
        }
    }

    private func endInterruption() {
        autoResume?.cancel()
        autoResume = nil
        guard interruptionLease != .invalid else { return }
        UIApplication.shared.endBackgroundTask(interruptionLease)
        interruptionLease = .invalid
    }

    // Only undo a pause caused by the interruption, never one the user chose.
    private func resumeAfterInterruption() {
        guard paused, issue == .interrupted else { return }
        let id = generation
        autoResume?.cancel()
        autoResume = Task { [weak self] in
            // The phone can hold the microphone briefly after a call ends.
            for _ in 0..<4 {
                do { try await Task.sleep(for:.milliseconds(600)) } catch { return }
                guard let self, self.generation == id, self.paused, self.issue == .interrupted,
                      let model = self.frameModel else { return }
                if self.resume(model,afterInterruption:true) { return }
            }
        }
    }

    private func recordInput() {
        guard let capture else { return }
        let session = AVAudioSession.sharedInstance()
        diagnostics.route(muted:AVAudioApplication.shared.isInputMuted,
                          builtIn:session.currentRoute.inputs.contains { $0.portType == .builtInMic },
                          recordingOnly:session.category == .record, signal:capture.hasSignal)
        diagnostics.input(frames:Int(capture.inputFrames), forwarded:Int(capture.deliveredFrames),
                          signal:capture.hasSignal, status:capture.lastStatus)
    }

    private func monitorAudio() {
        audioMonitor?.cancel()
        audioReady = false
        quietInput = false
        message = String(localized:"Starting the microphone…")
        guard let pc = peer else { return }
        audioMonitor = Task {
            var health = AudioHealth(now:ProcessInfo.processInfo.systemUptime,retries:2)
            var triedShared = false
            while !Task.isCancelled && streaming {
                do { try await Task.sleep(for:.milliseconds(audioReady ? 500 : (quietInput ? 400 : 125))) } catch { return }
                guard !Task.isCancelled, streaming, peer === pc else { return }
                let counters: MediaCounters = await withCheckedContinuation { reply in
                    pc.statistics { report in
                        var sample = MediaCounters()
                        for stat in report.statistics.values {
                            sample.include(type:stat.type,values:stat.values)
                        }
                        reply.resume(returning:sample)
                    }
                }
                guard !Task.isCancelled, streaming, peer === pc else { return }
                recordInput()
                if AVAudioApplication.shared.isInputMuted {
                    pause()
                    issue = .muted
                    needsUnmute = true
                    message = String(localized:"Skydive’s microphone is muted.")
                    return
                }
                diagnostics.media(audio:counters.audioPackets,video:counters.videoPackets,
                                  seconds:counters.sampledSeconds,energy:counters.energy)
                var measured = counters
                measured.rawSignal = capture?.hasSignal
                measured.consecutiveZeroFrames = capture?.silentFrames ?? 0
                measured.deliveredFrames = capture?.deliveredFrames
                switch health.update(measured,now:ProcessInfo.processInfo.systemUptime) {
                case .pending: break
                case .flowing:
                    if !audioReady {
                        diagnostics.firstSound()
                        audioReady = true
                        if note == nil { activity.update(.sharing) }
                        quietInput = false
                        message = String(localized:"What would you like to do?")
                    }
                case .quiet:
                    if !quietInput {
                        audioReady = false
                        quietInput = true
                        message = String(localized:"Try Voice Memos with Skydive closed. If that’s silent too, restart your iPhone.")
                    }
                case .noVideo:
                    stop(String(localized:"Your screen wasn’t sending. Start a new session to retry."), .connectionFailed)
                    return
                case .restart:
                    audioReady = false
                    quietInput = false
                    diagnostics.restartedAudio()
                    message = String(localized:"Reconnecting the microphone…")
                    microphone?.isEnabled = false
                    capture?.stopCapture()
                    do {
                        try await Task.sleep(for:.milliseconds(250))
                        guard !Task.isCancelled, streaming, peer === pc else { return }
                        try AVAudioSession.sharedInstance().setActive(false)
                        // The second try may select another built-in input. Keep
                        // simultaneous playback and recording on both attempts.
                        try PhoneMic.activateShared(builtIn:true,car:car,alternate:triedShared)
                        triedShared = true
                        microphone?.isEnabled = true
                        guard capture?.startCapture() == true else {
                            recordInput()
                            audioFailed()
                            return
                        }
                    } catch {
                        guard !Task.isCancelled, streaming, peer === pc else { return }
                        audioFailed()
                        return
                    }
                case .stalled:
                    audioFailed()
                    return
                }
            }
        }
    }

    private func audioFailed() {
        stop(String(localized:"The microphone stopped sending audio. Start a new session to retry."), .connectionFailed)
    }

    func pause() {
        guard streaming else { return }
        launcher.cancelLaunch()
        textDraft.clear()
        cursor.discardScrollAnchor()
        transition = UUID()
        cancelContact()
        armed = false
        paused = true
        frameGate.signal()
        shareAfter = .distantFuture
        frameTime = .distantPast
        audioMonitor?.cancel(); audioMonitor = nil; audioReady = false
        microphone?.isEnabled = false
        capture?.stopCapture()
        recordInput()
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        diagnostics.sharing(false)
        clearNotes()
        issue = nil
        activity.update(.paused)
        message = String(localized:"Your screen and microphone are off.")
    }

    func background(_ value: Bool) {
        guard active, leftApp != value else { return }
        cancelContact()
        leftApp = value
        activity.setBackgrounded(value)
        guard connected else {
            if value { stop(String(localized:"Stay in Skydive while the session connects."), .setupInterrupted) }
            return
        }
        textDraft.clear()
        cursor.discardScrollAnchor()
        transition = UUID()
        frameGate.signal()
        frameTime = .distantPast
        cursor = cursor.cleared
        if armed { shareAfter = Date().addingTimeInterval(0.25) }
    }

    func stop(_ reason: String = String(localized:"Session ended."), _ end: GlideReport.End = .stopped) {
        guard active else { return }
        launcher.cancelLaunch()
        endInterruption()
        if let audioObserver { NotificationCenter.default.removeObserver(audioObserver) }
        audioObserver = nil
        cancelContact()
        recordInput()
        capture?.stopCapture()
        clearNotes()
        let failureIssue: ControlIssue? = switch end {
        case .phoneDisconnected, .screenStopped: .disconnected
        case .channelClosed, .serviceEnded, .serviceError: .service
        case .confirmation: .confirmation
        case .safetyBlocked: .blocked
        default: nil
        }
        activity.end(issue:failureIssue)
        issue = nil
        diagnostics.finish(end)
        if let usageAccount { diagnostics.measureEnd(usageAccount) }
        needsUnmute = false
        active = false; connected = false; generation = UUID()
        armed = false; paused = false
        audioMonitor?.cancel(); audioMonitor = nil; audioReady = false
        microphone?.isEnabled = false; microphone = nil
        textDraft.clear()
        cursor.discardScrollAnchor()
        transition = UUID()
        frameGate.signal()
        ScreenRecording.shared.stop()
        frameModel?.liveFrameSignal?.finish()
        frameModel?.liveFrameSignal = nil
        if let model = frameModel, let id = device?.id {
            // Stop local capture too. Leave the paired VPN available.
            Task { @MainActor in
                guard !self.active, model.session?.id == id, !model.closing else { return }
                await model.stop()
            }
        }
        if car { skydive_carplay_select(false); car = false }
        frameModel = nil
        heartbeat?.cancel(); heartbeat = nil
        feedbackPump?.cancel(); feedbackPump = nil
        run?.cancel(); pump?.cancel(); run = nil; pump = nil
        events?.finish(); events = nil
        channel?.delegate = nil; channel?.close(); channel = nil
        peer?.close(); peer = nil; device = nil
        callFactory = nil
        capture = nil
        // Deactivate first. Letting go of the iPhone microphone while still active
        // switches to the car's, and that change of route can pause music.
        try? AVAudioSession.sharedInstance().setActive(false,options:.notifyOthersOnDeactivation)
        try? AVAudioSession.sharedInstance().setPreferredInput(nil)
        message = end == .stopped || end == .hangup ? "" : reason
    }

    func start(_ model: ProbeModel, _ account: GlideAccount, meter: Task<AccountUsage?,Never>, tappedAt: Double, car: Bool = false, prompts: Bool = true) {
        guard !active, model.canArmControlDemo, let session = model.session,
              let frame = model.latestFrame, car || (frame.skydiveDisplayReady && frame.skydiveHasContent) else {
            message = String(localized:"请确认当前屏幕可见并重新检查手机控制。"); return
        }
        active = true; message = String(localized:"Connecting…"); device = session; self.car = car
        frameModel = model
        origin = ProcessInfo.processInfo.systemUptime
        failedInputs = 0; frameTime = .distantPast; lastAction = .distantPast
        failedLaunches.removeAll()
        sendGuard = SendGuard()
        approval = .current
        appSwitcher = AppSwitcherGesture()
        textDraft.clear()
        leftApp = false; checking = false; inputs = 0; receipts.removeAll()
        originalSize = CGSize(width:frame.image.width,height:frame.image.height)
        screenTurn = car || frame.image.width <= frame.image.height ? 0 : skydive_screen_turn()
        cursor = GlideCursor(screen:originalSize,car:car)
        let id = generation
        feedback = NavigationFeedback()
        chain = TapChain()
        autoContinue = AutoContinue(); phrases = []
        renderer = nil
        diagnostics.start(at:origin,tappedAt:tappedAt)
        usageAccount = account
        diagnostics.measureStart(meter)
        failure = .connectionFailed
        audioObserver = NotificationCenter.default.addObserver(forName:AVAudioSession.interruptionNotification,
            object:AVAudioSession.sharedInstance(),queue:.main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue:raw) else { return }
            let options = AVAudioSession.InterruptionOptions(
                rawValue:note.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            Task { @MainActor in
                guard let self, self.generation == id else { return }
                switch type {
                case .began:
                    self.diagnostics.interruption()
                    if self.streaming { self.interrupted() }
                case .ended:
                    if options.contains(.shouldResume) { self.resumeAfterInterruption() }
                @unknown default: break
                }
            }
        }
        run = Task {
            do {
                guard await AVAudioApplication.requestRecordPermission() else { throw GlideError("Allow microphone access in Settings.") }
                try Task.checkCancellation()
                // Ask before connecting; replies need this when the Live Activity
                // is unavailable. Declining doesn't block the session.
                if prompts { _ = await NotificationAccess.request() }
                try Task.checkCancellation()
                if prompts { await ScreenshotSaver.requestAccess() }
                try Task.checkCancellation()
                // Only from the iPhone's own screen, where iOS can ask.
                if prompts && UserDefaults.standard.bool(forKey:ScreenRecording.key) { recordScreen() }
                try await connect(model,account)
            } catch {
                if generation == id {
                    StartLog.shared.failed(error)
                    stop(error.localizedDescription, failure)
                }
            }
        }
    }

    /// Also offered during a session, for example after the recording was stopped.
    func recordScreen() {
        guard active, !car, let frameModel else { return }
        ScreenRecording.shared.ask(for:frameModel,cursor:cursor)
    }

    private struct Link {
        let screen: RTCRtpTransceiver
        let source: RTCVideoSource, capturer: RTCVideoCapturer
        let data: RTCDataChannel, listener: Events
    }

    /// One attempt to reach the service. Nil if nothing got through in time.
    private func link(_ factory: RTCPeerConnectionFactory, _ config: RTCConfiguration, _ model: ProbeModel,
                      _ account: GlideAccount, seconds: Int) async throws -> Link? {
        let constraints = RTCMediaConstraints(mandatoryConstraints:nil,optionalConstraints:nil)
        guard let pc = factory.peerConnection(with:config,constraints:constraints,delegate:nil) else {
            throw GlideError("WebRTC could not start.")
        }
        peer = pc
        let mic = factory.audioTrack(withTrackId:"mic")
        let source = factory.videoSource(forScreenCast:true)
        let capturer = RTCVideoCapturer(delegate:source)
        let video = factory.videoTrack(with:source,trackId:"screen")
        let send = RTCRtpTransceiverInit()
        send.direction = .sendOnly
        mic.isEnabled = false
        microphone = mic
        guard pc.add(mic,streamIds:["glide"]) != nil else { throw GlideError("Microphone track unavailable.") }
        guard let screen = pc.addTransceiver(with:video,init:send) else { throw GlideError("Screen track unavailable.") }
        let dc = RTCDataChannelConfiguration()
        dc.isNegotiated = true; dc.channelId = 0; dc.isOrdered = true
        guard let data = pc.dataChannel(forLabel:"",configuration:dc) else { throw GlideError("No command channel.") }
        let listener = Events()
        events = listener; channel = data; data.delegate = listener
        let offer = try await pc.offer(for:constraints)
        try Task.checkCancellation()
        try await pc.setLocalDescription(offer)
        for _ in 0..<150 where pc.iceGatheringState != .complete { try await Task.sleep(for:.milliseconds(20)) }
        try Task.checkCancellation()
        let answer = try await account.answer(pc.localDescription?.sdp ?? offer.sdp,width:cursor.width,height:cursor.height,pairedLaunchAvailable:!car && skydive_launch_available(),pasteAvailable:!car && ClipboardPaste.available && UserDefaults.standard.bool(forKey:DuoText.clipboardSetting),gesturesAvailable:!car && MultiTouch.available,approval:approval,car:car)
        diagnostics.effort(account.effort)
        autoContinue.patience = account.effort == "medium" ? 6 : 0
        try Task.checkCancellation()
        try await pc.setRemoteDescription(RTCSessionDescription(type:.answer,sdp:answer))
        for _ in 0..<(seconds*50) where data.readyState != .open { try await Task.sleep(for:.milliseconds(20)) }
        try Task.checkCancellation()
        StartLog.shared.media(Self.paths(await pc.statistics()))
        try Task.checkCancellation()
        guard data.readyState == .open else { return nil }
        return Link(screen:screen,source:source,capturer:capturer,data:data,listener:listener)
    }

    /// Kinds of network and counts only, never addresses.
    private static func paths(_ report: RTCStatisticsReport) -> [String] {
        report.statistics.values.compactMap { pair in
            guard pair.type == "candidate-pair" else { return nil }
            let local = (pair.values["localCandidateId"] as? String).flatMap { report.statistics[$0]?.values }
            let remote = (pair.values["remoteCandidateId"] as? String).flatMap { report.statistics[$0]?.values }
            func text(_ value: Any?) -> String { value.map { "\($0)" } ?? "?" }
            return [text(local?["networkType"]),text(local?["protocol"]),text(remote?["protocol"]),text(pair.values["state"]),
                    "sent "+text(pair.values["requestsSent"]),"answered "+text(pair.values["responsesReceived"])].joined(separator:" ")
        }.sorted()
    }

    private func connect(_ model: ProbeModel, _ account: GlideAccount) async throws {
        try PhoneMic.activateShared(car:car)
        let config = RTCConfiguration()
        config.sdpSemantics = .unifiedPlan
        _ = Self.ssl
        let io = SkydiveAudio()
        capture = io
        let factory = RTCPeerConnectionFactory(encoderFactory:RTCDefaultVideoEncoderFactory(),
            decoderFactory:RTCDefaultVideoDecoderFactory(),audioDevice:io)
        callFactory = factory
        // WebRTC also tries cellular directly, around the VPN. Where only the VPN gets
        // through, that path answers at first and then goes silent.
        // It usually opens in a few seconds. On a weak network the direct path sometimes
        // gets through when the VPN doesn't, so the second attempt allows both.
        let vpnOnly = StartNetwork.shared.vpnOverCellular
        var opened: Link?
        for (vpn,seconds) in [(vpnOnly,8),(false,15)] where opened == nil {
            // Addresses from before a network change stay dead, so use new ones.
            channel?.delegate = nil; channel?.close(); channel = nil
            events?.finish(); events = nil
            peer?.close(); peer = nil
            let options = RTCPeerConnectionFactoryOptions()
            options.ignoreCellularNetworkAdapter = vpn
            options.ignoreWiFiNetworkAdapter = vpn
            factory.setOptions(options)
            opened = try await link(factory,config,model,account,seconds:seconds)
        }
        guard let opened else { throw GlideError("Couldn’t reach OpenAI. The network may be weak. Try again.") }
        let screen = opened.screen, source = opened.source, capturer = opened.capturer
        let data = opened.data, listener = opened.listener
        let parameters = screen.sender.parameters
        parameters.degradationPreference = NSNumber(value:RTCDegradationPreference.maintainResolution.rawValue)
        screen.sender.parameters = parameters
        activity.setBackgrounded(leftApp)
        activity.start()
        diagnostics.connected()
        connected = true
        resume(model)
        try Task.checkCancellation()
        if !car, UserDefaults.standard.bool(forKey:KeepGoing.key) {
            let id = generation
            Task { [weak self] in
                for text in KeepGoing.phrases {
                    let made = await ContinueVoice().phrase(text,language:ReplyReader.language(of:text))
                    guard let self, self.generation == id, self.active else { return }
                    if let made { self.phrases.append(made) } else { self.diagnostics.continued(failed:true) }
                }
            }
        }
        let (signals,signal) = AsyncStream<Void>.makeStream(bufferingPolicy:.bufferingNewest(1))
        model.liveFrameSignal = signal
        // Also check for disconnection or a stalled stream without new frames.
        // Wake faster while waiting for a post-action screenshot so responses arrive sooner.
        heartbeat = Task { [weak self] in
            while !Task.isCancelled {
                signal.yield(())
                let fast = self.map { $0.feedback.pending != nil || Date() <= $0.shareAfter } ?? false
                do { try await Task.sleep(for:fast ? .milliseconds(50) : .milliseconds(150),clock:.continuous) } catch { return }
            }
        }
        pump = Task {
            var renderer = SkydiveRenderer(width:cursor.width,height:cursor.height)
            self.renderer = renderer
            var processed = Date.distantPast
            var pacing = ScreenPacing()
            var wait = ControlWait()
            for await _ in signals {
                guard !Task.isCancelled else { return }
                let frame = model.latestFrame
                if let frame, follow(frame) {
                    renderer = SkydiveRenderer(width:cursor.width,height:cursor.height)
                    self.renderer = renderer
                    chain.end()
                }
                let state = GlideControlState.evaluate(
                    sameDevice: device != nil && model.session?.id == device?.id,
                    channelOpen: data.readyState == .open,
                    background: streaming && leftApp == model.backgrounded && Date() > shareAfter,
                    inputReady: model.inputReady,
                    freshFrame: frame.map { valid($0) && $0.metadata.receivedAt > shareAfter } ?? false)
                if streaming && leftApp == model.backgrounded && Date() > shareAfter {
                    let reason: ControlIssue?
                    if quietInput { reason = .silent }
                    else if checking { reason = .safety }
                    else if let frame, !upright(frame) { reason = .orientation }
                    else if !model.inputReady { reason = .touch }
                    else if car && state == .paused { reason = .carPlay }
                    else if state == .paused { reason = .screen }
                    else { reason = nil }
                    let currentIssue = wait.update(reason,now:ProcessInfo.processInfo.systemUptime)
                    if currentIssue != issue { issue = currentIssue }
                } else { wait = ControlWait() }
                // App transitions and the deliberate post-input hold aren't capture stalls.
                diagnostics.tick(unavailable:state == .paused && streaming && Date() > shareAfter &&
                                 leftApp == model.backgrounded && (frame == nil || frame.map(valid) == false))
                switch state {
                case .disconnected:
                    if data.readyState != .open {
                        stop(String(localized:"Live channel closed."),.channelClosed)
                    } else if case .decoderFailed? = model.lastFailure {
                        // The phone was given time to bring its screen back.
                        stop(String(localized:"Your iPhone stopped sharing its screen. Close large apps, then start again."),.screenStopped)
                    } else {
                        stop(String(localized:"Phone control disconnected."),.phoneDisconnected)
                    }
                    return
                case .paused:
                    // A late frame must not erase the cursor between down and up.
                    if !model.inputReady || frame.map(upright) == false ||
                       (frameTime != .distantPast && frame.map { -$0.metadata.receivedAt.timeIntervalSinceNow > 1.5 } == true) {
                        cancelContact()
                        if frameTime != .distantPast {
                            textDraft.clear()
                            cursor.discardScrollAnchor()
                            transition = UUID()
                            frameGate.signal()
                            cursor = cursor.cleared
                        }
                    }
                    frameTime = .distantPast
                case .ready:
                    askToContinue()
                    guard let f = frame, f.metadata.receivedAt > processed else { continue }
                    let stamp = f.metadata.receivedAt
                    let prior = model.previousFrameTime
                    feedback.instant = f.recorded
                    guard !scrollInFlight, feedback.canSample(previous:prior,frame:stamp) else { continue }
                    let urgent = feedback.pending != nil || touching || frameTime <= max(lastAction,shareAfter)
                    guard pacing.shouldRender(stamp,urgent:urgent) else { continue }
                    let started = ProcessInfo.processInfo.systemUptime
                    let before = transition
                    // Always submit the first new frame after input, during a drag,
                    // or after one second of an unchanged screen.
                    let compare = feedback.pending == nil && !touching && frameTime > max(lastAction,shareAfter)
                        && stamp.timeIntervalSince(frameTime) < 1
                    let pending = feedback.pending
                    let scroll = (feedback.vertical || feedback.scrollFocus != nil) ? pending : nil
                    let result = await renderer.prepare(f.image,time:stamp,compareWith:compare ? frameTime : nil,
                                                        scrollEnded:scroll,tapTarget:feedback.target,reference:frameTime,
                                                        tapEnded:feedback.tap ? pending : nil,recorded:f.recorded,chained:chain.running,scrollFocus:feedback.scrollFocus)
                    guard !Task.isCancelled, before == transition, streaming,
                          leftApp == model.backgrounded, stamp > shareAfter,
                          model.inputReady, model.session?.id == device?.id,
                          data.readyState == .open, valid(f), model.latestFrame.map(valid) == true else { continue }
                    guard !scrollInFlight, pending == feedback.pending, let result, feedback.ready(previous:prior,frame:stamp,switchChanged:result.switchChanged,settled:result.settled,
                                                                chained:result.kept && (tapFollows || listener.queue.tapIsNext)) else { continue }
                    pacing.rendered(duplicate:result.duplicate)
                    if result.moving {
                        processed = stamp
                        diagnostics.render(since:started,skipped:true,moving:true)
                        continue
                    }
                    if result.duplicate && frameTime > lastAction && !touching {
                        processed = stamp
                        diagnostics.render(since:started,skipped:true)
                        continue
                    }
                    let pixel = result.buffer
                    processed = stamp
                    diagnostics.render(since:started,skipped:false,settleLimit:result.settleLimitReached)
                    let rtc = RTCVideoFrame(buffer:RTCCVPixelBuffer(pixelBuffer:pixel),rotation:._0,
                        timeStampNs:Int64(ProcessInfo.processInfo.systemUptime*1e9))
                    source.capturer(capturer,didCapture:rtc)
                    if let lift = feedback.pending {
                        if feedback.tap { diagnostics.tapFrame(delay:Date().timeIntervalSince(lift),settled:result.settled,moved:result.stillSince?.timeIntervalSince(lift)) }
                        else { diagnostics.navigationFrame(delay:Date().timeIntervalSince(lift)) }
                        feedback.published(at:ProcessInfo.processInfo.systemUptime)
                    }
                    frameTime = stamp
                    if textDraft.awaitingReview { textDraft.published(at:ProcessInfo.processInfo.systemUptime) }
                    frameGate.signal()
                    diagnostics.frame(age:-frameTime.timeIntervalSinceNow,recorded:f.recorded)
                }
            }
        }
        feedbackPump = Task(priority:.userInitiated) { [weak self] in
            for await item in listener.feedbackStream {
                guard !Task.isCancelled, let self else { return }
                self.receiveFastFeedback(item.feedback,arrival:item.arrival)
            }
        }
        for await bytes in listener.stream {
            try Task.checkCancellation()
            listener.queue.took()
            try await receive(bytes.data,model,arrival:bytes.arrival,queue:listener.queue)
        }
        try Task.checkCancellation()
        stop(String(localized:"Channel closed."), .channelClosed)
    }

    private func receiveFastFeedback(_ feedback: FastFeedback, arrival: Double) {
        guard active else { return }
        switch feedback {
        case .ignore: return
        case .label(let progress):
            if !checking, arrival >= acceptingNotesSince { display(progress,arrival:arrival) }
        case .inkBatch(let commands):
            diagnostics.batch()
            var results = [[String:Any]]()
            var batchReply: SessionNote?
            func flushReply() {
                guard let reply = batchReply else { return }
                batchReply = nil
                display(reply,arrival:arrival)
                ReplyInbox.shared.receive(SavedReply(id:UUID(),date:Date(),note:reply))
            }
            defer { flushReply() }
            let allowed = streaming && arrival >= acceptingNotesSince
            for (index,cmd) in commands.enumerated() {
                if let result = receipts[cmd.id] { results.append(result); continue }
                let began = ProcessInfo.processInfo.systemUptime
                let handled = allowed && (cmd.note != nil || cmd.isClear)
                if handled {
                    if let reply = cmd.note {
                        if reply.kind == .done {
                            // Suppress routine action confirmations; acknowledge silently.
                            assistantStopped()
                        } else {
                            if let prior = batchReply, reply.kind == .reply {
                                batchReply = prior.appending(reply)
                            } else {
                                flushReply()
                                batchReply = reply
                            }
                            if !ReplyPipeline.nextInkCommandCoalesces(in:commands,after:index,receipts:receipts,allowed:allowed) {
                                flushReply()
                            }
                        }
                    } else if ReplyPipeline.shouldClearNote(note) {
                        display(nil)
                    }
                }
                if !handled { diagnostics.record(.feedback,allowed ? .unsupported : .paused,since:began,arrival:arrival) }
                var result: [String:Any] = ["command_id":cmd.id,"status":handled ? "succeeded" : "failed",
                    "timestamp":Int((ProcessInfo.processInfo.systemUptime-origin)*1e6)]
                if !handled { result["code"] = "execution_failed" }
                receipts[cmd.id] = result
                results.append(result)
            }
            flushReply()
            if !results.isEmpty {
                do {
                    let replyID = UUID().uuidString
                    let reply: [String:Any] = ["type":"computer.command.results","event_id":replyID,"results":results,"held_modifiers":[String]()]
                    let buffer = RTCDataBuffer(data:try JSONSerialization.data(withJSONObject:reply),isBinary:false)
                    let sent = ProcessInfo.processInfo.systemUptime
                    guard channel?.sendData(buffer) == true else {
                        stop(String(localized:"Could not acknowledge command."), .replyFailed)
                        return
                    }
                    diagnostics.sentReply(id:replyID,at:sent)
                } catch {
                    stop(String(localized:"Could not acknowledge command."), .replyFailed)
                }
            }
        }
    }

    // Orientation comes from the image's shape, so it says nothing about CarPlay.
    // A wide phone image is only usable once its direction is known.
    private func upright(_ f: RemoteDisplayFrame) -> Bool {
        if car { return skydive_carplay_status() == 1 }
        guard f.skydiveDisplayReady else { return false }
        switch f.metadata.orientation {
        case .portrait: return skydive_screen_turn() == 0
        case .landscapeRight: return skydive_screen_turn() == 90
        case .landscapeLeft: return skydive_screen_turn() == 270
        default: return false
        }
    }

    /// Recorded frames are already scaled down. Count them as the screen they show,
    /// so that changing between recording and screenshots isn't a new screen.
    private func screenSize(_ f: RemoteDisplayFrame) -> CGSize {
        let size = CGSize(width:f.image.width,height:f.image.height)
        guard f.recorded else { return size }
        return (size.width > size.height) == (originalSize.width > originalSize.height)
            ? originalSize : CGSize(width:originalSize.height,height:originalSize.width)
    }

    /// Switch to the phone's new shape after its interface turned. Commands for
    /// the old image are refused until the new one has been shared.
    private func follow(_ f: RemoteDisplayFrame) -> Bool {
        let size = screenSize(f)
        guard !car, upright(f), size == originalSize || size == CGSize(width:originalSize.height,height:originalSize.width) else { return false }
        let turn = size.width > size.height ? skydive_screen_turn() : 0
        guard size != originalSize || turn != screenTurn else { return false }
        cancelContact()
        feedback = NavigationFeedback()
        originalSize = size
        screenTurn = turn
        cursor = GlideCursor(screen:size,car:false)
        textDraft.clear()
        cursor.discardScrollAnchor()
        transition = UUID()
        frameTime = .distantPast
        frameGate.signal()
        return true
    }

    private func valid(_ f: RemoteDisplayFrame) -> Bool {
        upright(f) && (car || f.metadata.orientation == inputOrientation) && screenSize(f) == originalSize && (0...1.5).contains(-f.metadata.receivedAt.timeIntervalSinceNow)
    }

    /// The assistant ends a long task with [done], for example when the user says stop.
    private func assistantStopped() {
        textDraft.clear()
        autoContinue.ended()
        guard !phrases.isEmpty else { return }
        diagnostics.assistantStopped()
        display(SessionNote(.progress,String(localized:"Stopped. No more reminders.")))
    }

    private func askToContinue() {
        guard !phrases.isEmpty else { return }
        let now = ProcessInfo.processInfo.systemUptime
        guard autoContinue.due(at:now,clear:streaming && audioReady && !quietInput && !car && !checking && !textDraft.hasQuestion && !textDraft.reviewing(at:now) && !touching && leftApp && issue == nil && feedback.pending == nil) else { return }
        guard capture?.addPhrase(phrases[autoContinue.attempt%phrases.count]) == true else { diagnostics.continued(failed:true); return }
        diagnostics.continued()
        display(autoContinue.ignored
            ? SessionNote(.help,String(localized:"No response. Tell it to continue."))
            : SessionNote(.progress,String(localized:"Asked the assistant to keep going.")))
    }

    /// Compare the newest frame with the view the assistant relied on. The last button
    /// may still be fading, so look again for a moment.
    private func steady(_ point: CGPoint, _ model: ProbeModel) async -> Bool {
        let end = ContinuousClock.now.advanced(by:.milliseconds(400))
        repeat {
            guard streaming, let renderer else { return false }
            if let f = model.latestFrame, f.recorded, valid(f), f.metadata.receivedAt.timeIntervalSince(lastAction) >= 0.12,
               await renderer.holds(f.image,at:point) { return true }
            do { try await Task.sleep(for:.milliseconds(40)) } catch { return false }
        } while ContinuousClock.now < end
        return false
    }

    private func receive(_ bytes: Data, _ model: ProbeModel, arrival: Double, queue: CommandQueue) async throws {
        failure = .invalidEvent
        guard let event = try JSONSerialization.jsonObject(with:bytes) as? [String:Any] else { return }
        if let progress = SessionNote.label(event) {
            if !checking, arrival >= acceptingNotesSince { display(progress,arrival:arrival) }
            return
        }
        switch event["type"] as? String {
        case "computer.safety.started": textDraft.clear(); cursor.discardScrollAnchor(); cancelContact(); checking = true; return
        case "computer.safety.finished":
            guard event["outcome"] as? String != "blocked" else { failure = .safetyBlocked; throw GlideError("OpenAI’s safety check blocked the last action and the session ended. Finish it yourself, then start another session.") }
            checking = false; return
        case "error":
            diagnostics.serviceError(event,arrival:arrival)
            failure = .serviceError
            // The service hangs up right after this. Its own words may say how long to wait.
            if SessionNote.rateLimited(event) {
                if let detail = SessionNote.serviceMessage(event) { throw GlideError("OpenAI is limiting voice sessions. Try again later. It said: \(detail)") }
                throw GlideError("OpenAI is limiting voice sessions. Try again later.")
            }
            throw GlideError("The service returned an error. Check the last action before starting again.")
        case "session.closed":
            failure = .serviceEnded
            throw GlideError("Skydive ended the session.")
        case "computer.commands": diagnostics.batch()
        default:
            let type = event["type"] as? String
            diagnostics.serverEvent(type)
            // The service has taken in something spoken.
            if type == "input.accepted" { autoContinue.listened(at:arrival) }
            return
        }
        var results = [[String:Any]]()
        let updates = (event["updates"] as? [[String:Any]] ?? []).filter { $0["op"] as? String == "ready" }
        var entryFailed = false
        var batchReply: SessionNote?
        func flushReply() {
            guard let reply = batchReply else { return }
            batchReply = nil
            display(reply,arrival:arrival)
            ReplyInbox.shared.receive(SavedReply(id:UUID(),date:Date(),note:reply))
        }
        defer { flushReply() }
        for (index,item) in updates.enumerated() {
            try Task.checkCancellation()
            guard let id = item["command_id"] as? String, !id.isEmpty,
                  let body = item["command"] as? [String:Any] else { throw GlideError("Invalid command.") }
            if let result = receipts[id] { results.append(result); continue }
            let kind = body["type"] as? String
            if kind != "computer.ink" { flushReply() }
            let began = ProcessInfo.processInfo.systemUptime
            let launch = QuickLaunch.parse(body)
            let switcherRequest = AppSwitcherGesture.reserved(body)
            let sendButton = car ? nil : cursor.messageButton(body)
            let actionKind: GlideReport.Kind
            if switcherRequest { actionKind = .appSwitcher }
            else if let launch { actionKind = launch == .routine ? .shortcut : .launch }
            else if GlideCursor.requestsScreenshot(body) { actionKind = .screenshot }
            else if sendButton != nil || GlideCursor.requestsSend(body) { actionKind = .send }
            else if TouchGesture.requested(body) { actionKind = .gesture }
            else { actionKind = GlideCursor.requestsHome(body) ? .home : .init(command:kind) }
            // Text replies never enter the touch or keyboard decoder.
            if kind == "computer.ink" || kind == "computer.annotations.clear" {
                let reply = SessionNote.ink(body)
                let allowed = streaming && arrival >= acceptingNotesSince
                let handled = allowed && (reply != nil || kind == "computer.annotations.clear")
                if handled {
                    if let reply {
                        if reply.kind == .done {
                            // Suppress routine action confirmations; acknowledge silently.
                            assistantStopped()
                        } else {
                            if let prior = batchReply, reply.kind == .reply {
                                batchReply = prior.appending(reply)
                            } else {
                                flushReply()
                                batchReply = reply
                            }
                            if !ReplyPipeline.nextInkCoalesces(in:updates,after:index,receipts:receipts,allowed:allowed) {
                                flushReply()
                            }
                        }
                    } else if ReplyPipeline.shouldClearNote(note) { display(nil) }
                }
                if !handled { diagnostics.record(.feedback,allowed ? .unsupported : .paused,since:began,arrival:arrival) }
                var result: [String:Any] = ["command_id":id,"status":handled ? "succeeded" : "failed",
                    "timestamp":Int((ProcessInfo.processInfo.systemUptime-origin)*1e6)]
                if !handled { result["code"] = "execution_failed" }
                receipts[id] = result
                results.append(result)
                continue
            }
            if !car, GlideCursor.requestsOngoing(body) {
                let allowed = streaming
                if allowed { autoContinue.began(at:ProcessInfo.processInfo.systemUptime) }
                diagnostics.record(.ongoing,allowed ? .processed : .paused,since:began,arrival:arrival)
                var result: [String:Any] = ["command_id":id,"status":allowed ? "succeeded" : "failed",
                    "timestamp":Int((ProcessInfo.processInfo.systemUptime-origin)*1e6)]
                if !allowed { result["code"] = "execution_failed" }
                receipts[id] = result
                results.append(result)
                continue
            }
            if kind == "computer.confirm" {
                diagnostics.record(actionKind,.ended,since:began)
                failure = .confirmation
                throw GlideError("Stopped for a request requiring confirmation.") }
            if kind == "computer.hangup" {
                diagnostics.record(actionKind,.ended,since:began)
                stop(String(localized:"Voice assistant ended the call."), .hangup); return
            }
            var linkPath: GlideReport.LinkPath?
            var pickupMs: Int?
            var serviceMs: Int?
            var unconfirmed = false
            var queued = false
            var clipboardKept = false
            var scrollStep: GlideReport.Scroll?
            var scrollFocus: CGPoint?
            var scrollRegion: GlideReport.ScrollRegion?
            var tapPoint: CGPoint?
            var tapped = false
            var navigated = false
            var verticalScroll = false
            var issue: GlideReport.Result = .paused
            let before = inputs
            var receipt: [String:Any] = ["command_id":id,"status":"succeeded"]
            do {
                let current = transition
                let owner = generation
                guard !entryFailed else { throw DuoText.Problem.changed }
                let promptedClick = !car && approval == .confirm && textDraft.hasQuestion && kind == "computer.click"
                if kind != "computer.move" && kind != "computer.scroll" { cursor.discardScrollAnchor() }
                if kind != "computer.move" && kind != "computer.wait" && kind != "computer.sleep" && kind != "computer.inspect" && actionKind != .send && !promptedClick {
                    textDraft.clear()
                }
                guard streaming, leftApp == model.backgrounded,
                      launch != nil || GlideCursor.permitsCommand(body, outsideApp:outsideApp) else { throw GlideError("Screen control paused.") }
                queued = !feedback.accepts(arrival:arrival,kind:kind) ||
                    (feedback.instant && chain.count > 0 && kind == "computer.click" && feedback.unseen(arrival:arrival))
                guard !queued || (!car && feedback.instant && feedback.pending == nil && launch == nil &&
                                  chain.permits(kind:kind,holding:touching || cursor.dragStart != nil,halted:queue.halted)) else {
                    issue = .oldView
                    throw GlideError("Waiting for a command based on the new screen.")
                }
                // The server can batch a tap and subsequent typing. Give the next
                // frame time to arrive instead of rejecting all but the first input.
                let until = ContinuousClock.now.advanced(by:.milliseconds(1200))
                try await frameGate.wait(until:until) {
                    frameTime <= max(lastAction,shareAfter) && transition == current
                }
                diagnostics.frameWait(since:began)
                issue = transition != current ? .screenChanged : (!model.inputReady ? .inputUnavailable : .frameTimeout)
                guard transition == current, streaming, leftApp == model.backgrounded,
                      frameTime > max(lastAction,shareAfter) else { throw GlideError("Screen changed.") }
                issue = actionKind == .unknown || car ? .unsupported : .invalidAction
                guard !car || GlideCursor.permitsCarCommand(body) else { throw GlideError("Not available on CarPlay.") }
                guard car || model.latestFrame.map(valid) == true else { throw GlideError("屏幕已变化。") }
                if !car && (kind == "computer.scroll" || switcherRequest) && began-arrival > 1 {
                    issue = .oldView
                    throw GlideError("请重新定位要操作的区域。")
                }
                if promptedClick {
                    guard body["x"] != nil && body["y"] != nil && !queued &&
                        sendGuard.permits(arrival:arrival) && DuoText.single(body) &&
                        textDraft.takeSubmission(enabled:UserDefaults.standard.bool(forKey:DuoText.sendSetting) && audioReady && !quietInput,
                            count:updates.count,arrival:arrival,now:began) else { throw DuoText.Problem.submitDenied }
                    sendGuard.submitted()
                }
                let verticalDrag = cursor.isVerticalDrag
                if actionKind == .screenshot {
                    issue = checking ? .safetyCheck : .frameTimeout
                    guard !checking, let frame = await model.fullSizeFrame(), transition == current, streaming, valid(frame) else { throw GlideError("Screen unavailable.") }
                    do {
                        try await ScreenshotSaver.save(frame.image)
                        display(SessionNote(.done,String(localized:"Screenshot saved")))
                    } catch {
                        // The control loop keeps running. Only the photo is missing.
                        unconfirmed = true
                        receipt["status"] = "failed"
                        receipt["code"] = "execution_failed"
                        if case ScreenshotSaver.Failure.denied = error {
                            display(SessionNote(.help,String(localized:"Allow Skydive to add photos in Settings.")))
                        } else {
                            display(SessionNote(.help,String(localized:"I couldn’t save the screenshot.")))
                        }
                    }
                } else if kind == "computer.wait" || kind == "computer.sleep" {
                    let seconds = (body["duration"] ?? body["seconds"]) as? Double ?? ((body["ms"] as? Double ?? 250) / 1000)
                    let start = ProcessInfo.processInfo.systemUptime, end = start+min(2,max(0,seconds))
                    while !queue.overtakes(waitBegan:start) {
                        let left = end-ProcessInfo.processInfo.systemUptime
                        guard left > 0 else { break }
                        try await Task.sleep(for:.seconds(min(0.05,left)))
                    }
                    autoContinue.worked(at:ProcessInfo.processInfo.systemUptime)
                } else if kind == "computer.inspect" {
                    // Frames are sent continuously by the capture task.
                    autoContinue.worked(at:ProcessInfo.processInfo.systemUptime)
                } else if let events = try cursor.contact(body) {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, touchAllowed, let device, model.inputReady,
                          model.session?.id == device.id, model.latestFrame.map(valid) == true else {
                        throw GlideError("Touch unavailable.")
                    }
                    issue = .deliveryFailed
                    if !touching {
                        contactStart = began
                        lastMovement = 0
                    }
                    // Let vertical lists stop under the finger. Keep paging
                    // gestures quick and retain the longer icon drop hold.
                    let longPress = began-contactStart >= 0.5
                    if kind == "computer.release", lastMovement > 0, longPress || verticalDrag {
                        let remaining = (longPress ? 0.16 : 0.12) - (began-lastMovement)
                        if remaining > 0 { try await Task.sleep(for:.seconds(remaining)) }
                        guard transition == current, touching else { throw GlideError("Drag cancelled.") }
                    }
                    touching = true
                    resetTouchTimeout()
                    let motionStart = ContinuousClock.now
                    for (i,event) in events.enumerated() {
                        // Schedule against the start of this segment so transport
                        // delays do not compound with an extra delay at every point.
                        if i > 0 {
                            try await Task.sleep(until:motionStart.advanced(by:.milliseconds(i*22)),clock:.continuous)
                        }
                        try Task.checkCancellation()
                        guard transition == current, streaming, touchAllowed, model.inputReady,
                              model.session?.id == device.id else { throw GlideError("Touch interrupted.") }
                        try await device.command(CellUseRuntime.nativeCommand(event,width:Int(originalSize.width),height:Int(originalSize.height),orientation:inputOrientation))
                    }
                    try Task.checkCancellation()
                    guard transition == current else { throw GlideError("Touch interrupted.") }
                    inputs += 1
                    if kind == "computer.move" { lastMovement = ProcessInfo.processInfo.systemUptime }
                    if kind == "computer.release" {
                        navigated = true
                        verticalScroll = verticalDrag
                        touching = false
                        contactTimeout?.cancel()
                        lastAction = Date()
                    }
                } else if let launch {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, !touching, cursor.dragStart == nil, model.inputReady,
                          let device, model.session?.id == device.id, model.latestFrame.map(valid) == true,
                          Date().timeIntervalSince(frameTime) < 1.5,
                          launch.permitted(disabled:UserDefaults.standard.bool(forKey:"launch.disabled"),
                              routineEnabled:UserDefaults.standard.bool(forKey:"launch.alarmRoutine"),
                              outside:leftApp,attempted:failedLaunches) else { throw GlideError("Launch unavailable.") }
                    // An open callback acknowledges the handoff only. Require a fresh
                    // view before accepting another command, even across scene changes.
                    let sessionID = generation
                    let (opened,path) = try await launcher.openApp(launch) {
                        streaming && !checking && generation == sessionID && model.session?.id == device.id
                    }
                    linkPath = path
                    pickupMs = launcher.pickupMs
                    serviceMs = launcher.serviceMs
                    try Task.checkCancellation()
                    guard sessionID == generation, streaming else { throw GlideError("Session changed.") }
                    if path.blocksRepeat || launch == .routine { failedLaunches.insert(launch) }
                    issue = .deliveryFailed
                    guard opened || path.needsVerification else { throw GlideError("Use visual navigation.") }
                    // A timed-out request may still have foregrounded the app.
                    // Keep the navigation fence until a post-launch image is sent.
                    if opened { inputs += 1 }
                    else {
                        unconfirmed = true
                        failedInputs += 1
                        receipt["status"] = "failed"
                        receipt["code"] = "execution_failed"
                    }
                    navigated = true
                    lastAction = Date()
                    shareAfter = lastAction.addingTimeInterval(0.35)
                    frameTime = .distantPast
                } else if GlideCursor.requestsHome(body) {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, let device, model.session?.id == device.id, model.inputReady,
                          frameTime > lastAction,
                          Date().timeIntervalSince(frameTime) < 1.5, model.latestFrame.map(valid) == true
                    else { throw GlideError("Home unavailable.") }
                    issue = .deliveryFailed
                    try await device.command(.buttonTap(.home))
                    try Task.checkCancellation()
                    inputs += 1
                    lastAction = Date()
                    navigated = true
                    shareAfter = lastAction.addingTimeInterval(0.35)
                    frameTime = .distantPast
                    cursor = cursor.cleared
                } else if actionKind == .send && sendButton == nil {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, let device, model.session?.id == device.id, model.inputReady, touchAllowed,
                          frameTime > lastAction, Date().timeIntervalSince(frameTime) < 1.5,
                          model.latestFrame.map(valid) == true else { throw GlideError("Input unavailable.") }
                    issue = .oldView
                    guard updates.count == 1, DuoText.single(body), sendGuard.permits(arrival:arrival),
                          (car || textDraft.recent(now:began)), began >= arrival, began-arrival < 2 else {
                        throw GlideError("请核对输入框后再提交。")
                    }
                    if !car {
                        let enabled = UserDefaults.standard.bool(forKey:DuoText.sendSetting)
                        guard approval.authorizeSubmission(draft:&textDraft,enabled:enabled,
                                micReady:audioReady && !quietInput,count:updates.count,arrival:arrival,now:began) else {
                            throw DuoText.Problem.submitDenied
                        }
                    }
                    textDraft.clear()
                    issue = .deliveryFailed
                    // Count the attempt first. A lost reply must not allow a second message.
                    sendGuard.submitted()
                    try await device.command(.keyTap(.return,modifiers:[]))
                    try Task.checkCancellation()
                    inputs += 1; lastAction = Date()
                    if car {
                        tapped = true
                    } else {
                        // A key acknowledgement does not mean the message was sent.
                        // Withhold the transition frames and break the rapid tap chain.
                        guard transition == current, generation == owner, streaming, !checking,
                              touchAllowed, model.session?.id == device.id else { throw DuoText.Problem.changed }
                        textDraft.returnCompleted(now:ProcessInfo.processInfo.systemUptime)
                        shareAfter = max(shareAfter,lastAction.addingTimeInterval(0.55))
                        navigated = true
                    }
                } else if actionKind == .gesture {
                    guard !car, !checking, touchAllowed, let gesture = TouchGesture(body,width:cursor.width,height:cursor.height) else { throw GlideError("Invalid gesture.") }
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, !touching, cursor.dragStart == nil, let device, frameTime > lastAction,
                          MultiTouch.available else { throw GlideError("Input unavailable.") }
                    try await avoidIsland(gesture.steps.joined().compactMap { $0 },issue:&issue)
                    issue = .deliveryFailed
                    try await MultiTouch.play(gesture) {
                        self.transition == current && self.streaming && self.touchAllowed && model.inputReady &&
                        model.session?.id == device.id && Date().timeIntervalSince(self.frameTime) < 1.5+gesture.seconds &&
                        model.latestFrame.map(self.valid) == true
                    }
                    try Task.checkCancellation()
                    navigated = true
                    inputs += 1; lastAction = Date()
                } else if car, let parts = GlideCursor.carText(body) {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, let device, frameTime > lastAction else { throw GlideError("Input unavailable.") }
                    let size = originalSize
                    issue = .deliveryFailed
                    for part in parts {
                        try await PhoneInputDelivery.deliver(.typeText(part),contextIsValid:{
                            self.transition == current && self.streaming && self.touchAllowed && model.inputReady &&
                            model.session?.id == device.id && Date().timeIntervalSince(self.frameTime) < 1.5 &&
                            model.latestFrame.map(self.valid) == true
                        },send:{ event in
                            try await device.command(CellUseRuntime.nativeCommand(event,width:Int(size.width),height:Int(size.height),orientation:inputOrientation))
                        },sleep:{ delay in try await Task.sleep(for:.seconds(delay * 0.65)) })
                    }
                    try Task.checkCancellation()
                    inputs += 1; lastAction = Date()
                    sendGuard.typed(at:ProcessInfo.processInfo.systemUptime)
                } else if switcherRequest {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, leftApp, model.backgrounded, model.inputReady,
                          !touching, cursor.dragStart == nil,
                          let device, model.session?.id == device.id,
                          model.latestFrame.map(valid) == true else { throw GlideError("当前无法打开多任务后台。") }
                    issue = .unsupported
                    guard appSwitcher.authorize(body, enabled:UserDefaults.standard.bool(forKey:AppSwitcherGesture.preference),
                                                outside:leftApp, count:updates.count, now:began) else {
                        throw GlideError("多任务手势未启用或请求不符合条件。")
                    }
                    issue = .deliveryFailed
                    let size = originalSize, orientation = inputOrientation
                    scrollInFlight = true
                    defer { if generation == owner { scrollInFlight = false } }
                    try await AppSwitcherGesture.perform(valid:{
                        self.generation == owner && self.transition == current && self.streaming && !self.checking &&
                        self.leftApp && model.backgrounded && model.inputReady && model.session?.id == device.id &&
                        Date().timeIntervalSince(self.frameTime) < 1.5 && model.latestFrame.map(self.valid) == true
                    },send:{ event in
                        try await device.command(CellUseRuntime.nativeCommand(event,width:Int(size.width),height:Int(size.height),orientation:orientation))
                    })
                    try Task.checkCancellation()
                    inputs += 1
                    navigated = true
                    lastAction = Date()
                    shareAfter = lastAction.addingTimeInterval(0.25)
                    frameTime = .distantPast
                } else if !car, let text = GlideCursor.pastes(body) {
                    issue = .inputUnavailable
                    guard !checking, !touching, cursor.dragStart == nil, touchAllowed, let device,
                          model.session?.id == device.id, model.inputReady, frameTime > lastAction,
                          UserDefaults.standard.bool(forKey:DuoText.clipboardSetting),
                          ClipboardPaste.available, DuoText.validText(text),
                          kind != "computer.text" || DuoText.single(body) else { throw DuoText.Problem.disabled }
                    let ready: @MainActor @Sendable () -> Bool = {
                        self.transition == current && self.streaming && !self.checking && self.touchAllowed && model.inputReady &&
                        model.session?.id == device.id && Date().timeIntervalSince(self.frameTime) < 1.5 &&
                        UserDefaults.standard.bool(forKey:DuoText.clipboardSetting) && model.latestFrame.map(self.valid) == true
                    }
                    issue = .deliveryFailed
                    let outcome = try await ClipboardPaste.paste(text,valid:ready) {
                        do { try await device.command(.keyTap(.character("v"),modifiers:[.command])) }
                        catch { try? await device.command(.releaseAllInput); throw error }
                    }
                    switch outcome {
                    case .pasted: break
                    case .clipboardKept: clipboardKept = true
                    case .unavailable: throw DuoText.Problem.mismatch
                    }
                    try Task.checkCancellation()
                    guard ready() else { throw DuoText.Problem.changed }
                    inputs += 1; lastAction = Date()
                    sendGuard.typed(at:ProcessInfo.processInfo.systemUptime)
                    textDraft.delivered(text,now:ProcessInfo.processInfo.systemUptime)
                    navigated = true
                } else if let action = try sendButton ?? cursor.decode(body) {
                    issue = checking ? .safetyCheck : .inputUnavailable
                    guard !checking, let device, frameTime > lastAction else { throw GlideError("Input unavailable.") }
                    switch action {
                    case let .tap(x,y), let .swipe(x,y,_,_,_): try await avoidIsland([CGPoint(x:x,y:y)],issue:&issue)
                    default: break
                    }
                    if case let .typeText(value) = action, !car {
                        guard touchAllowed, DuoText.direct(value), DuoText.validText(value), DuoText.single(body) else { throw DuoText.Problem.invalid }
                    }
                    if sendButton != nil {
                        // Coordinates are provided only after the model sees the same
                        // recipient, unsent draft and active button in the new image.
                        // Consume permission before touching. Failed delivery is final.
                        guard case .tap = action, transition == current, generation == owner,
                              streaming, touchAllowed, !checking, !touching, !queued, !car,
                              cursor.dragStart == nil, model.session?.id == device.id, model.inputReady,
                              frameTime > max(lastAction,shareAfter), Date().timeIntervalSince(frameTime) < 1.5,
                              model.latestFrame.map(valid) == true, DuoText.single(body),
                              textDraft.takeButton(approval:approval,enabled:UserDefaults.standard.bool(forKey:DuoText.sendSetting),
                                  micReady:audioReady && !quietInput,count:updates.count,arrival:arrival,
                                  now:ProcessInfo.processInfo.systemUptime) else { throw DuoText.Problem.buttonDenied }
                    }
                    if case let .tap(x,y) = action { tapped = true; tapPoint = CGPoint(x:x,y:y) }
                    if queued, let tapPoint {
                        let unchanged = await steady(tapPoint,model)
                        guard unchanged, !checking, !queue.halted, transition == current else {
                            tapped = false
                            issue = .oldView
                            throw GlideError("The screen changed during a run of taps.")
                        }
                    }
                    let size = originalSize
                    issue = .deliveryFailed
                    if case let .swipe(x,y,endX,endY,_) = action {
                        navigated = true
                        if kind == "computer.scroll" {
                            let focus = CGPoint(x:(x+endX)/2, y:(y+endY)/2)
                            scrollFocus = focus
                            scrollRegion = .init(x:focus.x,y:focus.y,horizontal:abs(endX-x)>abs(endY-y))
                            let distance = abs(endY-y)
                            if abs(endX-x) > distance { scrollStep = .horizontal }
                            else if distance < 0.15 { scrollStep = endY < y ? .fineDown : .fineUp }
                            else if distance < 0.4 { scrollStep = endY < y ? .normalDown : .normalUp }
                            else { scrollStep = endY < y ? .largeDown : .largeUp }
                        }
                        verticalScroll = kind != "computer.hotkey" && abs(endY-y) > abs(endX-x)
                    }
                    // Never send the model a partial scroll as the next actionable view.
                    scrollInFlight = kind == "computer.scroll"
                    defer { scrollInFlight = false }
                    let pace = navigated ? 1.0 : 0.65
                    try await PhoneInputDelivery.deliver(action,settleVertical:kind != "computer.hotkey",contextIsValid:{
                        self.transition == current && self.streaming && self.touchAllowed && model.inputReady &&
                        model.session?.id == device.id && Date().timeIntervalSince(self.frameTime) < 1.5 &&
                        model.latestFrame.map(self.valid) == true
                    },send:{ event in
                        try await device.command(CellUseRuntime.nativeCommand(event,width:Int(size.width),height:Int(size.height),orientation:inputOrientation))
                    },sleep:{ delay in try await Task.sleep(for:.seconds(delay * pace)) })
                    try Task.checkCancellation()
                    if case let .typeText(value) = action {
                        sendGuard.typed(at:ProcessInfo.processInfo.systemUptime)
                        textDraft.delivered(value,now:ProcessInfo.processInfo.systemUptime)
                        let following = updates.indices.contains(index+1) ? updates[index+1]["command"] as? [String:Any] : nil
                        navigated = !DuoText.continuesKeyRun(body,next:following)
                    }
                    inputs += 1; lastAction = Date()
                }
                if tapped {
                    chain.tapped(queued:queued)
                    if queued { diagnostics.chainedTap() }
                } else if kind != "computer.move" { chain.end() }
                try Task.checkCancellation()
                let outcome: GlideReport.Result = unconfirmed ? .deliveryFailed : (inputs > before ? .accepted : .processed)
                diagnostics.record(actionKind,outcome,since:began,arrival:arrival,scroll:scrollStep,region:scrollRegion,
                                   link:linkPath,pickupMs:pickupMs,serviceMs:serviceMs)
                if inputs > before && streaming {
                    autoContinue.acted(at:ProcessInfo.processInfo.systemUptime)
                    activity.performedAction()
                    lastHelp = nil
                    if note?.kind == .help || note?.kind == .done { display(nil) }
                }
                if clipboardKept && streaming {
                    display(SessionNote(.help,String(localized:"Your text is typed, but I couldn’t restore what you copied earlier.")))
                }
                if (navigated || tapped) && streaming {
                    if note == nil {
                        display(SessionNote(.progress,verticalScroll ? String(localized:"Scrolling…") : String(localized:"Checking the screen…")))
                    }
                    feedback.began(at:lastAction,vertical:verticalScroll,tap:tapped,target:tapPoint,scrollFocus:scrollFocus)
                    if navigated { cursor = cursor.cleared }
                    tapFollows = updates[(index+1)...].contains { ($0["command"] as? [String:Any])?["type"] as? String == "computer.click" }
                    defer { tapFollows = false }
                    // Wait for a post-input image before acknowledging a tap or lift. If
                    // capture stalls, retain the guard against stale input.
                    let timeout = ContinuousClock.now.advanced(by:.milliseconds(2600))
                    try await frameGate.wait(until:timeout) {
                        feedback.pending != nil && streaming
                    }
                    if feedback.pending != nil && streaming {
                        diagnostics.navigationTimeout()
                        display(SessionNote(.progress,String(localized:"Waiting for the screen to settle.")))
                    }
                }
            } catch {
                chain.end()
                if actionKind == .send || actionKind == .text || (actionKind == .press && DuoText.candidate(body)) { entryFailed = true }
                if kind == "computer.move" { cursor.rejectMove() } else { cursor.discardScrollAnchor() }
                // Retry at most one rejected preflight. Once Return was attempted
                // (including an ambiguous transport failure), never replay it.
                // Visible text can precede clipboard restoration. Evaluate whether
                // the draft is still unused NOW, even if the rejected command
                // arrived before typing finished. Execution above still checks
                // its actual arrival and requires a separate, newer command.
                let preflight = !car && !checking && streaming && touchAllowed && actionKind == .send && sendButton == nil &&
                    (issue == .oldView || issue == .frameTimeout) && updates.count == 1 &&
                    began >= arrival && began-arrival < 2 && DuoText.single(body) && sendGuard.permits(arrival:began)
                if !preflight || !textDraft.permitRetryAfterRejection(now:ProcessInfo.processInfo.systemUptime) {
                    textDraft.clear()
                }
                if queued, feedback.instant, kind == "computer.click" { feedback.refused(at:ProcessInfo.processInfo.systemUptime) }
                try Task.checkCancellation()
                cancelContact()
                if let delivery = error as? PhoneInputDelivery.Failure {
                    switch delivery {
                    case .contextChanged: issue = .contextChanged
                    case .invalidAction: issue = .invalidAction
                    }
                }
                diagnostics.record(actionKind,issue,since:began,arrival:arrival,scroll:scrollStep,region:scrollRegion,link:linkPath,pickupMs:pickupMs,serviceMs:serviceMs)
                if let entry = error as? DuoText.Problem, streaming {
                    display(SessionNote(.help,entry.message))
                } else if launch == nil && streaming && arrival >= acceptingNotesSince && !checking {
                    switch issue {
                    case .unsupported, .invalidAction: display(SessionNote(.help,car ? String(localized:"I can’t do that on CarPlay.") : String(localized:"I can’t perform that action on this iPhone.")))
                    case .deliveryFailed, .inputUnavailable: display(SessionNote(.help,String(localized:"I couldn’t control this screen. Try again.")))
                    case .frameTimeout: display(SessionNote(.progress,String(localized:"I couldn’t see an updated screen.")))
                    default: break
                    }
                }
                // Keep stale commands blocked. Use the previously accepted
                // failure receipt without replaying input on a changed screen.
                if issue != .oldView { failedInputs += 1 }
                receipt["status"] = "failed"
                receipt["code"] = "execution_failed"
            }
            receipt["timestamp"] = Int((ProcessInfo.processInfo.systemUptime-origin)*1e6)
            receipts[id] = receipt; results.append(receipt)
        }
        if !results.isEmpty {
            failure = .replyFailed
            let replyID = UUID().uuidString
            let reply: [String:Any] = ["type":"computer.command.results","event_id":replyID,"results":results,"held_modifiers":[String]()]
            let buffer = RTCDataBuffer(data:try JSONSerialization.data(withJSONObject:reply),isBinary:false)
            let sent = ProcessInfo.processInfo.systemUptime
            guard channel?.sendData(buffer) == true else { throw GlideError("Could not acknowledge command.") }
            diagnostics.sentReply(id:replyID,at:sent)

        }
    }
}
