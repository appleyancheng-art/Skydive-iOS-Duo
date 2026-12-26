import CellUse
import CellUseRuntime
import DeviceHubClient
import DeviceHubCore
import DeviceHubMedia
import PhoneProbeCore
import SwiftUI
import UIKit

// These two lists contain only labels. Inspect actual UIKit offsets after
// one explicitly requested gesture, never infer success from a send receipt.
@MainActor private final class ScrollProbe {
    weak var list: UIScrollView?

    func stable(_ expected: ProbeTargetGeometry) -> Bool {
        guard let current = geometry(), current.screen == expected.screen else { return false }
        let a = expected.target, b = current.target
        // UIScrollView changes its bounds origin with every drag. Allow
        // subpixel roundoff in UIKit's conversion to screen coordinates.
        return abs(a.midX-b.midX) < 0.5 && abs(a.midY-b.midY) < 0.5 &&
               abs(a.width-b.width) < 0.5 && abs(a.height-b.height) < 0.5
    }

    func geometry() -> ProbeTargetGeometry? {
        guard let list, let window = list.window, window.isKeyWindow,
              let scene = window.windowScene, scene.activationState == .foregroundActive,
              !list.isHidden, list.alpha > 0.9, list.bounds.height > 68 else { return nil }
        let screen = scene.screen.coordinateSpace
        let target = list.convert(list.bounds, to:screen)
        let visible = window.convert(window.bounds, to:screen)
        guard abs(visible.width - screen.bounds.width) < 1,
              abs(visible.height - screen.bounds.height) < 1 else { return nil }
        for ratio in [0.18,0.5,0.82] {
            let point = CGPoint(x:list.bounds.midX,y:list.bounds.minY+ratio*list.bounds.height)
            guard let hit = window.hitTest(list.convert(point,to:window),with:nil),
                  hit === list || hit.isDescendant(of:list) else { return nil }
        }
        let result = ProbeTargetGeometry(target:target,screen:screen.bounds,visibleArea:visible,hitTestMatches:true)
        return result.status == .valid ? result : nil
    }
}

private struct SampleColumn: UIViewRepresentable {
    let probe: ScrollProbe
    let left: Bool

    func makeUIView(context: Context) -> UIScrollView {
        let list = UIScrollView()
        list.contentInsetAdjustmentBehavior = .never
        list.bounces = false
        list.showsHorizontalScrollIndicator = false
        list.backgroundColor = .secondarySystemBackground
        list.layer.cornerRadius = 16
        let rows = UIStackView()
        rows.axis = .vertical
        rows.translatesAutoresizingMaskIntoConstraints = false
        for index in 1...40 {
            let row = UILabel()
            row.text = (left ? "左  " : "右  ") + String(format:"%02d",index)
            row.textAlignment = .center
            row.font = .monospacedDigitSystemFont(ofSize:18,weight:.medium)
            row.backgroundColor = index.isMultiple(of:2) ? .clear : (left ? UIColor.systemBlue : .systemTeal).withAlphaComponent(0.10)
            row.heightAnchor.constraint(equalToConstant:46).isActive = true
            rows.addArrangedSubview(row)
        }
        list.addSubview(rows)
        NSLayoutConstraint.activate([
            rows.leadingAnchor.constraint(equalTo:list.contentLayoutGuide.leadingAnchor),
            rows.trailingAnchor.constraint(equalTo:list.contentLayoutGuide.trailingAnchor),
            rows.topAnchor.constraint(equalTo:list.contentLayoutGuide.topAnchor),
            rows.bottomAnchor.constraint(equalTo:list.contentLayoutGuide.bottomAnchor),
            rows.widthAnchor.constraint(equalTo:list.frameLayoutGuide.widthAnchor)
        ])
        probe.list = list
        return list
    }

    func updateUIView(_ list: UIScrollView, context: Context) { probe.list = list }
}

struct DuoScrollCheck: View {
    let model: ProbeModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State private var left = ScrollProbe()
    @State private var right = ScrollProbe()
    @State private var job: Task<Void,Never>?
    @State private var detail = "每次只滑动一栏。测试时请勿触摸屏幕。"
    @State private var success: Bool?

    var body: some View {
        GeometryReader { geo in
            let compact = geo.size.height < 450
            VStack(spacing:compact ? 6 : 14) {
                HStack {
                    Text("分区滚动测试").font(.headline)
                    Spacer()
                    Button("关闭") { dismiss() }.disabled(job != nil)
                }
                Text(verbatim:model.challenge).font(.system(size:compact ? 21 : 28,weight:.semibold,design:.monospaced))
                    .lineLimit(1).minimumScaleFactor(0.55).accessibilityLabel("本机画面校验码")
                HStack(spacing:12) {
                    SampleColumn(probe:left,left:true).frame(width:geo.size.width*0.32)
                    SampleColumn(probe:right,left:false)
                }.frame(maxHeight:.infinity)
                Text(detail).font(.subheadline).multilineTextAlignment(.center)
                    .foregroundStyle(success == true ? Color.green : Color.primary)
                    .frame(minHeight:compact ? 22 : 46)
                HStack(spacing:16) {
                    Button("测试左栏") { start(testLeft:true) }
                    Button("测试右栏") { start(testLeft:false) }
                }.buttonStyle(.borderedProminent).disabled(job != nil)
                Text("仅在本机验证画面和滚动，不启动语音或共享。")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
            }
            .padding(.horizontal,18).padding(.vertical,compact ? 4 : 16)
            .frame(width:geo.size.width,height:geo.size.height)
        }
        .background(Color(uiColor:.systemBackground))
        .interactiveDismissDisabled(job != nil)
        .onChange(of:phase) { _, next in if next != .active { job?.cancel() } }
        .onDisappear { job?.cancel() }
    }

    private func start(testLeft: Bool) {
        guard job == nil, phase == .active, model.liveFrameSignal == nil, !model.testing else { return }
        success = nil
        detail = "正在验证本机画面，请保持手机静止。"
        job = Task {
            defer { job = nil }
            do {
                try await model.restorePhone()
                try Task.checkCancellation()
                try await run(testLeft:testLeft)
            } catch is CancellationError {
                detail = "测试已停止。"
            } catch let error as GlideError {
                detail = error.message
            } catch PhoneInputDelivery.Failure.contextChanged {
                detail = "测试画面已变化，滑动已取消。"
            } catch {
                detail = "测试未完成，请检查本机控制连接和配对。"
            }
            if model.liveFrameSignal == nil && !model.closing && (model.hasSession || model.connecting) {
                await model.stop()
            }
        }
    }

    private func run(testLeft: Bool) async throws {
        let selected = testLeft ? left : right
        let other = testLeft ? right : left
        let side = testLeft ? "左栏" : "右栏"
        let blocked = GlideError("无法确认两个列表的位置，请全屏打开后重试。")
        guard let session = model.session, let list = selected.list, let peer = other.list,
              let layout = selected.geometry(), let second = other.geometry(),
              let center = layout.normalizedCenter, let neighbor = second.normalizedCenter,
              (testLeft ? center.x < 0.45 && neighbor.x > 0.55 : center.x > 0.55 && neighbor.x < 0.45),
              !list.isDragging, !peer.isDragging, !list.isDecelerating, !peer.isDecelerating else { throw blocked }
        // Preserve the other pane's position between left and right tests.
        let available = list.contentSize.height-list.bounds.height-list.contentOffset.y
        if available < layout.screen.height*0.3 { list.setContentOffset(.zero,animated:false) }
        let before = list.contentOffset.y, peerBefore = peer.contentOffset.y
        let marker = model.challenge
        let start = Date()
        let initial = model.receivedFrameCount
        for _ in 0..<75 {
            if model.receivedFrameCount >= initial+2, model.previousFrameTime > start { break }
            try await Task.sleep(for:.milliseconds(80))
        }
        guard model.readyToStream, model.previousFrameTime > start, let frame = model.latestFrame,
              model.challenge == marker, model.session?.id == session.id,
              try await ProbeModel.recognizeChallenge(frame,expected:marker) else {
            throw GlideError("未识别本次测试画面，没有发送滑动。")
        }
        try Task.checkCancellation()
        let w = frame.image.width, h = frame.image.height, orientation = frame.metadata.orientation
        guard abs(Double(w)/Double(h)-layout.screen.width/layout.screen.height) < 0.025,
              list.contentOffset.y == before, peer.contentOffset.y == peerBefore,
              !list.isTracking, !peer.isTracking, list.contentSize.height > list.bounds.height+40 else { throw blocked }
        let scale = layout.target.height/layout.screen.height
        guard scale >= 0.14 else { throw blocked }
        var cursor = GlideCursor(width:720,height:2*Int((360.0*Double(h)/Double(w)).rounded()))
        _ = try cursor.decode(["type":"computer.move","x":Double(cursor.width)*center.x,"y":Double(cursor.height)*center.y])
        guard let action = try cursor.decode(["type":"computer.scroll","dy":scale >= 0.42 ? -8 : -2]),
              case let .swipe(x,y,u,v,_) = action,
              abs(x-center.x)<0.001, abs(u-center.x)<0.001,
              max(abs(y-center.y),abs(v-center.y)) < scale*0.32 else { throw blocked }
        func valid() -> Bool {
            guard phase == .active, model.canArmControlDemo, model.liveFrameSignal == nil,
                  model.session?.id == session.id, model.challenge == marker, let current = model.latestFrame,
                  current.metadata.generation == frame.metadata.generation,
                  current.matchesSkydiveDisplay(width:w,height:h,orientation:orientation),
                  (0...1.5).contains(-current.metadata.receivedAt.timeIntervalSinceNow) else { return false }
            return selected.stable(layout) && other.stable(second)
        }
        guard valid(), (0...1.5).contains(-frame.metadata.receivedAt.timeIntervalSinceNow) else { throw blocked }
        try await PhoneInputDelivery.deliver(action,settleVertical:true,contextIsValid:valid,send:{ event in
            try await session.command(CellUseRuntime.nativeCommand(event,width:w,height:h,orientation:orientation))
        })
        try await Task.sleep(for:.milliseconds(480))
        guard valid() else { throw blocked }
        let movement = list.contentOffset.y-before, unrelated = abs(peer.contentOffset.y-peerBefore)
        success = movement >= 8 && unrelated < 1
        if success == true {
            detail = "\(side)移动了 \(Int(movement.rounded())) 点，另一栏未动。"
        } else if unrelated >= 1 {
            detail = "另一栏也发生了移动。请勿触摸屏幕，重新测试。"
        } else {
            detail = "未检测到\(side)滚动，请检查本机点按。"
        }
    }
}
