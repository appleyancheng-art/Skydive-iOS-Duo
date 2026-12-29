import CellUseRuntime
import DeviceHubClient
import DeviceHubCore
import DeviceHubMedia
import SwiftUI
import UIKit

// A real UIKit destination, never a chat service. Only the delegate callback
// counts as a Return. No network, contacts, agent, or programmatic success path.
@MainActor private final class LocalTextTarget: NSObject, UITextFieldDelegate {
    weak var field: UITextField?
    var expectingReturn = false
    var received = false

    func textFieldShouldReturn(_ textField: UITextField) -> Bool {
        if expectingReturn, field === textField, textField.isFirstResponder,
           textField.text == DuoText.sample, textField.window?.isKeyWindow == true {
            received = true
        }
        expectingReturn = false
        return false
    }
}

private struct LocalDraftBox: UIViewRepresentable {
    let target: LocalTextTarget
    func makeUIView(context: Context) -> UITextField {
        let box = UITextField()
        box.borderStyle = .roundedRect
        box.placeholder = "等待本机输入"
        box.accessibilityLabel = "本机测试草稿"
        box.autocapitalizationType = .none
        box.autocorrectionType = .no
        box.spellCheckingType = .no
        box.smartDashesType = .no
        box.smartQuotesType = .no
        box.keyboardType = .asciiCapable
        box.returnKeyType = .send
        box.delegate = target
        target.field = box
        return box
    }
    func updateUIView(_ uiView: UITextField, context: Context) {}
}

struct DuoTextCheck: View {
    let model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @AppStorage(DuoText.clipboardSetting) private var enabled = false
    @State private var target = LocalTextTarget()
    @State private var job: Task<Void,Never>?
    @State private var detail = "点测试后请勿手动输入、切换应用或转动手机。"
    @State private var passed = false

    var body: some View {
        VStack(spacing:12) {
            HStack {
                Text("文字输入与发送").font(.headline)
                Spacer()
                Button(job == nil ? "关闭" : "停止") {
                    if let job { job.cancel() } else { dismiss() }
                }
            }
            Text(verbatim:model.challenge)
                .font(.system(size:24,weight:.semibold,design:.monospaced))
                .lineLimit(1).minimumScaleFactor(0.55).accessibilityLabel("本机画面校验码")
            LocalDraftBox(target:target).frame(height:40)
            ScrollView {
                VStack(spacing:14) {
                    Text(detail).font(.subheadline).foregroundStyle(passed ? Color.green : Color.primary)
                    Button("测试普通搜索输入") { start(unicode:false) }
                        .buttonStyle(.borderedProminent).disabled(job != nil)
                    Text("直接键入「\(DuoText.searchSample)」，不读写剪贴板，不执行搜索。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Divider()
                    Button("测试中文和回车") { start(unicode:true) }
                        .buttonStyle(.borderedProminent).disabled(job != nil || !enabled)
                    Text(enabled
                         ? "「\(DuoText.sample)」会临时借用剪贴板并尝试恢复，可能同步至其他设备。核对完整文字后才在本页测试一次回车。"
                         : "请先在设置开启「中文与长文本输入」。两项测试均无需开启消息发送。")
                        .font(.footnote).foregroundStyle(.secondary)
                    Text("测试仅限本页，不启动语音或共享，不向联系人发送消息。")
                        .font(.footnote).foregroundStyle(.secondary)
                }.frame(maxWidth:.infinity)
            }
        }
        .padding(18)
        .background(Color(uiColor:.systemBackground))
        .interactiveDismissDisabled(job != nil)
        .onChange(of:phase) { _, next in if next != .active { job?.cancel() } }
        .onDisappear { job?.cancel() }
    }

    private func start(unicode: Bool) {
        guard (!unicode || enabled), job == nil, phase == .active, model.liveFrameSignal == nil, !model.testing else { return }
        passed = false
        target.received = false
        target.expectingReturn = false
        target.field?.resignFirstResponder()
        target.field?.text = ""
        target.field?.returnKeyType = unicode ? .send : .search
        detail = "正在连接并验证本机画面…"
        job = Task {
            defer { job = nil }
            do {
                try await model.restorePhone()
                try Task.checkCancellation()
                try await run(unicode:unicode)
            } catch is CancellationError {
                detail = "测试已停止。"
            } catch let error as DuoText.Problem {
                detail = error.message
            } catch let error as GlideError {
                detail = error.message
            } catch {
                detail = "测试未完成。请先检查手机控制和回环连接。"
            }
            target.expectingReturn = false
            target.field?.resignFirstResponder()
            if model.liveFrameSignal == nil && !model.closing && (model.hasSession || model.connecting) {
                await model.stop()
            }
        }
    }

    private func run(unicode: Bool) async throws {
        guard let session = model.session, let field = target.field else { throw DuoText.Problem.changed }
        let marker = model.challenge
        let start = Date()
        for _ in 0..<75 where model.previousFrameTime <= start {
            try await Task.sleep(for:.milliseconds(80))
        }
        guard model.readyToStream, model.previousFrameTime > start, let frame = model.latestFrame,
              model.challenge == marker, model.session?.id == session.id,
              try await ProbeModel.recognizeChallenge(frame,expected:marker) else {
            throw GlideError("未识别本次测试画面，没有执行输入。请全屏打开再试。")
        }
        try Task.checkCancellation()
        let w = frame.image.width, h = frame.image.height, orientation = frame.metadata.orientation
        func valid() -> Bool {
            guard (!unicode || enabled), !Task.isCancelled, phase == .active, model.canArmControlDemo, model.liveFrameSignal == nil,
                  model.session?.id == session.id, model.challenge == marker, let current = model.latestFrame,
                  current.metadata.generation == frame.metadata.generation,
                  current.matchesSkydiveDisplay(width:w,height:h,orientation:orientation),
                  (0...1.5).contains(-current.metadata.receivedAt.timeIntervalSinceNow),
                  field === target.field, field.window?.isKeyWindow == true,
                  field.window?.windowScene?.activationState == .foregroundActive else { return false }
            return field.isFirstResponder
        }
        guard phase == .active, field.becomeFirstResponder() else { throw DuoText.Problem.changed }
        try await Task.sleep(for:.milliseconds(450))
        let expected = unicode ? DuoText.sample : DuoText.searchSample
        detail = unicode ? "正在核对粘贴文字…" : "正在逐键输入搜索词…"
        let plan = try DuoText.plan(["type":"computer.text","text":expected],
                                    pasteEnabled:enabled,available:ClipboardPaste.available)
        guard plan == (unicode ? .paste(expected) : .keyboard(expected)), valid(), field.text == "" else {
            throw DuoText.Problem.changed
        }
        // Both paths use exactly the live sender. Never type into another
        // field, never fill the test box programmatically to report success.
        try await DuoPairedText.deliver(plan,session:session,valid:valid)
        for _ in 0..<45 where field.text != expected {
            guard valid() else { throw DuoText.Problem.changed }
            try await Task.sleep(for:.milliseconds(40))
        }
        try await Task.sleep(for:.milliseconds(170))
        guard valid() else { throw DuoText.Problem.changed }
        switch DuoText.check(field.text,expected:expected) {
        case .exact: break
        case .loneV:
            throw GlideError(unicode ? "仅收到 V，未粘贴，已停止。没有重试或按回车。" : "搜索词仅收到 V，直接键入未通过。")
        case .missing:
            throw GlideError(unicode ? "输入框为空，请检查是否有粘贴权限提示。未按回车。" : "未收到搜索词，请检查本机键盘连接。")
        case .other:
            throw GlideError(unicode ? "文字与样例不一致，未按回车。" : "搜索词不完整，请检查键盘布局。")
        }
        if !unicode {
            passed = true
            detail = "普通搜索词输入正确，未使用剪贴板。"
            return
        }
        let matched = Date()
        detail = "样例一致，正在测试本页回车…"
        for _ in 0..<50 where model.previousFrameTime <= matched {
            try await Task.sleep(for:.milliseconds(50))
        }
        try Task.checkCancellation()
        guard valid(), model.previousFrameTime > matched, field.text == DuoText.sample else {
            throw DuoText.Problem.changed
        }
        target.expectingReturn = true
        defer { target.expectingReturn = false }
        try await DuoPairedText.deliver(.submit,session:session,valid:{ valid() && field.text == DuoText.sample })
        for _ in 0..<30 where !target.received {
            guard valid() else { throw DuoText.Problem.changed }
            try await Task.sleep(for:.milliseconds(50))
        }
        guard target.received, field.text == DuoText.sample else {
            throw GlideError("中文输入正常，测试框未收到回车。")
        }
        passed = true
        detail = "中文和表情一致，已收到本机回车。未发送真实消息。"
    }
}
