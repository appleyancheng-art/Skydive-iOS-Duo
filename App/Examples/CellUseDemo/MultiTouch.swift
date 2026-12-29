import Foundation

/// Plays a gesture on the phone through the paired session, which lifts every
/// finger however it ends.
@MainActor enum MultiTouch {
    static var available: Bool { skydive_touches_available() }

    static func play(_ gesture: TouchGesture, valid: @MainActor () -> Bool) async throws {
        try Task.checkCancellation()
        guard valid() else { throw GlideError("Gesture cancelled.") }
        let contacts = gesture.steps.joined().map { finger in
            finger.map { SkydiveContact(x:UInt16($0.x*65535),y:UInt16($0.y*65535),down:1) } ?? SkydiveContact(x:0,y:0,down:0)
        }
        let id = contacts.withUnsafeBufferPointer {
            skydive_touches_begin($0.baseAddress,UInt(gesture.steps[0].count),UInt(gesture.steps.count))
        }
        guard id != 0 else { throw GlideError("Gesture unavailable.") }
        // Does nothing once the gesture has finished.
        defer { skydive_touches_cancel(id) }
        let deadline = ContinuousClock.now.advanced(by:.milliseconds(gesture.steps.count*16+3000))
        while true {
            try Task.checkCancellation()
            switch skydive_touches_poll(id) {
            case 0: break
            case 1: return
            default: throw GlideError("Gesture stopped.")
            }
            guard valid(), ContinuousClock.now < deadline else { throw GlideError("Screen changed.") }
            try await Task.sleep(for:.milliseconds(10))
        }
    }
}
