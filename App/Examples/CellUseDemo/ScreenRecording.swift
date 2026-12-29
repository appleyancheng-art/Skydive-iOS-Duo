import DeviceHubClient
import DeviceHubCore
import OSLog
import ScreenCaptureKit

/// The optional faster source for the iPhone's screen during a session. iOS asks
/// the person every time and shows that the screen is recorded. Without it, and
/// always for CarPlay, sessions use screenshots.
@MainActor @Observable final class ScreenRecording: NSObject {
    static let shared = ScreenRecording()
    static let key = SmoothScreen.key
    private(set) var on = false
    var available: Bool { SCContentSharingPicker.shared.isAvailable }

    @ObservationIgnored private weak var model: ProbeModel?
    @ObservationIgnored private var size = (width:0,height:0)
    @ObservationIgnored private var stream: SCStream?
    @ObservationIgnored private var output: Output?
    @ObservationIgnored private var observing = false
    private let log = Logger(subsystem:"com.skydive.screen",category:"recording")

    /// Show Apple's prompt. Declining keeps the session on screenshots.
    func ask(for model: ProbeModel, cursor: GlideCursor) {
        guard available, stream == nil else { return }
        self.model = model
        size = (min(cursor.width,cursor.height),max(cursor.width,cursor.height))
        let picker = SCContentSharingPicker.shared
        if !observing { picker.add(self); observing = true }
        var configuration = SCContentSharingPickerConfiguration()
        // Skydive has its own microphone, which must not depend on the recording.
        configuration.showsMicrophoneControl = false
        picker.defaultConfiguration = configuration
        picker.isActive = true
        picker.present()
    }

    /// Ends with the session. A prompt answered later is ignored.
    func stop() {
        model = nil
        if observing { SCContentSharingPicker.shared.isActive = false }
        let old = stream
        ended()
        if let old { Task { try? await old.stopCapture() } }
    }

    private func ended() {
        stream = nil; output = nil; on = false
        // Bring screenshots back at once.
        skydive_screen_recorded(false)
    }

    private func begin(_ filter: SCContentFilter) async {
        guard let model, stream == nil else { return }
        let configuration = SCStreamConfiguration()
        configuration.capturesAudio = false
        let output = Output(ScreenFrames(width:size.width,height:size.height,turn:{ skydive_screen_turn() }) { [weak model] frame in
            Task { @MainActor in
                // A frame can still be on its way when the recording ends.
                guard ScreenRecording.shared.on else { return }
                model?.receive(recorded:frame)
            }
        })
        let next = SCStream(filter:filter,configuration:configuration,delegate:self)
        stream = next
        self.output = output
        do {
            try next.addStreamOutput(output,type:.screen,sampleHandlerQueue:output.frames.queue)
            try await next.startCapture()
            if stream === next { on = true } else { try? await next.stopCapture() }
        } catch {
            log.error("start failed \((error as NSError).code)")
            if stream === next { ended() }
        }
    }

    private final class Output: NSObject, SCStreamOutput, Sendable {
        let frames: ScreenFrames
        init(_ frames: ScreenFrames) { self.frames = frames }

        func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
            guard type == .screen else { return }
            let info = (CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,createIfNecessary:false) as? [[SCStreamFrameInfo:Any]])?.first
            let status = (info?[.status] as? Int).flatMap(SCFrameStatus.init(rawValue:))
            if let image = CMSampleBufferGetImageBuffer(sampleBuffer), status == nil || status == .complete || status == .started {
                frames.add(image)
            } else if status == .idle {
                frames.unchanged()
            }
        }
    }
}

extension ScreenRecording: SCContentSharingPickerObserver, SCStreamDelegate {
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) {
        nonisolated(unsafe) let filter = filter
        Task { @MainActor in await self.begin(filter) }
    }
    nonisolated func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) {}
    nonisolated func contentSharingPickerStartDidFailWithError(_ error: any Error) {
        let code = (error as NSError).code
        Task { @MainActor in self.log.error("prompt failed \(code)") }
    }
    nonisolated func stream(_ stream: SCStream, didStopWithError error: any Error) {
        let id = ObjectIdentifier(stream), code = (error as NSError).code
        Task { @MainActor in
            self.log.notice("stopped \(code)")
            if let current = self.stream, ObjectIdentifier(current) == id { self.ended() }
        }
    }
}

extension RemoteDisplayFrame {
    var recorded: Bool { metadata.kind == .videoFrame }
}
