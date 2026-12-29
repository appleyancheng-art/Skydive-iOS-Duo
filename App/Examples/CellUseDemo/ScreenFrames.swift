import CoreGraphics
import CoreVideo
import Foundation
import QuartzCore
import VideoToolbox

/// Picks, scales and turns recorded frames away from the main thread. iOS records
/// about 60 frames a second; most are never scaled. All state stays on one queue.
final class ScreenFrames: @unchecked Sendable {
    struct Frame: @unchecked Sendable {
        let image: CGImage
        /// As CACurrentMediaTime counts.
        let time: Double
        /// How the interface was turned when this image was made upright.
        let turn: Int32
    }

    // Skydive sends OpenAI at most eight frames a second and looks more often
    // while it waits for the result of a touch.
    private static let spacing = 0.06
    // iOS may send nothing while the screen stands still. The last frame is then
    // still right, but not forever: after this, Skydive goes back to screenshots.
    private static let still = 0.15...3.0

    let queue = DispatchQueue(label:"skydive.screen.frames",qos:.userInitiated)
    private let width: Int, height: Int
    private let turn: @Sendable () -> Int32
    private let sink: @Sendable (Frame) -> Void
    private var latest: (image: CVPixelBuffer, time: Double)?
    private var lastSent = 0.0, sentImage = 0.0
    // A still screen is published again and again, but converted only once.
    private var ready: (source: CVPixelBuffer, turn: Int32, image: CGImage)?
    private var clock: DispatchSourceTimer?
    private var scaler: VTPixelTransferSession?
    private var rotator: VTPixelRotationSession?

    /// The size is that of the upright phone's image. `turn` gives degrees as
    /// `skydive_screen_turn` does.
    init(width: Int, height: Int, turn: @escaping @Sendable () -> Int32, sink: @escaping @Sendable (Frame) -> Void) {
        self.width = width; self.height = height; self.turn = turn; self.sink = sink
        VTPixelTransferSessionCreate(allocator:nil,pixelTransferSessionOut:&scaler)
        VTPixelRotationSessionCreate(nil,&rotator)
        let timer = DispatchSource.makeTimerSource(queue:queue)
        timer.schedule(deadline:.now()+0.03,repeating:0.03,leeway:.milliseconds(5))
        timer.setEventHandler { [weak self] in self?.publish() }
        timer.resume()
        clock = timer
    }

    deinit { clock?.cancel() }

    /// Call on `queue`.
    func add(_ image: CVPixelBuffer) {
        latest = (image,CACurrentMediaTime())
        publish()
    }

    /// Call on `queue` when iOS says that the screen hasn't changed.
    func unchanged() { if let image = latest?.image { latest = (image,CACurrentMediaTime()) } }

    private func publish() {
        let now = CACurrentMediaTime()
        guard let latest, now - lastSent >= Self.spacing else { return }
        let time: Double
        if latest.time > sentImage { time = latest.time }
        else if Self.still.contains(now - latest.time) { time = now }
        else { return }
        let turn = turn()
        guard turn >= 0 else { return }
        let image: CGImage
        if let ready, ready.source === latest.image, ready.turn == turn { image = ready.image }
        else {
            guard let made = upright(latest.image,turn) else { return }
            image = made
            ready = (latest.image,turn,made)
        }
        lastSent = now
        sentImage = latest.time
        sink(Frame(image:image,time:time,turn:turn))
    }

    private func upright(_ source: CVPixelBuffer, _ turn: Int32) -> CGImage? {
        // Recordings normally keep the upright phone's shape while an app is wide.
        let wide = CVPixelBufferGetWidth(source) > CVPixelBufferGetHeight(source)
        guard !wide || turn != 0, let scaler,
              let scaled = wide ? buffer(height,width) : buffer(width,height),
              VTPixelTransferSessionTransferImage(scaler,from:source,to:scaled) == noErr else { return nil }
        var picture = scaled
        if turn != 0 && !wide {
            guard let rotator, let turned = buffer(height,width),
                  VTSessionSetProperty(rotator,key:kVTPixelRotationPropertyKey_Rotation,
                                       value:turn == 90 ? kVTRotation_CW90 : kVTRotation_CCW90) == noErr,
                  VTPixelRotationSessionRotateImage(rotator,scaled,turned) == noErr else { return nil }
            picture = turned
        }
        var image: CGImage?
        VTCreateCGImageFromCVPixelBuffer(picture,options:nil,imageOut:&image)
        return image
    }

    // The image may keep its buffer, so never reuse one.
    private func buffer(_ width: Int, _ height: Int) -> CVPixelBuffer? {
        var made: CVPixelBuffer?
        CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,
                            [kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
        return made
    }
}
