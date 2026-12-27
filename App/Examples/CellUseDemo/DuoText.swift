import Foundation
import CoreFoundation
import CellUse

/// Live sessions have a separate Unicode path. The original ASCII-only CellUse
/// harness, reply ink, shortcuts and general-purpose key decoder stay unchanged.
enum DuoText {
    static let clipboardSetting = "duo.text.verifiedPaste"
    static let sendSetting = "duo.text.confirmedSend"
    static let maximumBytes = 4096
    static let maximumCharacters = 500
    static let sample = "你好，Duo 82 👍"
    static let searchSample = "skydive82"

    enum Plan: Equatable {
        case keyboard(String), paste(String), submit
    }
    enum Problem: Error, Equatable {
        case invalid, disabled, unavailable, expired, mismatch, changed, submitDenied, rejected
        var message: String {
            switch self {
            case .invalid: "仅支持 1 至 500 字的单行文字，不能含控制字符。"
            case .disabled: "请先在设置开启「中文与长文本输入」。"
            case .unavailable: "本机剪贴板服务不可用。请检查配对后做文字测试。"
            case .expired: "写入已超时，未粘贴。请先核对草稿。"
            case .mismatch: "未能核对剪贴板，已取消粘贴。"
            case .changed: "输入环境已变化，请核对当前草稿。"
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
            switch scalar.properties.generalCategory {
            case .control, .lineSeparator, .paragraphSeparator, .surrogate, .unassigned: return false
            case .format:
                // ZWJ emoji and non-joining scripts are allowed. No bidi overrides or invisible separators.
                if scalar.value != 0x200D && scalar.value != 0x200C { return false }
            case .nonspacingMark, .enclosingMark: break
            default: visible = true
            }
        }
        return visible
    }

    static func plan(_ body: [String:Any], pasteEnabled: Bool, available: Bool) throws -> Plan {
        guard single(body) else { throw Problem.invalid }
        let value: String
        switch body["type"] as? String {
        case "computer.text":
            guard body.keys.allSatisfy({ ["type","text","modifiers","count"].contains($0) }),
                  let text = body["text"] as? String else { throw Problem.invalid }
            value = text
        case "computer.press":
            if let key = body["key"] as? String, ["return","enter"].contains(key.lowercased()) {
                guard body.keys.allSatisfy({ ["type","key","modifiers","count"].contains($0) }) else {
                    throw Problem.submitDenied
                }
                return .submit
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
        mutating func record(now: Double) { typedAt = now; askedAt = nil }
        mutating func clear() { typedAt = nil; askedAt = nil }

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

#if os(iOS)
import DeviceHubCore
import DeviceHubClient

@MainActor enum DuoPairedText {
    static func write(_ text: String, valid: @MainActor () -> Bool) async throws {
        guard valid(), skydive_text_available() else { throw DuoText.Problem.unavailable }
        var bytes = Array(text.utf8)
        let token = bytes.withUnsafeBufferPointer { skydive_text_stage($0.baseAddress,$0.count) }
        _ = bytes.withUnsafeMutableBytes { $0.initializeMemory(as:UInt8.self,repeating:0) }
        guard token != 0 else { throw DuoText.Problem.unavailable }
        defer { _ = skydive_text_poll(token,true) }
        let end = ContinuousClock.now.advanced(by:.seconds(2))
        while ContinuousClock.now < end {
            try Task.checkCancellation()
            guard valid() else { throw DuoText.Problem.changed }
            switch skydive_text_poll(token,false) {
            case 0: try await Task.sleep(for:.milliseconds(12))
            case 1: return
            case -2: throw DuoText.Problem.expired
            case -4,-5: throw DuoText.Problem.mismatch
            default: throw DuoText.Problem.unavailable
            }
        }
        throw DuoText.Problem.expired
    }

    static func deliver(_ action: DuoText.Plan, session: DeviceSession,
                        valid: @MainActor () -> Bool) async throws {
        try await DuoText.perform(action,valid:valid,stage:{ try await write($0,valid:valid) },stroke:{ key in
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
