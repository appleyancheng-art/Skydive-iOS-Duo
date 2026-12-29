import Foundation

/// Pastes one piece of text into the focused field. The paired session saves the
/// phone's clipboard first and returns it afterwards. Text is never recorded.
@MainActor enum ClipboardPaste {
    enum Outcome {
        case pasted
        /// Nothing was pasted and the clipboard is as it was.
        case unavailable
        /// The text was pasted, but the original clipboard isn't back yet.
        case clipboardKept
    }

    static var available: Bool { skydive_paste_available() }

    static func paste(_ text: String, valid: @MainActor () -> Bool, commandV: @MainActor () async throws -> Void) async throws -> Outcome {
        try Task.checkCancellation()
        guard valid() else { throw GlideError("Paste cancelled.") }
        let bytes = Array(text.utf8)
        let id = bytes.withUnsafeBufferPointer { skydive_paste_begin($0.baseAddress,UInt($0.count)) }
        guard id != 0 else { return .unavailable }
        var sent = false
        // Also runs when cancelled or refused, so the clipboard always returns.
        defer { if !sent { skydive_paste_finish(id,false) } }
        var status = try await settled(id,while:0,within:.seconds(6))
        guard status == 1 else { return .unavailable }
        guard valid() else { throw GlideError("Screen changed.") }
        sent = true
        do { try await commandV() } catch {
            skydive_paste_finish(id,true)
            throw error
        }
        skydive_paste_finish(id,true)
        status = try await settled(id,while:1,within:.seconds(6))
        return status == 2 ? .pasted : .clipboardKept
    }

    private static func settled(_ id: UInt64, while pending: Int32, within limit: Duration) async throws -> Int32 {
        let deadline = ContinuousClock.now.advanced(by:limit)
        while true {
            try Task.checkCancellation()
            let status = skydive_paste_poll(id)
            if status != pending || ContinuousClock.now >= deadline { return status }
            try await Task.sleep(for:.milliseconds(10))
        }
    }
}
