#!/bin/bash
# Exercise the production decoder and the touch sender with in-memory targets.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -emit-library -module-name CellUse Sources/CellUse/*.swift -o "$tmp/libCellUse.dylib" -emit-module-path "$tmp/CellUse.swiftmodule"
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
import CellUse
struct GlideError: Error { let message: String; init(_ message: String) { self.message = message } }

func near(_ a: Double, _ b: Double) -> Bool { abs(a-b)<1e-7 }

func expectRejected(_ body: [String:Any], width: Int = 720, height: Int = 506) {
    var c = GlideCursor(width:width,height:height)
    do { _ = try c.decode(body); fatalError("Unexpectedly accepted malformed input") } catch {}
}

@MainActor func checkSwipe(_ action: PhoneAction?, focus: CGPoint, horizontal: Bool,
                           delta: Double, fullTravel: Double? = nil) async throws {
    guard case let .swipe(x,y,u,v,duration) = action else { fatalError("Missing swipe") }
    precondition(near((x+u)/2,focus.x) && near((y+v)/2,focus.y))
    precondition(near(horizontal ? y : x,horizontal ? v : u))
    precondition((horizontal ? u-x : v-y)*delta > 0)
    if let fullTravel { precondition(near(hypot(u-x,v-y),fullTravel)) }
    var events = [PhoneInputEvent]()
    var elapsed = 0.0
    try await PhoneInputDelivery.deliver(action!,settleVertical:true,contextIsValid:{true},
        send:{events.append($0)},sleep:{ elapsed += $0 })
    precondition(events.count == (horizontal ? 13 : 14))
    precondition(near(elapsed,duration+(horizontal ? 0 : 0.12)))
    precondition(events.first == .touch(x:x,y:y,phase:.began))
    var prev = horizontal ? x : y
    for (i,event) in events.enumerated() {
        guard case let .touch(a,b,phase) = event else { fatalError("Unexpected tap") }
        precondition(a >= 0.025-1e-10 && a <= 0.975+1e-10 && b >= 0.055-1e-10 && b <= 0.95+1e-10)
        precondition(near(horizontal ? b : a,horizontal ? focus.y : focus.x))
        let next = horizontal ? a : b
        precondition((next-prev)*delta >= -1e-9)
        precondition(phase == (i == 0 ? .began : (i == events.count-1 ? .ended : .moved)))
        prev = next
    }
    precondition(near(prev,horizontal ? u : v))
}

var checks = 0
for (width,height) in [(720,506),(720,1048),(720,1500),(506,720)] {
    let w = Double(width), h = Double(height)
    var c = GlideCursor(width:width,height:height)
    for x in [0.08,0.15,0.5,0.76,0.92] {
        for y in [0.12,0.25,0.5,0.79,0.88] {
            for delta in [-20.0,-8,-2,2,8,20] {
                let focus = CGPoint(x:x,y:y)
                let direct = try c.decode(["type":"computer.scroll","x":x*w,"y":y*h,"dy":delta])
                let travel = abs(delta) == 20 ? 0.64 : (abs(delta) == 8 ? 0.25 : 0.08)
                try await checkSwipe(direct,focus:focus,horizontal:false,delta:delta,fullTravel:min(travel,2*(y-0.055),2*(0.95-y)))
                // JSONSerialization uses NSNumber. Include absolute and legacy spellings.
                let move: [String:Any] = ["type":"computer.move","x":["absolute":x*w],"y":["absolute":y*h]]
                let raw = try JSONSerialization.data(withJSONObject:move)
                let request = try JSONSerialization.jsonObject(with:raw) as! [String:Any]
                let result = try c.decode(request,now:10)
                precondition(result == nil)
                let indirect = try c.decode(["type":"computer.scroll","delta_y":delta],now:11)
                guard case let .swipe(a,b,e,f,_) = indirect else { fatalError() }
                precondition(near(a,x) && near(e,x) && near((b+f)/2,y))
                let horizontal = try c.decode(["type":"computer.scroll","x":x*w,"y":y*h,"delta_x":delta,"dy":0.0])
                try await checkSwipe(horizontal,focus:focus,horizontal:true,delta:delta)
                checks += 3
            }
        }
    }
    c.rejectMove()
    do { _ = try c.decode(["type":"computer.scroll","dy":8]); fatalError("Scroll after failed move") } catch {}
    do { _ = try c.decode(["type":"computer.click"]); fatalError("Click after failed move") } catch {}
    let oldWithZero = try c.decode(["type":"computer.scroll","dx":0,"y":-8])
    let legacy = try c.decode(["type":"computer.scroll","y":-8])
    precondition(oldWithZero == legacy)
    try await checkSwipe(legacy,focus:CGPoint(x:0.5,y:0.5),horizontal:false,delta:-8,fullTravel:0.25)
    _ = try c.decode(["type":"computer.move","x":0.15*w,"y":0.4*h],now:10)
    let moved = try c.decode(["type":"computer.scroll","dy":-2,"x":["relative":0.1*w]],now:10)
    try await checkSwipe(moved,focus:CGPoint(x:0.25,y:0.4),horizontal:false,delta:-2,fullTravel:0.08)
    let once = try c.decode(["type":"computer.scroll","dy":2],now:10)
    try await checkSwipe(once,focus:CGPoint(x:0.5,y:0.5),horizontal:false,delta:2)
    _ = try c.decode(["type":"computer.move","x":w*0.2,"y":h*0.6],now:12)
    _ = try c.decode(["type":"computer.click"],now:13)
    let postClick = try c.decode(["type":"computer.scroll","dy":-3],now:13)
    try await checkSwipe(postClick,focus:CGPoint(x:0.5,y:0.5),horizontal:false,delta:-3)
    _ = try c.decode(["type":"computer.move","x":0.8*w,"y":0.3*h],now:13)
    do { _ = try c.decode(["type":"computer.scroll","dy":8],now:16.1); fatalError("Stale scroll") } catch {}
    _ = try c.decode(["type":"computer.move","x":0.1*w,"y":0.5*h],now:17)
    let override = try c.decode(["type":"computer.scroll","x":0.8*w,"y":0.5*h,"dy":-8],now:17)
    try await checkSwipe(override,focus:CGPoint(x:0.8,y:0.5),horizontal:false,delta:-8)
}
precondition(checks == 1800)
print("Passed \(checks) scroll cases across wide and tall viewports, including complete touch paths")
for bad: Any in [-1.0,720.0,Double.nan,Double.infinity,true,false,"1",NSNull(),["absolute":7.0,"relative":1.0],["relative":1.0]] {
    expectRejected(["type":"computer.scroll","x":bad,"dy":8])
}
for bad: Any in [0.0,Double.infinity,Double.nan,true,"8",NSNull()] {
    expectRejected(["type":"computer.scroll","dy":bad])
}
expectRejected(["type":"computer.scroll","y":500,"dy":2])
expectRejected(["type":"computer.scroll","x":0,"dy":2])
expectRejected(["type":"computer.scroll","x":120,"dy":8,"delta_y":-8])
expectRejected(["type":"computer.scroll","dy":-8,"modifiers":["cmd"]])
expectRejected(["type":"computer.scroll","dy":-8],width:0)
expectRejected(["type":"computer.drag","from":["x":360,"y":504],"to":["x":360,"y":253]])
expectRejected(["type":"computer.click","x":360,"y":505])
expectRejected(["type":"computer.hotkey","name":"app_switcher"])
print("Invalid coordinates, conflicts, expired anchors and general edge gestures rejected")

var ready = NavigationFeedback()
let lifted = Date(timeIntervalSinceReferenceDate:123)
ready.began(at:lifted,vertical:true,scrollFocus:CGPoint(x:0.15,y:0.5))
precondition(!ready.accepts(arrival:9,kind:"computer.scroll"))
precondition(!ready.ready(previous:lifted-1,frame:lifted+0.6))
precondition(ready.ready(previous:lifted+0.15,frame:lifted+0.42))
ready.published(at:9.5)
precondition(ready.scrollFocus == nil && !ready.accepts(arrival:9,kind:"computer.click"))
precondition(ready.accepts(arrival:9.51,kind:"computer.scroll"))
ready.began(at:lifted+1,scrollFocus:CGPoint(x:0.50,y:0.8))
precondition(ready.canSample(previous:lifted,frame:lifted+1.18))
precondition(!ready.ready(previous:lifted+1.05,frame:lifted+1.18))
precondition(ready.ready(previous:lifted+1.05,frame:lifted+1.37))
for i in 1...13 {
    let scroll = try GlideCursorFixture.down()
    var sent = [PhoneInputEvent]()
    do {
        try await PhoneInputDelivery.deliver(scroll,settleVertical:true,contextIsValid:{sent.count < i},
            send:{sent.append($0)},sleep:{_ in})
        fatalError("Interruption was ignored")
    } catch PhoneInputDelivery.Failure.contextChanged {}
    precondition(sent.count == i+1 && sent.last == .releaseAll)
}
struct GlideCursorFixture {
    static func down() throws -> PhoneAction {
        var c = GlideCursor(width:720,height:506)
        return try c.decode(["type":"computer.scroll","x":108,"dy":-8])!
    }
}
print("Interrupted scroll cleanup at all 13 pre-release stages and fresh-frame checks passed")
var gate = AppSwitcherGesture()
let request: [String:Any] = ["type":"computer.press","key":"f5"]
precondition(QuickLaunch.parse(request) == nil && !GlideCursor.requestsHome(request))
precondition(!GlideCursor.permitsCommand(request,outsideApp:false))
precondition(!gate.authorize(request,enabled:false,outside:true,count:1,now:1))
precondition(!gate.authorize(request,enabled:true,outside:false,count:1,now:1))
precondition(!gate.authorize(request,enabled:true,outside:true,count:2,now:1))
for item: [String:Any] in [["character":"s"],["modifiers":["cmd"]],["count":true],["count":2],["x":3.0],["to":["x":255]],["keys":["home"]]] {
    precondition(!gate.authorize(request.merging(item){ _,b in b },enabled:true,outside:true,count:1,now:1))
}
precondition(gate.authorize(request,enabled:true,outside:true,count:1,now:10))
precondition(!gate.authorize(request,enabled:true,outside:true,count:1,now:14.99))
precondition(gate.authorize(request,enabled:true,outside:true,count:1,now:15))
var events = [PhoneInputEvent]()
var elapsed = 0.0
try await AppSwitcherGesture.perform(valid:{true},send:{events.append($0)},sleep:{elapsed += $0})
precondition(events.count == 14 && near(elapsed,0.64))
precondition(events.first == .touch(x:0.5,y:0.998,phase:.began))
precondition(events.last == .touch(x:0.5,y:0.49,phase:.ended))
var prior = 1.0
for event in events {
    guard case let .touch(x,y,_) = event else { fatalError() }
    precondition(x == 0.5 && y <= prior && y >= 0.49)
    prior = y
}
for stop in [0.01,0.21,0.34,0.51] {
    var sent = [PhoneInputEvent]()
    var clock = 0.0
    do {
        try await AppSwitcherGesture.perform(valid:{clock < stop},send:{sent.append($0)},sleep:{clock += $0})
        fatalError("Interrupted gesture continued")
    } catch PhoneInputDelivery.Failure.contextChanged {}
    precondition(sent.last == .releaseAll && !sent.contains(.touch(x:0.5,y:0.49,phase:.ended)))
}
print("Opt-in, fixed gesture, dwell, interruption cleanup, cooldown, foreground and batch gates passed")
SWIFT
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse -Xlinker -rpath -Xlinker "$tmp" Examples/CellUseDemo/GlideCommands.swift "$tmp/main.swift" -o "$tmp/check"
"$tmp/check"
