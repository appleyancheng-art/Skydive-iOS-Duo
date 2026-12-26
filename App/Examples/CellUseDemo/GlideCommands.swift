import Foundation
import CoreFoundation
import CellUse

// A move is a transient pointer hint, not a tap. Keep it separate from the
// general cursor, which can outlive a click or a drag. Use at most once.
private struct ScrollAnchor {
    let x: Double?
    let y: Double?
    let uptime: Double
}

// JSONSerialization represents both numbers and booleans using NSNumber.
private enum GestureValue {
    static func number(_ raw: Any?) throws -> Double {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite else { throw GlideError("请指定有效的滚动距离或位置。") }
        return value.doubleValue
    }

    static func pixel(_ raw: Any?, previous: Double?, limit: Int) throws -> Double? {
        guard let raw else { return previous }
        let value: Double
        if let axis = raw as? [String:Any] {
            if let absolute = axis["absolute"], axis["relative"] == nil {
                value = try number(absolute)
            } else if let delta = axis["relative"], axis["absolute"] == nil, let previous {
                value = try number(delta) + previous
            } else { throw GlideError("坐标不明确。") }
        } else {
            value = try number(raw)
        }
        guard value.isFinite, value >= 0, value < Double(limit) else { throw GlideError("坐标超出屏幕。") }
        return value
    }
}

private enum PaneScroll {
    // A scalar y alone is the legacy vertical amount. When a delta is
    // present, x and y are image pixels. Never interpret the amount as a row.
    static func action(_ command: [String:Any], anchor: ScrollAnchor?, width: Int, height: Int,
                       now: Double) throws -> PhoneAction {
        let invalid = GlideError("滚动位置或方向无效，请重新选择列表。")
        guard width > 0, height > 0,
              command["dx"] == nil || command["delta_x"] == nil,
              command["dy"] == nil || command["delta_y"] == nil else { throw invalid }
        let rawX = command["dx"] ?? command["delta_x"]
        let rawY = command["dy"] ?? command["delta_y"]
        let dx = try GestureValue.number(rawX ?? 0)
        let legacy = rawY == nil && dx == 0
        let dy = try GestureValue.number(legacy ? command["y"] : (rawY ?? 0))
        guard dx != 0 || dy != 0 else { throw invalid }
        let horizontal = abs(dx) > abs(dy)
        let yValue = legacy ? nil : command["y"]
        let fresh = anchor.flatMap { (0...3).contains(now - $0.uptime) ? $0 : nil }
        // Do not redirect an expired targeted action to the middle.
        if anchor != nil && fresh == nil && (horizontal ? yValue == nil : command["x"] == nil) {
            throw invalid
        }
        let px = try GestureValue.pixel(command["x"], previous:fresh?.x, limit:width)
        let py = try GestureValue.pixel(yValue, previous:fresh?.y, limit:height)
        let cx = (px ?? Double(width)/2) / Double(width)
        let cy = (py ?? Double(height)/2) / Double(height)
        guard (0.025...0.975).contains(cx), (0.055...0.95).contains(cy) else { throw invalid }

        // Retain the original three step sizes and unpositioned horizontal
        // paging. Shorten near boundaries instead of shifting into another pane.
        let delta = horizontal ? dx : dy
        let requested: Double
        if horizontal && px == nil && py == nil { requested = 0.60 }
        else if abs(delta) <= 3 { requested = 0.08 }
        else if abs(delta) <= 12 { requested = 0.25 }
        else { requested = horizontal ? 0.60 : 0.64 }
        let center = horizontal ? cx : cy
        let lower = horizontal ? 0.025 : 0.055
        let upper = horizontal ? 0.975 : 0.95
        let radius = min(requested/2, center-lower, upper-center)
        guard radius >= 0.025 else { throw invalid }
        let first = max(lower, center-radius)
        let last = min(upper, center+radius)
        let start = delta < 0 ? last : first
        let end = delta < 0 ? first : last
        let action = PhoneAction.swipe(fromX:horizontal ? start : cx, fromY:horizontal ? cy : start,
                                       toX:horizontal ? end : cx, toY:horizontal ? cy : end,
                                       duration:horizontal ? 0.35 : (radius < 0.2 ? 0.23 : 0.30))
        guard action.inputValidationError == nil else { throw invalid }
        return action
    }
}

struct GlideCursor {
    let width: Int
    let height: Int
    var x: Double?
    var y: Double?
    private(set) var dragStart: CGPoint?
    private var scrollAnchor: ScrollAnchor?
    private var moveRejected = false

    init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    mutating func discardScrollAnchor() { scrollAnchor = nil }

    mutating func rejectMove() {
        // The matching scroll may be delivered in the next server batch.
        // Neither scroll nor click should inherit a previous pointer on error.
        moveRejected = true
        scrollAnchor = nil
        x = nil
        y = nil
    }

    var isVerticalDrag: Bool {
        guard let start = dragStart, let x, let y else { return false }
        return abs(y - start.y) > abs(x - start.x)
    }

    // The listening surface has no remote tap targets. Only a navigation
    // request may leave it. Keep all text and touch input outside the app.
    static func permitsCommand(_ command: [String:Any], outsideApp: Bool) -> Bool {
        if outsideApp || requestsHome(command) { return true }
        switch command["type"] as? String {
        case "computer.inspect", "computer.wait", "computer.sleep": return true
        default: return false
        }
    }

    static func requestsHome(_ command: [String:Any]) -> Bool {
        guard command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true else { return false }
        switch command["type"] as? String {
        case "computer.press": return (command["key"] as? String)?.lowercased() == "home"
        case "computer.hotkey":
            let keys = command["keys"] as? [String]
            guard keys == nil || keys?.count == 1 else { return false }
            let name = (command["name"] as? String ?? keys?.first ?? "").lowercased()
            return name == "home" || name == "show_desktop"
        default: return false
        }
    }

    // A desktop drag can span several server messages, including a long hold
    // without movement. Keep a physical contact down across those messages.
    mutating func contact(_ command: [String:Any]) throws -> [PhoneInputEvent]? {
        let kind = command["type"] as? String
        let invalid = GlideError("触摸序列无效。")
        func point(_ x: Double?, _ y: Double?) throws -> CGPoint {
            guard let x, let y, (0...1).contains(x/Double(width)),
                  (0.055...0.95).contains(y/Double(height)) else { throw invalid }
            return CGPoint(x:x/Double(width),y:y/Double(height))
        }
        if dragStart == nil {
            if kind == "computer.release" { throw invalid }
            guard kind == "computer.drag" || kind == "computer.hold",
                  command["to"] == nil, command["x"] == nil, command["y"] == nil else { return nil }
            _ = try decode(command)
            let p = try point(x,y)
            return [.touch(x:p.x,y:p.y,phase:.began)]
        }
        switch kind {
        case "computer.move":
            let a = try point(x,y)
            _ = try decode(command)
            let b = try point(x,y)
            let count = min(12,max(1,Int(ceil(hypot(b.x-a.x,b.y-a.y)*22))))
            let slowFinish = isVerticalDrag
            return (1...count).map { i in
                let t = Double(i)/Double(count)
                let f = slowFinish ? t * (2 - t) : t
                return .touch(x:a.x+(b.x-a.x)*f,y:a.y+(b.y-a.y)*f,phase:.moved)
            }
        case "computer.release":
            let p = try point(x,y)
            dragStart = nil
            return [.touch(x:p.x,y:p.y,phase:.ended)]
        case "computer.wait","computer.sleep","computer.inspect": return nil
        default: throw invalid
        }
    }

    private func swipe(_ from: CGPoint, _ to: CGPoint) throws -> PhoneAction {
        let action = PhoneAction.swipe(fromX:from.x/Double(width),fromY:from.y/Double(height),
            toX:to.x/Double(width),toY:to.y/Double(height),duration:0.35)
        guard action.inputValidationError == nil,
              min(from.y,to.y) >= Double(height)*0.055, max(from.y,to.y) <= Double(height)*0.95 else {
            throw GlideError("滑动超出应用区域。")
        }
        return action
    }

    mutating func decode(_ command: [String:Any],
                         now: Double = ProcessInfo.processInfo.systemUptime) throws -> PhoneAction? {
        let invalid = GlideError("不支持的控制请求")
        let hint = scrollAnchor
        let invalidMove = moveRejected
        moveRejected = false
        scrollAnchor = nil
        func axis(_ value: Any?, _ previous: Double?, _ limit: Int) throws -> Double? {
            try GestureValue.pixel(value, previous:previous, limit:limit)
        }
        guard width > 0, height > 0,
              command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true else { throw invalid }
        switch command["type"] as? String {
        case "computer.move","computer.click":
            let a = try axis(command["x"],x,width)
            let b = try axis(command["y"],y,height)
            if command["type"] as? String == "computer.move" {
                guard command["x"] != nil || command["y"] != nil else { throw invalid }
                if dragStart == nil {
                    let recent = hint.flatMap { (0...3).contains(now - $0.uptime) ? $0 : nil }
                    scrollAnchor = ScrollAnchor(x:command["x"] != nil ? a : recent?.x,
                                                y:command["y"] != nil ? b : recent?.y, uptime:now)
                }
                x = a; y = b
                return nil
            }
            guard let a, let b, (command["button"] as? String ?? "left") == "left",
                  ((command["count"] ?? command["clicks"]) as? Int ?? 1) == 1,
                  (0.055...0.95).contains(b/Double(height)) else { throw invalid }
            x = a; y = b
            return .tap(x:a/Double(width),y:b/Double(height))
        case "computer.drag","computer.hold":
            let button = (command["button"] ?? command["key"]) as? String
            guard button == "left" || (button == nil && command["type"] as? String == "computer.drag") else { throw invalid }
            let from = command["from"] as? [String:Any]
            guard let a = try axis(from?["x"],x,width), let b = try axis(from?["y"],y,height) else { throw invalid }
            let start = CGPoint(x:a,y:b)
            let end = command["to"] as? [String:Any] ?? command
            if end["x"] == nil && end["y"] == nil {
                dragStart = start; x = a; y = b
                return nil
            }
            dragStart = nil
            guard let c = try axis(end["x"],a,width), let d = try axis(end["y"],b,height) else { throw invalid }
            let action = try swipe(start,CGPoint(x:c,y:d))
            x = c; y = d
            return action
        case "computer.scroll":
            guard dragStart == nil, !invalidMove else { throw invalid }
            return try PaneScroll.action(command,anchor:hint,width:width,height:height,now:now)
        case "computer.hotkey":
            guard command["name"] as? String == "spotlight" else { throw invalid }
            // Spotlight gesture on the Home Screen.
            return .swipe(fromX:0.5,fromY:0.3,toX:0.5,toY:0.77,duration:0.3)
        case "computer.press":
            guard let value = command["character"] as? String, value.count == 1,
                  PhoneAction.typeText(value).inputValidationError == nil else { throw invalid }
            return .typeText(value)
        case "computer.text":
            guard !QuickLaunch.reserved(command) else { throw invalid }
            let action = PhoneAction.typeText(command["text"] as? String ?? "")
            guard action.inputValidationError == nil else { throw invalid }
            return action
        case "computer.release":
            defer { dragStart = nil }
            guard let start = dragStart, let x, let y else { return nil }
            return try swipe(start,CGPoint(x:x,y:y))
        default: throw invalid
        }
    }
}

// Keep the session alive while the target app changes orientation, the
// input service reattaches, or the display waits for a fresh frame.
enum GlideControlState: Equatable {
    case disconnected, paused, ready

    static func evaluate(sameDevice: Bool, channelOpen: Bool, background: Bool,
                         inputReady: Bool, freshFrame: Bool) -> Self {
        guard sameDevice, channelOpen else { return .disconnected }
        return background && inputReady && freshFrame ? .ready : .paused
    }
}

// A screenshot can still be in flight when a swipe ends. Require the prior
// capture to have arrived after lift, and allow the page animation to settle.
// Reject commands already queued against the old view, even in the same batch.
struct NavigationFeedback {
    private(set) var pending: Date?
    private var publishedAt = -Double.infinity

    private(set) var vertical = false

    private(set) var tap = false
    private(set) var target: CGPoint?
    private(set) var scrollFocus: CGPoint?

    mutating func began(at lift: Date, vertical: Bool = false, tap: Bool = false, target: CGPoint? = nil,
                        scrollFocus: CGPoint? = nil) {
        self.scrollFocus = tap ? nil : scrollFocus
        self.target = target
        self.tap = tap
        pending = lift
        self.vertical = vertical
    }

    func canSample(previous: Date, frame: Date) -> Bool {
        guard let pending else { return true }
        if vertical || scrollFocus != nil || (tap && target != nil) {
            return frame > previous && frame.timeIntervalSince(pending) >= 0.12
        }
        return ready(previous:previous,frame:frame)
    }

    func ready(previous: Date, frame: Date, switchChanged: Bool = false) -> Bool {
        guard let pending else { return true }
        if tap, target != nil, switchChanged, frame > previous, frame.timeIntervalSince(pending) >= 0.12 { return true }
        let minimum = tap ? 0.12 : (vertical ? 0.24 : 0.35)
        return previous > pending && frame > previous && frame.timeIntervalSince(pending) >= minimum
    }

    mutating func published(at time: Double) {
        guard pending != nil else { return }
        pending = nil
        vertical = false
        tap = false
        target = nil
        scrollFocus = nil
        publishedAt = time
    }

    func accepts(arrival: Double, kind: String?) -> Bool {
        switch kind {
        case "computer.inspect", "computer.sleep", "computer.wait": return true
        default: return pending == nil && arrival >= publishedAt
        }
    }
}

// Local routing never forwards a supplied URL, shortcut name or arguments.
// Only a complete reserved command can select one of three fixed app links.
enum QuickLaunch: String, CaseIterable {
    case clock = "f1", spotify = "f2", maps = "f3", routine = "f4"
    var pairedTarget: UInt32? {
        switch self {
        case .clock: 1
        case .spotify: 2
        case .maps: 3
        case .routine: nil
        }
    }
    static let routineURL = URL(string:"shortcuts://run-shortcut?name=Skydive%20Alarms")!

    static func reserved(_ command: [String:Any]) -> Bool {
        command["type"] as? String == "computer.text" &&
            (command["text"] as? String)?.lowercased().hasPrefix("[[skydive:") == true
    }

    static func parse(_ command: [String:Any]) -> Self? {
        if reserved(command) {
            guard command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true else { return nil }
            switch command["text"] as? String {
            case "[[skydive:clock]]": return .clock
            case "[[skydive:spotify]]": return .spotify
            case "[[skydive:maps]]": return .maps
            default: return nil
            }
        }
        guard command["type"] as? String == "computer.press",
              command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true,
              command["character"] == nil, command["keys"] == nil,
              (command["count"] as? Int ?? 1) == 1,
              let key = command["key"] as? String else { return nil }
        return Self(rawValue:key.lowercased())
    }

    func permitted(disabled: Bool, routineEnabled: Bool, outside: Bool, attempted: Set<Self>) -> Bool {
        guard !disabled, !attempted.contains(self) else { return false }
        return self != .routine || (routineEnabled && !outside)
    }
}

// This local F5 binding is advertised only when explicitly enabled. No key
// reaches iOS and no caller-supplied coordinates reach the system edge.
struct AppSwitcherGesture {
    static let preference = "duo.appSwitcher.enabled"
    private var lastAttempt = -Double.infinity

    static func reserved(_ body: [String:Any]) -> Bool {
        body["type"] as? String == "computer.press" &&
            (body["key"] as? String)?.lowercased() == "f5"
    }

    mutating func authorize(_ body: [String:Any], enabled: Bool, outside: Bool, count: Int,
                            now: Double) -> Bool {
        guard enabled, outside, count == 1, now.isFinite, now - lastAttempt >= 5,
              Self.reserved(body),
              body.keys.allSatisfy({ ["type","key","modifiers","count"].contains($0) }),
              body["modifiers"] == nil || (body["modifiers"] as? [Any])?.isEmpty == true,
              body["count"] == nil || (try? GestureValue.number(body["count"])) == 1 else { return false }
        lastAttempt = now
        return true
    }

    @MainActor static func perform(
        valid: @MainActor () -> Bool,
        send: @MainActor (PhoneInputEvent) async throws -> Void,
        sleep: @MainActor (Double) async throws -> Void = { try await Task.sleep(for:.seconds($0)) }
    ) async throws {
        let fixed = PhoneAction.swipe(fromX:0.5,fromY:0.998,toX:0.5,toY:0.49,duration:0.28)
        try await PhoneInputDelivery.deliver(fixed,settleVertical:true,contextIsValid:valid,send:{ event in
            // The shared delivery code already holds for 120 ms. Stop at
            // mid-screen for a total of 360 ms without dragging any card.
            if case .touch(_,_,.ended) = event {
                try await sleep(0.24)
                try Task.checkCancellation()
                guard valid() else { throw PhoneInputDelivery.Failure.contextChanged }
            }
            try await send(event)
        },sleep:sleep)
    }
}
