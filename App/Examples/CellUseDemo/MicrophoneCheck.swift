import SwiftUI
import AVFoundation
import Accelerate
import OSLog

enum PhoneMic {
    static func activate(alternate: Bool = false) throws {
        let audio = AVAudioSession.sharedInstance()
        try audio.setCategory(.record, mode:.measurement)
        try? audio.setPreferredSampleRate(48000)
        try? audio.setPreferredIOBufferDuration(0.01)
        try audio.setActive(true)
        try preferBuiltIn(alternate:alternate)
    }

    /// Records alongside other apps, so music can start without ending the session.
    /// Pass `car` for a CarPlay session, which always has a car connected.
    static func activateShared(builtIn: Bool = false, car: Bool = false, alternate: Bool = false) throws {
        let audio = AVAudioSession.sharedInstance()
        // Before this session is active, its route can name the iPhone's speaker
        // even with a car connected. The inputs, listed for recording, show it too.
        let before = audio.currentRoute.outputs.map(\.portType)
        var car = car || before.contains(.carAudio)
        var listed = false
        if !car {
            if audio.category != .playAndRecord {
                try audio.setCategory(.playAndRecord,mode:.default,options:[.mixWithOthers])
            }
            listed = audio.availableInputs?.contains { $0.portType == .carAudio } == true
            car = listed
        }
        // The iPhone microphone in the default mode moves other apps' sound to the
        // phone, and the car's can supply only digital silence. Video recording
        // mode pairs the iPhone microphone with the car's output.
        let mode: AVAudioSession.Mode = car ? .videoRecording : .default
        let options: AVAudioSession.CategoryOptions = car ? [.mixWithOthers] : [.defaultToSpeaker,.allowBluetoothHFP,.mixWithOthers]
        // Never repeat this while recording. iOS drops mixWithOthers for a moment
        // when it applies a category, and that alone stops other apps' music.
        if audio.category != .playAndRecord || audio.mode != mode || !audio.categoryOptions.isSuperset(of:options) {
            try audio.setCategory(.playAndRecord,mode:mode,options:options)
        }
        try? audio.setPreferredSampleRate(48000)
        try? audio.setPreferredIOBufferDuration(0.01)
        try? audio.setAllowHapticsAndSystemSoundsDuringRecording(true)
        // Choose the iPhone's microphone before starting. Starting on the car's and
        // then switching changes the route under other apps, which can pause music.
        if car { try? preferBuiltIn(alternate:false) }
        try audio.setActive(true)
        if builtIn || audio.currentRoute.inputs.contains(where:{ $0.portType == .carAudio }) {
            try preferBuiltIn(alternate:alternate)
        }
        let after = audio.currentRoute
        Logger(subsystem:"com.skydive.audio",category:"route").notice("car \(car) listed \(listed) before \(before.map(\.rawValue),privacy:.public) out \(after.outputs.map(\.portType.rawValue),privacy:.public) in \(after.inputs.map(\.portType.rawValue),privacy:.public)")
    }

    private static func preferBuiltIn(alternate: Bool) throws {
        let audio = AVAudioSession.sharedInstance()
        guard let mic = audio.availableInputs?.first(where:{ $0.portType == .builtInMic }) else { return }
        try audio.setPreferredInput(mic)
        if alternate, let front = mic.dataSources?.first(where:{ $0.orientation == .front && $0.dataSourceID != mic.selectedDataSource?.dataSourceID }) {
            try? mic.setPreferredDataSource(front)
        }
    }
}

// A standalone check with no WebRTC, screen capture or file output.
struct MicrophoneCheck: View {
    @Environment(\.scenePhase) private var phase
    @State private var running = false
    @State private var muted = false
    @State private var result: LocalizedStringKey = "Say a few words during the five-second test."
    @State private var peak: Float = 0
    var body: some View {
        VStack(spacing:24) {
            Image(systemName:running ? "waveform" : "mic").font(.system(size:52)).foregroundStyle(.blue)
            Text(result).font(.title3.weight(.medium)).multilineTextAlignment(.center)
            ProgressView(value:min(1,peak * 8)).accessibilityLabel("Peak microphone level")
            Button(muted ? "Unmute and test" : running ? "Stop test" : "Test microphone") {
                if muted {
                    do { try AVAudioApplication.shared.setInputMuted(false); muted = false }
                    catch { result = "Couldn’t unmute this app."; return }
                }
                running.toggle()
            }.buttonStyle(.borderedProminent)
            Text("Only on this iPhone. No audio is saved or sent. Other audio may pause.")
                .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(32).navigationTitle("Microphone")
        .onChange(of:phase) { _, next in if next == .background { running = false } }
        .task(id:running) { if running { await check() } }
    }

    private func check() async {
        defer { running = false }
        peak = 0
        guard await AVAudioApplication.requestRecordPermission() else {
            result = "Allow microphone access for Skydive in Settings."; return
        }
        guard !Task.isCancelled, phase == .active else { return }
        muted = AVAudioApplication.shared.isInputMuted
        guard !muted else { result = "Skydive’s microphone is muted."; return }
        let engine = AVAudioEngine()
        let session = AVAudioSession.sharedInstance()
        defer {
            engine.stop()
            try? session.setActive(false,options:.notifyOthersOnDeactivation)
            try? session.setPreferredInput(nil)
        }
        do {
            try PhoneMic.activate()
            let node = engine.inputNode
            let format = node.outputFormat(forBus:0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                result = "No microphone available."; return
            }
            let (levels, sink) = AsyncStream<Float>.makeStream(bufferingPolicy:.bufferingNewest(1))
            node.installTap(onBus:0,bufferSize:2048,format:format,block:Self.meter(sink))
            defer { node.removeTap(onBus:0); sink.finish() }
            try engine.start()
            result = "Speak now…"
            let timeout = Task {
                try await Task.sleep(for:.seconds(5))
                sink.finish()
            }
            defer { timeout.cancel() }
            var received = false
            for await level in levels {
                received = true
                peak = max(peak,level)
            }
            if Task.isCancelled { result = "Test stopped." }
            else if !received { result = "The microphone didn’t start." }
            else { result = peak > 3.0/32768 ? "Sound detected" : "The iPhone returned silence." }
        } catch { result = "Couldn’t start the mic. \(error.localizedDescription)" }
    }

    nonisolated private static func meter(_ sink: AsyncStream<Float>.Continuation) -> AVAudioNodeTapBlock {
        { buffer, _ in
            guard let samples = buffer.floatChannelData, buffer.frameLength > 0 else { return }
            var value: Float = 0
            vDSP_maxmgv(samples[0],1,&value,vDSP_Length(buffer.frameLength))
            sink.yield(value)
        }
    }
}
