import Foundation
import CoreFoundation
import CellUse

/// Live sessions have a separate Unicode path. The original ASCII-only CellUse
/// harness, reply ink, shortcuts and general-purpose key decoder stay unchanged.
enum DuoText {
    static let clipboardSetting = "duo.text.verifiedPaste"
    static let sendSetting = "duo.text.confirmedSend"
    static let maximumBytes = 16_000
    static let maximumCharacters = 4000
    static let sample = "你好，Duo 84 👍"
    static let searchSample = "skydive84"

    enum Plan: Equatable {
        case keyboard(String), paste(String), submit
    }
    enum Problem: Error, Equatable {
        case invalid, disabled, unavailable, expired, mismatch, changed, submitDenied, rejected, buttonDenied
        var message: String {
            switch self {
            case .invalid: "仅支持 1 至 4000 字的文字，可换行，请去掉不支持的控制字符。"
            case .disabled: "请先在设置开启「中文与长文本输入」。"
            case .unavailable: "本机剪贴板服务不可用。请检查配对后做文字测试。"
            case .expired: "写入已超时，未粘贴。请先核对草稿。"
            case .mismatch: "剪贴板校验或恢复失败，请核对输入框和剪贴板，勿重复发送。"
            case .changed: "输入环境已变化，请核对当前草稿。"
            case .buttonDenied: "未补点发送按钮，请查看同一条消息是否已出现，避免重复发送。"
            case .submitDenied: "未发送。请先核对消息和收件人，必要时手动发送。"
            case .rejected: "按键未确认，请核对输入框。不要重复发送。"
            }
        }
    }
    enum Stroke: Equatable { case character(Character), releaseKeys, paste, submit }

    // Use the same gate as the original direct keyboard. A regular query
    // never consults the pasteboard, even when the Unicode switch is on.
    static func direct(_ value: String) -> Bool {
        (1...32).contains(value.utf8.count) && value.utf8.allSatisfy { (32...126).contains($0) }
    }

    static func continuesKeyRun(_ body:[String:Any], next:[String:Any]?) -> Bool {
        guard let next, body["type"] as? String == "computer.press", next["type"] as? String == "computer.press",
              case .keyboard = try? plan(body,pasteEnabled:false,available:false),
              case .keyboard = try? plan(next,pasteEnabled:false,available:false) else { return false }
        return true
    }

    enum TestResult: Equatable { case exact, loneV, missing, other }
    static func check(_ received: String?, expected: String) -> TestResult {
        guard let received, !received.isEmpty else { return .missing }
        if received.utf8.elementsEqual(expected.utf8) { return .exact }
        if received == "v" || received == "V" { return .loneV }
        return .other
    }

    static func candidate(_ body: [String:Any]) -> Bool {
        switch body["type"] as? String {
        case "computer.text": return true
        case "computer.press":
            let key = (body["key"] as? String)?.lowercased()
            return body["character"] != nil || key == "return" || key == "enter"
        default: return false
        }
    }
    static func single(_ body: [String:Any]) -> Bool {
        guard body["modifiers"] == nil || (body["modifiers"] as? [Any])?.isEmpty == true else { return false }
        if let count = body["count"] {
            guard let n = count as? NSNumber, CFGetTypeID(n) != CFBooleanGetTypeID(), n.doubleValue == 1 else { return false }
        }
        return true
    }

    static func validText(_ value: String) -> Bool {
        guard (1...maximumBytes).contains(value.utf8.count), value.count <= maximumCharacters,
              !value.trimmingCharacters(in:.whitespacesAndNewlines).lowercased().hasPrefix("[[skydive:")
        else { return false }
        var visible = false
        for scalar in value.unicodeScalars {
            if scalar == "\n" || scalar == "\t" { continue }
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .surrogate, .unassigned: return false
            case .format:
                // ZWJ emoji and non-joining scripts are allowed. No bidi overrides or invisible separators.
                if scalar.value != 0x200D && scalar.value != 0x200C { return false }
            case .nonspacingMark, .enclosingMark: break
            default: visible = true
            }
        }
        return visible || (value.count <= 5 && value.allSatisfy { $0 == "\n" })
    }

    static func plan(_ body: [String:Any], pasteEnabled: Bool, available: Bool) throws -> Plan {
        guard single(body) else { throw Problem.invalid }
        let value: String
        switch body["type"] as? String {
        case "computer.text":
            guard body.keys.allSatisfy({ ["type","text","modifiers","count"].contains($0) }),
                  let text = body["text"] as? String else { throw Problem.invalid }
            value = text.replacingOccurrences(of:"\r\n",with:"\n").replacingOccurrences(of:"\r",with:"\n")
        case "computer.press":
            if let key = body["key"] as? String, ["return","enter"].contains(key.lowercased()) {
                guard body.keys.allSatisfy({ ["type","key","modifiers","count"].contains($0) }) else {
                    throw Problem.submitDenied
                }
                guard pasteEnabled, available else { throw Problem.disabled }
                return .paste("\n")
            }
            guard body.keys.allSatisfy({ ["type","character","modifiers","count"].contains($0) }),
                  let text = body["character"] as? String, text.utf8.count <= maximumBytes, text.count == 1
            else { throw Problem.invalid }
            value = text
        default: throw Problem.invalid
        }
        guard validText(value) else { throw Problem.invalid }
        if direct(value) { return .keyboard(value) }
        guard pasteEnabled else { throw Problem.disabled }
        guard available else { throw Problem.unavailable }
        return .paste(value)
    }

    /// A paste can only generate Cmd+V, never Return. Submission consumes a
    /// separate, time-limited draft on a later screen. No text is retained here.
    struct Draft {
        private var typedAt: Double?
        private var askedAt: Double?
        var hasQuestion: Bool { askedAt != nil }
        // Store timings only. A rejected preflight may allow another Return
        // request. A completed Return may allow one visually targeted tap.
        // These states are disjoint, and neither stores any message content.
        private enum Next {
            case retry
            case button(deadline: Double)
        }
        private var next: Next?
        private var visibleAt: Double?
        mutating func clear() { self = Self() }
        mutating func record(now: Double) { clear(); typedAt = now }

        // Successful Command-V and restoration of the old clipboard are
        // independent. Only a delivered keystroke reaches this method.
        mutating func delivered(_ text: String, now: Double) {
            clear()
            if text.contains(where:{ !$0.isWhitespace }) { record(now:now) }
        }

        mutating func permitRetryAfterRejection(now: Double) -> Bool {
            guard next == nil, recent(now:now) else { return false }
            next = .retry
            return true
        }
        var awaitingReview: Bool { next != nil }
        func reviewing(at now: Double) -> Bool {
            switch next {
            case .retry: recent(now:now)
            case .button(let deadline): now <= deadline
            case nil: false
            }
        }
        mutating func published(at time: Double) {
            guard next != nil, visibleAt == nil, time.isFinite else { return }
            visibleAt = time
        }
        func canPressReturn(arrival: Double) -> Bool {
            switch next {
            case nil: return true
            case .retry: return visibleAt.map { arrival >= $0 } ?? false
            case .button: return false
            }
        }
        mutating func returnCompleted(now: Double) {
            clear()
            next = .button(deadline:now + 15)
        }
        mutating func takeButton(approval: ActionApproval, enabled: Bool, micReady: Bool,
                                 count: Int, arrival: Double, now: Double) -> Bool {
            defer { clear() }
            guard case .button(let deadline) = next, let visibleAt,
                  micReady, approval != .confirm || enabled, count == 1,
                  arrival.isFinite, now.isFinite, arrival >= visibleAt,
                  arrival <= now, now - arrival < 2, now <= deadline else { return false }
            return true
        }

        // A displayed prompt establishes ordering only. The live model has to
        // understand the user's subsequent speech. No voice samples are retained.
        mutating func question(arrival: Double) {
            guard let typedAt, recent(now:arrival), arrival >= typedAt + 0.35 else { return }
            askedAt = arrival
        }
        func recent(now: Double) -> Bool {
            guard let t = typedAt else { return false }
            return now.isFinite && (0...45).contains(now - t)
        }
        mutating func takeSubmission(enabled: Bool, count: Int, arrival: Double, now: Double) -> Bool {
            defer { clear() }
            guard enabled, count == 1, let askedAt, recent(now:now),
                  arrival.isFinite, arrival >= askedAt + 1, arrival <= now, now-arrival < 2 else { return false }
            return true
        }
    }

    @MainActor static func perform(_ plan: Plan, valid: @MainActor () -> Bool,
                                   stage: @MainActor (String) async throws -> Void,
                                   stroke: @MainActor (Stroke) async throws -> Void) async throws {
        try Task.checkCancellation()
        guard valid() else { throw Problem.changed }
        switch plan {
        case .keyboard(let text):
            guard direct(text), validText(text) else { throw Problem.invalid }
            try await PhoneInputDelivery.deliver(.typeText(text),contextIsValid:valid,send:{ event in
                switch event {
                case .character(let ch): try await stroke(.character(ch))
                case .releaseAll: try await stroke(.releaseKeys)
                default: throw Problem.invalid
                }
            },sleep:{ delay in try await Task.sleep(for:.seconds(delay * 0.65)) })
        case .paste(let text):
            guard !direct(text), validText(text) else { throw Problem.invalid }
            try await stage(text)
            try Task.checkCancellation()
            guard valid() else { throw Problem.changed }
            try await stroke(.paste)
        case .submit:
            try await stroke(.submit)
        }
        try Task.checkCancellation()
        guard valid() else { throw Problem.changed }
    }
}

extension ActionApproval {
    // No mode can repeat a submit, send a stale draft or bypass a server check.
    // Only the session model interprets speech. The local checks enforce order.
    func authorizeSubmission(draft: inout DuoText.Draft, enabled: Bool, micReady: Bool,
                             count: Int, arrival: Double, now: Double) -> Bool {
        guard draft.canPressReturn(arrival:arrival) else { draft.clear(); return false }
        if self == .confirm {
            return draft.takeSubmission(enabled:enabled && micReady,count:count,arrival:arrival,now:now)
        }
        defer { draft.clear() }
        return micReady && count == 1 && draft.recent(now:now) && arrival.isFinite &&
            arrival <= now && now - arrival < 2 && draft.recent(now:arrival)
    }
}

#if os(iOS)
import DeviceHubCore
import DeviceHubClient

@MainActor enum DuoPairedText {
    static func deliver(_ action: DuoText.Plan, session: DeviceSession,
                        valid: @MainActor () -> Bool) async throws {
        if case let .paste(text) = action {
            guard DuoText.validText(text), !DuoText.direct(text), ClipboardPaste.available else { throw DuoText.Problem.unavailable }
            let status = try await ClipboardPaste.paste(text,valid:valid) {
                do { try await session.command(.keyTap(.character("v"),modifiers:.command)) }
                catch { try? await session.command(.releaseAllInput); throw DuoText.Problem.rejected }
            }
            guard case .pasted = status else { throw DuoText.Problem.mismatch }
            return
        }
        try await DuoText.perform(action,valid:valid,stage:{ _ in throw DuoText.Problem.invalid },stroke:{ key in
            let command: DeviceCommand = switch key {
            case .character(let c): .keyTap(.character(c),modifiers:[])
            case .releaseKeys: .releaseAllInput
            // DeviceHub serializes this specific chord into four ordered HID reports.
            case .paste: .keyTap(.character("v"),modifiers:.command)
            case .submit: .keyTap(.return,modifiers:[])
            }
            do { try await session.command(command) }
            catch {
                // Best effort in case the transport lost a key-up edge. No retry.
                // PhoneInputDelivery already balances direct input on failure.
                if key == .paste || key == .submit { try? await session.command(.releaseAllInput) }
                throw DuoText.Problem.rejected
            }
        })
    }
}
#endif
