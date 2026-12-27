import SwiftUI
import CellUseRuntime
import SafariServices
import UniformTypeIdentifiers

private struct ApprovalPage: Identifiable {
    let url: URL
    let id = UUID()
}

private struct ApprovalBrowser: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        SFSafariViewController(url:url)
    }
    func updateUIViewController(_ controller:SFSafariViewController,context:Context) {}
}

struct GlideHome: View {
    @State private var model = ProbeModel()
    @State private var account = GlideAccount()
    @State private var live = GlideLive()
    @AppStorage("glide.connectedOnce") private var returning = false
    @State private var reconnect: Task<Void,Never>?
    private var canStart: Bool { returning || model.phoneReady }
    @State private var login: Task<Void,Never>?
    @State private var settings = false
    @State private var setup = false
    @State private var authorize = false
    @State private var page: ApprovalPage?
    @State private var usingCode = false
    @State private var copied = false
    @AppStorage("skydive.shareConsent.v2") private var shareConsent = false
    @State private var share = false
    @State private var problem = ""
    @State private var showReply = false
    @State private var inbox = ReplyInbox.shared
    @Environment(\.scenePhase) private var phase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var textSize
    @ScaledMetric private var orbSize = 164.0
    private let ink = Color(red:0.09,green:0.16,blue:0.26)
    private let blue = Color(red:0.14,green:0.35,blue:0.88)
    private var title: String {
        if reconnect != nil { return "正在准备…" }
        if live.connected {
            if let issue = live.issue { return issue.title }
            if live.paused { return "已暂停" }
            if live.quietInput { return "未检测到声音" }
            if let note = live.note {
                switch note.kind {
                case .reply: return "回复"
                case .done: return "完成"
                case .help: return "需要帮助"
                case .progress: return "正在处理"
                }
            }
            return live.audioReady ? "正在聆听" : "正在连接…"
        }
        if live.active { return "正在连接…" }
        if account.busy { return account.code.isEmpty ? "正在连接…" : "在 OpenAI 上批准" }
        if !account.signedIn { return "与你的 iPhone 对话" }
        return canStart ? "准备好开始了吗？" : "连接这台 iPhone"
    }
    private var subtitle: String {
        if reconnect != nil { return "Skydive 连接时请保持 iPhone 竖直。" }
        if let issue = live.issue { return issue.hint }
        if live.active { return live.quietInput || live.paused ? live.message : live.note?.text ?? live.message }
        if account.busy {
            if account.code.isEmpty { return "请完成 OpenAI 登录。" }
            return copied ? "将验证码粘贴到 OpenAI 页面并批准，点「完成」返回。" : "一键复制验证码并打开 OpenAI。"
        }
        if !account.signedIn { return "用语音在应用间导航。" }
        return canStart ? "开始会话会将你的屏幕和麦克风共享给 OpenAI。" : "设置屏幕共享和触摸控制。"
    }
    private var actionTitle: String {
        if reconnect != nil { return "取消" }
        if live.active { return "停止会话" }
        if account.busy { return "取消登录" }
        if !account.signedIn { return "连接 ChatGPT" }
        return canStart ? "开始会话" : "设置手机控制"
    }

    private func handleShortcut() {
        guard phase == .active, SkydiveLaunch.shared.consume() else { return }
        guard !live.active, reconnect == nil, !account.busy, !setup, !authorize,
              !share, !inbox.presented, page == nil else { return }
        if settings {
            settings = false
            problem = "设置已关闭，准备好后点「开始会话」。"
            return
        }
        account.restoreIfNeeded()
        beginSharing()
    }

    private func beginSharing() {
        if !account.signedIn { usingCode = false; authorize = true }
        else if !canStart { setup = true }
        else if shareConsent { startSession() }
        else { share = true }
    }

    private func startSession() {
        guard reconnect == nil, !live.active, account.signedIn else { return }
        problem = ""
        let tap = ProcessInfo.processInfo.systemUptime
        reconnect = Task { @MainActor in
            defer { reconnect = nil }
            do {
                guard !Task.isCancelled else { return }
                let meter = Task { await account.usage() }
                do { try await model.restorePhone() }
                catch { meter.cancel(); throw error }
                guard !Task.isCancelled, phase == .active, !model.backgrounded, account.signedIn else {
                    meter.cancel()
                    if !model.closing { await model.stop() }
                    return
                }
                live.start(model,account,meter:meter,tappedAt:tap)
            } catch {
                guard !Task.isCancelled else { return }
                switch error as? GlideReconnectError {
                case .pairing, .choose: setup = true
                case .tunnel: problem = "Skydive 无法确认外部回环 VPN。请先开启小火箭/LocalDevVPN（10.7.0.1），再重试。"
                case .network: problem = "请检查 Wi-Fi 和 Skydive 的本地网络权限，然后重试。"
                case .geometry: problem = "屏幕方向或尺寸尚未稳定，请保持当前屏幕亮起并重试。"
                case .blackScreen: problem = "捕获到全黑画面。请解锁目标屏幕，回到 Skydive 后重试。"
                case .busy: problem = "手机控制正忙，请稍后重试。"
                default:
                    switch model.lastFailure {
                    case .needsPairing, .corruptPairingRecord, .peerAuthenticationFailed:
                        problem = "Skydive 无法验证配对。请打开「设置」→「手机控制」重新配对。"
                    case .developerModeDisabled: problem = "请在「设置」→「隐私与安全性」中开启开发者模式。"
                    case .deviceLocked: problem = "请解锁这台 iPhone 后重试。"
                    default: problem = "Skydive 无法连接到这台 iPhone。请检查 Wi-Fi，点「开始」重试。"
                    }
                }
            }
        }
    }

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 690 || textSize >= .xxLarge
            let content = VStack(spacing:0) {
                HStack(spacing:7) { Image("SkydiveMark").resizable().frame(width:23,height:23); Text("Skydive") }.font(.title2.bold()).padding(.top,compact ? 16 : 26)
                    .frame(maxWidth:.infinity)
                    .overlay(alignment:.topLeading) {
                        if account.signedIn {
                            Button { inbox.open() } label: {
                                Image(systemName:"bubble.left.and.text.bubble.right").font(.title3).padding(12)
                            }.accessibilityLabel("回复记录").padding(.top,14).disabled(reconnect != nil)
                        }
                    }
                    .overlay(alignment:.topTrailing) {
                        Button { settings = true } label: {
                            Image(systemName:"gearshape").font(.title3).padding(12)
                        }.accessibilityLabel("设置")
                        .padding(.top,14).disabled(live.active || account.busy || reconnect != nil)
                    }
                Spacer(minLength:compact ? 12 : 30)
                let d = min(orbSize,geo.size.width*0.46,geo.size.height*(compact ? 0.15 : 0.25))
                SkydiveBloom(size:d,listening:live.streaming,
                             visible:!setup && !settings && page == nil && !share && !authorize)
                    .scaleEffect(reduceMotion ? 1 : (live.streaming ? 1.055 : (live.active || reconnect != nil ? 0.96 : 1)))
                    .animation(reduceMotion ? nil : .spring(duration:0.45,bounce:0.19),value:live.streaming)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.22),value:live.active || reconnect != nil)
                Text(title).font(.system(size:30,weight:.bold)).tracking(-0.9).padding(.top,compact ? 16 : 40)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:title)
                Text(verbatim:subtitle)
                    .lineLimit(live.note == nil ? nil : 3)
                    .privacySensitive(live.note != nil)
                    .contentTransition(.opacity)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.2),value:subtitle)
                    .font(.body).lineSpacing(3).foregroundStyle(ink.opacity(0.73))
                    .frame(maxWidth:320).fixedSize(horizontal:false,vertical:true).padding(.top,12)
                if live.note != nil && !live.quietInput {
                    Button("阅读完整消息") {
                        if let saved = inbox.items.first, saved.note == live.note { inbox.open(saved.id) }
                        else { showReply = true }
                    }
                        .font(.subheadline.weight(.medium)).padding(.top,8)
                }
                if !account.code.isEmpty {
                    Text(account.code).font(.title2.monospaced().bold()).privacySensitive().padding(.vertical,14)
                    Button {
                        UIPasteboard.general.setItems([[UTType.utf8PlainText.identifier:account.code]],
                            options:[.localOnly:true,.expirationDate:Date().addingTimeInterval(120)])
                        copied = true
                        page = ApprovalPage(url:URL(string:"https://auth.openai.com/codex/device")!)
                    } label: {
                        Label("复制验证码并打开 OpenAI",systemImage:"doc.on.doc")
                    }.buttonStyle(.borderedProminent)
                } else if account.busy {
                    ProgressView().padding(.top,16)
                }
                if live.connected {
                    Button {
                        if live.paused { live.resumeFromButton(model) } else { live.pause() }
                    } label: {
                        Label(live.needsUnmute ? "取消静音并继续" : live.paused ? "继续" : "暂停",systemImage:live.paused ? "play.fill" : "pause.fill")
                            .font(.subheadline.weight(.semibold)).padding(.horizontal,20).frame(minHeight:46)
                            .background(.white.opacity(0.85),in:Capsule())
                    }.buttonStyle(.plain).padding(.top,22)
                }
                if !live.active && !account.busy && reconnect == nil {
                    if !problem.isEmpty { Text(problem).foregroundStyle(.red).padding(.top,16) }
                    else if !live.message.isEmpty && account.signedIn {
                        Text(live.message).font(.subheadline).foregroundStyle(.secondary).padding(.top,14)
                    }
                }
                Spacer(minLength:compact ? 16 : 40)
                Button {
                    if let reconnect { reconnect.cancel() }
                    else if live.active { live.stop() }
                    else if account.busy { login?.cancel() }
                    else { beginSharing() }
                } label: {
                    HStack(spacing:10) {
                        if live.active { Image(systemName:"stop.fill") }
                        else if reconnect == nil && !account.busy && account.signedIn && canStart {
                            Image(systemName:"waveform").font(.title3.weight(.semibold))
                        }
                        Text(actionTitle).font(.headline)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal,20).padding(.vertical,15)
                    .frame(maxWidth:.infinity,minHeight:60)
                    .background {
                        Capsule().fill(LinearGradient(colors:live.active
                            ? [Color(red:0.85,green:0.17,blue:0.23),Color(red:0.72,green:0.08,blue:0.17)]
                            : [Color(red:0.07,green:0.42,blue:0.92),blue,Color(red:0.18,green:0.23,blue:0.78)],
                            startPoint:.topLeading,endPoint:.bottomTrailing))
                            .overlay(Capsule().strokeBorder(.white.opacity(0.24),lineWidth:1))
                            .shadow(color:(live.active ? Color.red : blue).opacity(0.20),radius:14,y:7)
                    }
                    .contentShape(Capsule())
                }.buttonStyle(.plain).frame(maxWidth:380)
                    .animation(reduceMotion ? nil : .easeInOut(duration:0.24),value:live.active)
                if !account.busy && !account.signedIn {
                    Button("改用验证码登录") { usingCode = true; authorize = true }
                        .font(.subheadline).padding(.top,16)
                }
                if live.streaming {
                    Label("正在与 OpenAI 共享屏幕和麦克风",systemImage:"dot.radiowaves.left.and.right")
                        .font(.footnote).foregroundStyle(ink.opacity(0.75)).padding(.top,18)
                } else if !live.active && account.signedIn && canStart && reconnect == nil {
                    Text("可随时暂停或停止").font(.footnote).foregroundStyle(ink.opacity(0.67))
                        .padding(.top,18)
                }
                Color.clear.frame(height:compact ? 12 : 30).accessibilityHidden(true)
            }.padding(.horizontal,24)
            if textSize.isAccessibilitySize {
                ScrollView { content.frame(minHeight:geo.size.height) }
                    .scrollBounceBehavior(.basedOnSize)
            } else {
                content.frame(maxWidth:.infinity,maxHeight:.infinity)
            }
        }
        .multilineTextAlignment(.center).foregroundStyle(ink).tint(blue)
        .background(LinearGradient(colors:[Color(red:0.88,green:0.94,blue:1),Color(red:0.98,green:0.99,blue:1)],startPoint:.top,endPoint:.bottom).ignoresSafeArea())
        .preferredColorScheme(.light)
        .sensoryFeedback(.impact(weight:.light,intensity:0.75),trigger:live.connected) { was, now in !was && now }
        .sensoryFeedback(.impact(weight:.medium,intensity:0.85),trigger:live.connected) { was, now in was && !now }
        .onChange(of:live.note) { _, note in if note == nil { showReply = false } }
        .onChange(of:account.signedIn) { _, signedIn in
            if !signedIn { inbox.presented = false; inbox.clear() }
        }
        .sheet(isPresented:$inbox.presented) { ReplyHistory(live:live,inbox:inbox) }
        .sheet(isPresented:$showReply) {
            NavigationStack {
                ScrollView {
                    Text(verbatim:live.note?.text ?? "").privacySensitive()
                        .frame(maxWidth:.infinity,alignment:.leading).padding()
                }.navigationTitle("Skydive").navigationBarTitleDisplayMode(.inline)
                    .toolbar { Button("完成") { showReply = false } }
                    .safeAreaInset(edge:.bottom) {
                        Button("停止会话",role:.destructive) { live.stop() }.padding()
                    }
            }.presentationDetents([.medium,.large])
        }
        .sheet(isPresented:$settings) {
            SkydiveSettings(model:model,account:account,diagnostics:live.diagnostics)
                .onDisappear { if !account.signedIn { problem = "" } }
        }
        .sheet(isPresented:$setup) {
            NavigationStack {
                PhoneSetup(model:model)
            }
        }
        .onChange(of:account.browserURL) { _, url in
            page = url.map { ApprovalPage(url:$0) }
        }
        .onChange(of:account.busy) { _, busy in
            if !busy { page = nil }
        }
        .sheet(item:$page,onDismiss:{
            if account.browserURL != nil { login?.cancel() }
        }) { browser in
            ApprovalBrowser(url:browser.url).ignoresSafeArea()
        }
        .alert("连接 ChatGPT？",isPresented:$authorize) {
            Button("继续") {
                problem = ""
                login = Task {
                    copied = false
                    do {
                        if usingCode { try await account.login() }
                        else { try await account.browserLogin() }
                    }
                    catch { if !Task.isCancelled { problem = error.localizedDescription } }
                }
            }
            Button("取消",role:.cancel) {}
        } message: {
            Text("在 OpenAI 页面登录，你可能会看到 Codex 访问提示。本客户端为非官方应用，登录信息保存在本机钥匙串中，退出登录后删除。登录期间屏幕和麦克风保持关闭。")
        }
        .alert("共享屏幕和麦克风？",isPresented:$share) {
            Button("开始聆听") { shareConsent = true; startSession() }
            Button("取消",role:.cancel) {}
        } message: {
            Text("点「开始」或运行「启动 Skydive」快捷指令后，你的屏幕和麦克风（包括可见通知）将实时传给 OpenAI。回到本应用后共享仍会继续，直到你点「暂停」或「停止」。")
        }
        .onChange(of:SkydiveLaunch.shared.pending,initial:true) { _,_ in handleShortcut() }
        .onChange(of:phase) { _, phase in
            if phase == .background { reconnect?.cancel(); live.background(true) }
            if phase == .active { account.restoreIfNeeded(); live.background(false) }
            model.sceneChanged(isBackground:phase == .background, streamingAudio:live.streaming)
            if phase == .active { handleShortcut() }
        }
    }
}

private struct SkydiveSettings: View {
    let model: ProbeModel
    let account: GlideAccount
    let diagnostics: GlideDiagnostics
    @Environment(\.dismiss) private var dismiss
    @AppStorage("skydive.shareConsent.v2") private var consent = false
    @AppStorage("launch.disabled") private var launchDisabled = false
    @AppStorage("launch.alarmRoutine") private var alarmRoutine = false
    @AppStorage(AppSwitcherGesture.preference) private var switcherEnabled = false
    @State private var checkingPhone = false
    @State private var tapTest = false
    @State private var scrollTest = false
    @State private var textTest = false
    @AppStorage(DuoText.clipboardSetting) private var textEnabled = false
    @AppStorage(DuoText.sendSetting) private var sendingEnabled = false
    @State private var screenCheck = ""
    @State private var confirmSignOut = false

    private func runPhoneCheck() async {
        defer { checkingPhone = false }
        screenCheck = "正在检查屏幕捕获…"
        do {
            try await model.restorePhone()
            try Task.checkCancellation()
            guard let frame = model.latestFrame, frame.skydiveDisplayReady else { throw GlideReconnectError.geometry }
            guard frame.skydiveHasContent else { throw GlideReconnectError.blackScreen }
            let direction = frame.image.width > frame.image.height ? "横向" : "竖向"
            screenCheck = "屏幕捕获正常 · \(direction) · \(frame.image.width) × \(frame.image.height)"
        } catch GlideReconnectError.blackScreen {
            screenCheck = "捕获到全黑画面。请保持目标屏幕亮起，返回 Skydive 后重试。"
        } catch GlideReconnectError.geometry {
            screenCheck = "屏幕方向或尺寸尚未稳定，请稍后重试。"
        } catch {
            screenCheck = "无法连接，请检查「手机控制」后重试。"
        }
        if !model.closing && (model.hasSession || model.connecting) { await model.stop() }
    }
    @State private var logoutError = false
    @State private var destination: Destination?
    private enum Destination: String, Identifiable {
        case phone, usage
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { destination = .phone } label: {
                        Label("手机控制",systemImage:"iphone")
                    }
                    NavigationLink {
                        Form {
                            Section("设置操作按钮") {
                                Text("1. 打开 iPhone「设置」，选择「操作按钮」。")
                                Text("2. 滑动到「快捷指令」，点「选取快捷指令」。")
                                Text("3. 搜索「启动 Skydive」并选择它。")
                            }
                            Section {
                                Text("长按操作按钮打开 Skydive；如有提示，请解锁 iPhone。")
                                Text("设置完成后，此操作会开始与 OpenAI 共享屏幕和麦克风；你的共享确认设置仍然有效。")
                            }
                        }.navigationTitle("操作按钮")
                    } label: {
                        Label("操作按钮",systemImage:"button.vertical.left.press")
                    }
                    NavigationLink { MicrophoneCheck() } label: {
                        Label("测试麦克风",systemImage:"mic")
                    }
                    Button { destination = .usage } label: {
                        Label("用量与历史记录",systemImage:"chart.bar")
                    }
                }
                Section {
                    Toggle("直接打开应用",isOn:Binding(get:{ !launchDisabled },set:{ launchDisabled = !$0 }))
                    if !launchDisabled { Toggle("使用我的闹钟快捷指令",isOn:$alarmRoutine) }
                } footer: {
                    if alarmRoutine && !launchDisabled {
                        Text("说「运行我的闹钟快捷指令」即可在每个会话中运行一次已保存的 Skydive Alarms 快捷指令。仅在你信任其操作时启用。")
                    } else if !launchDisabled {
                        Text("时钟、Spotify 和地图可无需搜索直接打开。可选的闹钟流程需要一个名为 Skydive Alarms 的可信快捷指令。")
                    }
                }
                Section {
                    Toggle("多任务后台（实验）",isOn:$switcherEnabled)
                } footer: {
                    Text("开启后，在语音会话中说「打开后台」可尝试从底部上滑并停顿。最近使用的应用预览可能随屏幕共享给 OpenAI。系统可能不接受这个手势。")
                }
                Section {
                    Toggle("中文与长文本输入",isOn:$textEnabled)
                    Toggle("允许确认后发送消息",isOn:$sendingEnabled)
                } header: {
                    Text("文字与消息")
                } footer: {
                    Text("短英文和数字直接键入。开启中文与长文本输入后，粘贴会覆盖剪贴板，内容可能同步至其他设备。请勿输入密码或验证码。开启发送后，助手会先请你核对收件人和草稿，再听取口头确认。识别可能出错，请在场监督。")
                }
                ReplyPreferences()
                Section {
                    Button { checkingPhone = true } label: {
                        HStack {
                            Label("测试手机控制",systemImage:"checkmark.circle")
                            Spacer()
                            if checkingPhone { ProgressView() }
                        }
                    }
                    Button { tapTest = true } label: {
                        Label("测试本机点按",systemImage:"hand.tap")
                    }
                    Button { scrollTest = true } label: {
                        Label("测试分区滚动",systemImage:"rectangle.split.2x1")
                    }
                    Button { textTest = true } label: {
                        Label("测试文字输入与发送",systemImage:"keyboard")
                    }
                    if !screenCheck.isEmpty {
                        Label(screenCheck,systemImage:"iphone").font(.subheadline)
                    }
                } footer: {
                    Text("点按、滚动和文字测试仅在本应用内进行，不向联系人发消息。以上测试都不会启动 ChatGPT 会话。")
                }
                if account.signedIn {
                    if consent {
                        Section {
                            Button("下次共享前先询问") { consent = false }
                        } footer: {
                            Text("开始会话后会与 OpenAI 共享屏幕和麦克风，直到你暂停或停止。")
                        }
                    }
                    Section {
                        Button("退出登录",role:.destructive) { confirmSignOut = true }
                    }
                }
                Section {
                    let version = Bundle.main.object(forInfoDictionaryKey:"CFBundleShortVersionString") as? String ?? "—"
                    let build = Bundle.main.object(forInfoDictionaryKey:"CFBundleVersion") as? String ?? "—"
                    LabeledContent("Skydive",value:"\(version)（构建 \(build)）")
                    VStack(alignment: .leading, spacing: 5) {
                        Text("iPhone Duo 修复版").font(.headline)
                        Text(verbatim: "by @做智能的姚老师").font(.subheadline).foregroundStyle(.secondary)
                    }.padding(.vertical, 3)
                    NavigationLink("开源致谢") {
                        Form {
                            Section("本版作者") {
                                Text(verbatim: "@做智能的姚老师")
                                Text("iPhone Duo 内屏黑屏修复、画面检测与触控坐标适配")
                            }
                            Section("原项目与汉化") {
                                Text("cell-use · Raynan Wuyep 及贡献者")
                                Text("Skydive iOS · JuanQuenga/skydive-ios")
                                Text("中文汉化 · wznyun/skydive-ios")
                                Text("屏幕适配参考 · programmerguys/kairos-ios 更新记录")
                            }
                            Section("许可") {
                                Text("原项目采用 Apache License 2.0。第三方组件保留各自的版权及许可。")
                            }
                        }.navigationTitle("开源致谢")
                    }
                } footer: {
                    Text("非官方客户端，仅供个人使用。")
                }
            }
            .disabled(checkingPhone)
            .interactiveDismissDisabled(checkingPhone)
            .fullScreenCover(isPresented:$tapTest) {
                DuoTapCheck(model:model)
            }
            .fullScreenCover(isPresented:$scrollTest) {
                DuoScrollCheck(model:model)
            }
            .fullScreenCover(isPresented:$textTest) {
                DuoTextCheck(model:model)
            }
            .task(id:checkingPhone) { if checkingPhone { await runPhoneCheck() } }
            .navigationTitle("设置")
            .toolbar { Button("完成") { dismiss() }.disabled(checkingPhone) }
            .sheet(item:$destination) { item in
                switch item {
                case .phone: NavigationStack { PhoneSetup(model:model) }
                case .usage: RunDetails(diagnostics:diagnostics,account:account)
                }
            }
            .confirmationDialog("退出 Skydive 登录？",isPresented:$confirmSignOut,titleVisibility:.visible) {
                Button("退出登录",role:.destructive) {
                    do { try account.logout(); consent = false; textEnabled = false; sendingEnabled = false; dismiss() }
                    catch { logoutError = true }
                }
            }
            .alert("无法退出登录",isPresented:$logoutError) {
                Button("OK",role:.cancel) {}
            } message: { Text("请解锁 iPhone 后重试。") }
        }
        .multilineTextAlignment(.leading)
    }
}

// A single, explicit local tap. The live session and its audio path are never started here.
private struct DuoTapCheck: View {
    let model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var target = ProbeTargetControl()
    @State private var running = false
    @State private var passed = false
    @State private var detail = "仅在当前页面点按一次，不会启动语音或共享。"
    @State private var check: Task<Void,Never>?

    private func run() async {
        defer { running = false }
        do {
            try await model.restorePhone()
            try Task.checkCancellation()
            let initial = model.receivedFrameCount
            let start = Date()
            for _ in 0..<75 {
                if model.receivedFrameCount >= initial + 2,
                   let frame = model.latestFrame, frame.metadata.receivedAt > start { break }
                try await Task.sleep(for:.milliseconds(80))
            }
            guard phase == .active, model.receivedFrameCount >= initial + 2, model.readyToStream,
                  let frame = model.latestFrame else { throw GlideReconnectError.unavailable }
            let responseTime = Int(Date().timeIntervalSince(start)*1000)
            let size = "\(frame.image.width) × \(frame.image.height)"
            detail = "正在验证画面和点按，请不要触摸屏幕。"
            model.runSelfTap(target:target)
            for _ in 0..<140 where model.testing && !model.evidence.targetActivated {
                try await Task.sleep(for:.milliseconds(70))
            }
            try Task.checkCancellation()
            passed = model.evidence.targetActivated && model.evidence.commandSubmitted
            let result: String
            if passed {
                result = "测试目标已收到点按。此结果仅适用于本应用。"
            } else if model.lastSelfTapBlocker != nil {
                result = model.message
            } else if model.evidence.commandSubmitted {
                result = model.hasSession ? "已提交点按，目标没有收到。" : "点按时连接已断开，请检查本机控制通道。"
            } else {
                result = "未能验证测试画面，没有发送点按。"
            }
            detail = "\(result)\n\(size) · 两帧耗时 \(responseTime) 毫秒"
        } catch GlideReconnectError.blackScreen {
            detail = "捕获到全黑画面，请保持屏幕亮起。"
        } catch {
            detail = "未能连续收到新画面。请检查回环和配对后重试。"
        }
        if !model.closing && (model.hasSession || model.connecting) { await model.stop() }
    }

    var body: some View {
        VStack(spacing:16) {
            Text("本机点按测试").font(.title2.bold())
            Text(verbatim:model.challenge)
                .font(.system(size:30,weight:.semibold,design:.monospaced))
                .minimumScaleFactor(0.55).lineLimit(1)
            Spacer()
            ProbeTargetButton(control:target,activated:passed) {
                if running { model.testTargetActivated() }
            }.frame(maxWidth:238).frame(height:74)
            Spacer()
            Text(detail).multilineTextAlignment(.center).font(.subheadline)
                .foregroundStyle(passed ? Color.green : Color.secondary)
                .frame(minHeight:66)
            HStack(spacing:22) {
                Button("关闭") { dismiss() }.disabled(running)
                Button(running ? "正在测试…" : "开始本机测试") {
                    guard !running else { return }
                    passed=false
                    running=true
                    detail="正在连接，请保持屏幕亮起，不要触碰测试目标。"
                    check=Task { await run() }
                }.buttonStyle(.borderedProminent).disabled(running)
            }
        }
        .padding(24)
        .frame(maxWidth:.infinity,maxHeight:.infinity)
        .background(Color(uiColor:.systemBackground))
        .interactiveDismissDisabled(running)
        .onChange(of:phase) { _, value in
            if value != .active && running { check?.cancel() }
        }
        .onDisappear { check?.cancel() }
    }
}

private struct RunDetails: View {
    let diagnostics: GlideDiagnostics
    let account: GlideAccount
    @State private var usage: AccountUsage?
    @State private var loading = true
    @State private var measuring = true
    @State private var history: [GlideReport] = []
    @State private var selected = 0
    @State private var confirmDelete = false

    private func label(_ index: Int) -> String {
        let stamp = history[index].startedAt?.formatted(date:.abbreviated,time:.standard) ?? "更早的运行"
        return index == 0 ? "最新 · " + stamp : stamp
    }
    @Environment(\.dismiss) private var dismiss
    @State private var failed = false

    var body: some View {
        NavigationStack {
            List {
                if account.signedIn {
                    Section("账户用量") {
                        if let usage {
                            ForEach(usage.windows.indices,id:\.self) { i in
                                let window = usage.windows[i]
                                VStack(alignment:.leading,spacing:5) {
                                    LabeledContent(window.label,value:window.remaining + " 剩余")
                                    ProgressView(value:100-window.used_percent,total:100)
                                    Text("重置于 " + Date(timeIntervalSince1970:Double(window.reset_at)).formatted(date:.abbreviated,time:.shortened))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        } else if loading { ProgressView() }
                        else { Text("无法获取账户限额，下拉重试。") }
                    }
                }
                if history.indices.contains(selected) {
                    let run = history[selected]
                    Section("会话历史") {
                        Picker("运行",selection:$selected) {
                            ForEach(history.indices,id:\.self) { i in Text(label(i)).tag(i) }
                        }.pickerStyle(.navigationLink)
                        if let build = run.build { LabeledContent("构建版本",value:build) }
                        LabeledContent("已送达操作",value:String(run.accepted))
                        LabeledContent("已拒绝命令",value:String(run.declined))
                        let helps = run.actions.filter { $0.notice == .help }
                        if let last = helps.last {
                            let resumed = run.actions.contains { $0.atMs > last.atMs && $0.result == .accepted }
                            LabeledContent("已显示帮助",value:String(helps.count))
                            LabeledContent("最后一次帮助后的输入",value:resumed ? "是" : "无")
                        }
                        if let last = run.performance?.lastInputMs {
                            LabeledContent("最后一次输入后的时间",value:String(format:"%.1f s",Double(max(0,run.durationMs-last))/1000))
                        }
                        if let timeouts = run.performance?.navigationTimeouts {
                            LabeledContent("屏幕更新超时次数",value:String(timeouts))
                        }
                    }

                    Section {
                        LabeledContent("共享时长",value:"\(run.sharingMs/1000) 秒")
                        if let changes = run.usageChange, !changes.isEmpty {
                            ForEach(changes.indices,id:\.self) { i in
                                let change = changes[i]
                                let label = change.seconds == 604800 ? "每周" : "\(change.seconds/3600) 小时"
                                LabeledContent(label,value:change.points == 0 ? "无明显变化" : String(format:"已用 %.2f%%",change.points))
                            }
                        } else if measuring && selected == 0 { Text("正在检查账户变化…").foregroundStyle(.secondary) }
                        else { Text("暂无可对比的用量读数。").foregroundStyle(.secondary) }
                    } header: { Text("预估用量") }
                    footer: { Text("根据运行期间的账户变化估算。其他会话、四舍五入和延迟更新都会影响该估算。") }

                    if let perf = run.performance {
                        Section {
                            if let span = perf.inputSpanMs {
                                LabeledContent("首次到末次输入",value:String(format:"%.2f s",Double(span)/1000))
                            }
                            if let frames = perf.navigationFrames, frames > 0 {
                                LabeledContent("导航后屏幕更新",value:"\((perf.navigationDelayMs ?? 0)/frames) 毫秒（平均）")
                            }
                            if let packets = perf.audioPackets {
                                LabeledContent("已发送音频包",value:String(packets))
                                LabeledContent("已发送视频包",value:String(perf.videoPackets ?? 0))
                                if let signal = perf.signalDetected {
                                    LabeledContent("WebRTC 信号",value:signal ? "已检测到" : "无声")
                                }
                                if let signal = perf.microphoneSignal {
                                    LabeledContent("麦克风信号",value:signal ? "已检测到" : "无声")
                                }
                                if let count = perf.audioRestarts {
                                    LabeledContent("麦克风重试次数",value:String(count))
                                }
                            }
                            if let taps = perf.tapFrames, taps > 0 {
                                LabeledContent("点按后屏幕更新",value:"\((perf.tapDelayMs ?? 0)/taps) 毫秒（平均）")
                            }
                            if let moving = perf.movingFrames {
                                LabeledContent("被延迟的动态帧",value:String(moving))
                            }
                            if let hits = perf.settleLimitHits {
                                LabeledContent("达到 2 秒的滚动等待",value:String(hits))
                            }
                            LabeledContent("已拦截过期命令",value:String(run.actions.filter { $0.result == .oldView }.count))
                            LabeledContent("命令批次",value:String(perf.batches))
                            LabeledContent("等待帧",value:"\(perf.frameWaitMs) 毫秒")
                            LabeledContent("等待命令",value:String(format:"%.2f s",Double(perf.sleepMs)/1000))
                            LabeledContent("平均帧处理时间",value:"\(perf.renderMs/max(1,perf.rendered)) 毫秒")
                            LabeledContent("已跳过重复帧",value:String(perf.skipped))
                        } header: { Text("性能") }
                        footer: { Text("帧处理包括缩放和重复检查。输入计时不含启动和最后的语音回复。") }
                    }
                    Section("会话") {
                        LabeledContent("结束原因",value:run.end?.rawValue ?? "报告不完整")
                        if let code = run.serviceCode {
                            LabeledContent("服务错误",value:code)
                            if let matched = run.errorReferencesLastReply {
                                LabeledContent("错误与最后回复相关",value:matched ? "是" : "否")
                            }
                            if let ms = run.errorAfterReplyMs {
                                LabeledContent(ms < 0 ? "回复前出错" : "回复后出错",value:"\(abs(ms)) 毫秒")
                            }
                            if let ms = run.errorQueueMs { LabeledContent("错误已排队",value:"\(ms) 毫秒") }
                        }
                        LabeledContent("时长",value:"\(run.durationMs/1000) 秒")
                        if let ms = run.phoneSetupMs { LabeledContent("手机设置",value:"\(ms) 毫秒") }
                        if let ms = run.firstSoundMs { LabeledContent("开始到首个声音",value:"\(ms) 毫秒") }
                        if let ms = run.connectionMs { LabeledContent("实时连接",value:"\(ms) 毫秒") }
                        LabeledContent("音频中断次数",value:String(run.interruptions))
                        LabeledContent("每秒屏幕帧数",value:String(format:"%.1f",run.fps))
                        LabeledContent("平均帧龄",value:"\(run.meanFrameAgeMs) 毫秒")
                        LabeledContent("控制卡顿次数",value:String(run.stalls))
                    }
                    Section("时间线 · 最新在前") {
                        if run.omitted > 0 { Text("已省略 \(run.omitted) 个更早事件") }
                        ForEach(run.actions.indices.reversed(),id:\.self) { i in
                            let action = run.actions[i]
                            RunEventRow(action:action)
                        }
                    }
                    Section {
                        Button("删除历史记录",role:.destructive) { confirmDelete = true }
                            .confirmationDialog("删除全部本地会话报告？",isPresented:$confirmDelete,titleVisibility:.visible) {
                                Button("删除全部报告",role:.destructive) {
                                    do { try diagnostics.delete(); dismiss() } catch { failed = true }
                                }
                            }
                        if failed { Text("无法删除报告。") }
                    } footer: {
                        Text("最近 20 次运行保存在这台 iPhone 上。报告包含时间、操作类别和滚动的大致区域，绝不包含截图、音频、输入文本或回复。")
                    }
                } else {
                    Text("暂无报告。下一次实时会话会在此保存报告。")
                }
            }
            .navigationTitle("用量与历史记录")
            .task {
                history = diagnostics.history()
                usage = await account.usage()
                loading = false
                await diagnostics.waitForUsage()
                history = diagnostics.history()
                measuring = false
            }
            .refreshable { usage = await account.usage() }
            .toolbar { Button("完成") { dismiss() } }
        }
    }
}

private struct RunEventRow: View {
    let action: GlideReport.Action
    var body: some View {
        VStack(alignment:.leading,spacing:4) {
            HStack {
                Text(action.kind == .appSwitcher ? "多任务手势" : (action.notice?.rawValue.capitalized ?? action.kind.rawValue.capitalized))
                    .font(.subheadline.weight(.medium))
                if let scroll = action.scroll { Text(scroll.rawValue).font(.caption) }
                if let region = action.region { Text(region.label).font(.caption) }
                Spacer()
                Text(String(format:"%.2f s",Double(action.atMs)/1000)).monospacedDigit()
            }
            if action.notice == nil {
                Text("\(action.result.rawValue) · \(action.durationMs) 毫秒")
                if let link = action.link { Text(link.label) }
                if let pickup = action.pickupMs, let service = action.serviceMs {
                    Text("接收 \(pickup) 毫秒 · 应用服务 \(service) 毫秒")
                }
                if let ms = action.screenMs { Text("屏幕在 \(ms) 毫秒内更新") }
                if action.timedOut == true { Text("屏幕更新超时").foregroundStyle(.orange) }
                if let delay = action.queueMs, delay > 0 { Text("排队 \(delay) 毫秒") }
            }
        }.font(.caption).foregroundStyle(.secondary)
    }
}
