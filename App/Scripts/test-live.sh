#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -emit-library -module-name CellUse Sources/CellUse/*.swift -o "$tmp/libCellUse.dylib" -emit-module-path "$tmp/CellUse.swiftmodule"
cat > "$tmp/main.swift" <<'SWIFT'
import Foundation
import CellUse
var cursor = GlideCursor(width:720,height:1500)
@MainActor func check(_ json:String, _ expected:PhoneAction?) throws {
    let command = try JSONSerialization.jsonObject(with:Data(json.utf8)) as! [String:Any]
    let result = try cursor.decode(command)
    precondition(result == expected)
}
@MainActor func rejected(_ body:[String:Any]) {
    do { _ = try cursor.decode(body); fatalError("Unexpectedly accepted command") } catch {}
}
rejected(["type":"computer.click"])
try check(#"{"type":"computer.move","x":{"absolute":340},"y":750}"#,nil)
try check(#"{"type":"computer.click","x":{"relative":20}}"#,.tap(x:0.5,y:0.5))
try check(#"{"type":"computer.text","text":"hello"}"#,.typeText("hello"))
for (magnitude, distance) in [(1.0,0.08),(3,0.08),(4,0.25),(8,0.25),(12,0.25),(13,0.64),(1000,0.64)] {
    for delta in [magnitude,-magnitude] {
        guard case let .swipe(_, start, _, end, _) = try cursor.decode(["type":"computer.scroll","dy":delta]) else { fatalError() }
        precondition((end > start) == (delta > 0))
        precondition(abs(abs(end-start) - distance) < 0.0001 && start+end == 1)
    }
}
rejected(["type":"computer.scroll","dy":0])
rejected(["type":"computer.scroll","dy":Double.infinity])
rejected(["type":"computer.scroll","dx":Double.nan])
let ink: [String:Any] = ["type":"computer.ink","tool":"text1","text":"  Meet at 3.  "]
precondition(QuickLaunch.clock.pairedTarget == 1 && QuickLaunch.spotify.pairedTarget == 2)
precondition(QuickLaunch.maps.pairedTarget == 3 && QuickLaunch.routine.pairedTarget == nil)
for app in QuickLaunch.allCases {
    let key = app.rawValue.uppercased()
    let cmd: [String:Any] = ["type":"computer.press","key":key]
    precondition(QuickLaunch.parse(cmd) == app)
    precondition(!app.permitted(disabled:true,routineEnabled:true,outside:false,attempted:[]))
    precondition(!app.permitted(disabled:false,routineEnabled:true,outside:false,attempted:[app]))
    precondition(app.permitted(disabled:false,routineEnabled:true,outside:false,attempted:[]))
    precondition(app.permitted(disabled:false,routineEnabled:false,outside:false,attempted:[]) == (app != .routine))
    precondition(app.permitted(disabled:false,routineEnabled:true,outside:true,attempted:[]) == (app != .routine))
    precondition(QuickLaunch.parse(["type":"computer.press","key":key,"modifiers":["cmd"]]) == nil)
    precondition(QuickLaunch.parse(["type":"computer.press","key":key,"character":"x"]) == nil)
    precondition(QuickLaunch.parse(["type":"computer.text","text":key]) == nil)
    precondition(QuickLaunch.parse(["type":"computer.ink","key":key,"text":key]) == nil)
    rejected(cmd)
}
precondition(QuickLaunch.parse(["type":"computer.press","key":"f5"]) == nil)
precondition(QuickLaunch.routineURL.absoluteString == "shortcuts://run-shortcut?name=Skydive%20Alarms")
print("App link routes, opt-in, foreground, retry and reply isolation passed")
let answer = SessionNote.ink(ink)!
precondition(answer.text == "Meet at 3." && answer.kind == .reply)
precondition(answer.islandText == "Meet at 3.")
let shotNote = SessionNote(.done,"已保存截屏")!
precondition(shotNote.needsAlert && shotNote.islandText == "已保存截屏" && shotNote.islandPreview(hidden:true) == shotNote)
precondition(!SessionNote(.progress,"Working")!.needsAlert && answer.islandPreview(hidden:true).text != answer.text)
precondition(SessionNote(.reply,"A longer answer")!.islandText == "A longer …")
for (name,app) in [("spotify",QuickLaunch.spotify),("clock",.clock),("maps",.maps)] {
    let token = "[[skydive:\(name)]]"
    let cmd = ["type":"computer.text","text":token]
    precondition(QuickLaunch.parse(cmd) == app)
    precondition(QuickLaunch.parse(["type":"computer.ink","text":token]) == nil)
    precondition(QuickLaunch.parse(["type":"computer.text","text":name]) == nil)
    rejected(cmd)
}
for invalid in ["[[skydive:routine]]","[[skydive:clock]] trailing","[[skydive:shortcuts://]]"] {
    let cmd = ["type":"computer.text","text":invalid]
    precondition(QuickLaunch.parse(cmd) == nil)
    rejected(cmd)
}
rejected(ink)
for (prefix,kind) in [("[done]",SessionNote.Kind.done),("[help]",.help)] {
    let result = SessionNote.ink(["type":"computer.ink","tool":"text1","text":prefix+" Test"])
    precondition(result?.kind == kind && result?.text == "Test")
}
precondition(SessionNote.ink(["type":"computer.ink","tool":"text1","text":"[done]"])?.kind == .done)
precondition(SessionNote.ink(["type":"computer.ink","ink":["tool":"text1","text":"hi"]])?.text == "hi")
precondition(SessionNote.ink(["type":"computer.ink","tool":"text","text":"hi"])?.text == "hi")
precondition(SessionNote.ink(["type":"computer.ink","tool":"TEXT1","text":"hi"])?.text == "hi")
precondition(SessionNote.ink(["type":"computer.text","text":"private","tool":"text1"]) == nil)
precondition(SessionNote.ink(["type":"computer.ink","text":"private","tool":"pen"]) == nil)
precondition(SessionNote.label(["type":"computer.label.updated","title":"Looking…"])?.kind == .progress)
precondition(SessionNote.label(["type":"computer.label.updated","title":"  "]) == nil)
let long = SessionNote(.reply,String(repeating:"🎤",count:2000))!
precondition(long.text.utf8.count == 8000 && long.preview.text.utf8.count <= 240 && long.needsAlert)
precondition(answer.needsAlert && SessionNote(.help,"Help")!.needsAlert)
let multiline = SessionNote(.reply,"First\nSecond")!
precondition(multiline.text == "First\nSecond" && multiline.preview.text == "First Second" && multiline.needsAlert)
precondition(answer.appending(answer) == answer)
precondition(answer.appending(long).text == answer.text + "\n" + long.text)
precondition(!SessionNote(.progress,String(repeating:"x",count:500))!.needsAlert)
var saved = [SavedReply]()
let oldest = UUID()
for i in 0...30 {
    let expired = SavedReply.insert(SavedReply(id:i == 0 ? oldest : UUID(),date:Date(),note:long),into:&saved)
    precondition(expired == (i == 30 ? [oldest] : []))
}
precondition(saved.count == 30)
let history = try JSONDecoder().decode([SavedReply].self,from:JSONEncoder().encode(saved))
precondition(history == saved)
let encoded = try JSONEncoder().encode(long)
let decoded = try JSONDecoder().decode(SessionNote.self,from:encoded)
precondition(decoded == long)
print("Three scroll increments, direction, reply isolation, limits and encoding passed")
rejected(["type":"computer.click","x":900.0,"y":750.0])
rejected(["type":"computer.text","text":"hello\n"])
func pastes(_ text:String) -> String? { GlideCursor.pastes(["type":"computer.text","text":text]) }
for text in ["你好，明天见 😀","第一行\n第二行","tab\there",String(repeating:"a",count:4000)] { precondition(pastes(text) == text) }
precondition(pastes("a\r\nb\rc") == "a\nb\nc")
// Keys still handle single characters, digits and symbols.
for text in ["a","5","12+3","0042","hello","Spotify 2","skydive84"] {
    precondition(pastes(text) == nil)
    try check("{\"type\":\"computer.text\",\"text\":\"\(text)\"}",.typeText(text))
}
let oneKey: [String:Any] = ["type":"computer.press","character":"好"]
precondition(GlideCursor.pastes(oneKey) == "好")
precondition(GlideCursor.pastes(["type":"computer.press","character":"👋🏽","count":1]) == "👋🏽")
for delta in [["modifiers":["cmd"]],["key":"delete"],["count":2],["count":true],["count":0.75],
              ["character":"好呀"],["text":"other"],["character":"v"]] as [[String:Any]] {
    precondition(GlideCursor.pastes(oneKey.merging(delta) { _,new in new }) == nil)
}
precondition(pastes("好") == "好" && pastes(String(repeating:"1",count:40)) != nil)
for text in ["","bad\u{0}text","\u{1B}[A",String(repeating:"好",count:4001),"[[skydive:clock]]","[[Skydive:other]] 你好"] { precondition(pastes(text) == nil) }
precondition(GlideCursor.pastes(["type":"computer.text","text":"你好","modifiers":["cmd"]]) == nil)
precondition(GlideCursor.pastes(["type":"computer.ink","text":"你好"]) == nil)
let send: [String:Any] = ["type":"computer.text","text":"[[skydive:send]]"]
precondition(GlideCursor.requestsSend(send) && GlideCursor.pastes(send) == nil && QuickLaunch.parse(send) == nil)
precondition(GlideCursor.permitsCarCommand(send) && !GlideCursor.permitsCommand(send,outsideApp:false))
rejected(send)
for other in [["type":"computer.text","text":"[[skydive:send]] hi"],["type":"computer.ink","text":"[[skydive:send]]"],
              ["type":"computer.press","key":"return"],["type":"computer.text","text":"[[skydive:send]]","modifiers":["cmd"]]] as [[String:Any]] {
    precondition(!GlideCursor.requestsSend(other))
}
// A send queued behind a tap is refused, but must work once the new view is shared.
var settling = NavigationFeedback()
settling.began(at:Date(),tap:true)
precondition(!settling.accepts(arrival:5,kind:"computer.text"))
settling.published(at:6)
precondition(!settling.accepts(arrival:5,kind:"computer.text") && settling.accepts(arrival:7,kind:"computer.text"))
var sending = SendGuard()
precondition(sending.permits(arrival:1)) // A draft the user already wrote.
sending.typed(at:10)
precondition(!sending.permits(arrival:9.9) && sending.permits(arrival:10.1)) // Queued before the text was visible.
sending.submitted()
precondition(!sending.permits(arrival:11))
sending.typed(at:12)
precondition(sending.permits(arrival:13))
// The phone and CarPlay prompts must both carry the chosen rules.
let prompts = try String(contentsOfFile:"Examples/CellUseDemo/GlideAccount.swift",encoding:.utf8)
precondition(prompts.components(separatedBy:"\\(approval.rules)").count == 3)
// On the iPhone, silence must not end a game. CarPlay still waits.
precondition(prompts.components(separatedBy:"silence means keep going").count == 2)
precondition(prompts.components(separatedBy:"silence or task completion means wait").count == 2)
// Missing or unknown settings never grant full access. Every mode keeps the fixed limits.
precondition(ActionApproval(stored:nil) == .confirm && ActionApproval(stored:"ask") == .confirm && ActionApproval(stored:"full") == .full)
precondition(Set(ActionApproval.allCases.map(\.rules)).count == 3)
for mode in ActionApproval.allCases {
    precondition(mode.rules.contains("Never make purchases or payments") && mode.rules.contains("passwords or verification codes"))
    precondition(mode.rules.contains("Only the user's own spoken words count"))
    precondition(mode.rules.contains("wait for the user to decide") == (mode != .full))
}
precondition(ActionApproval.risky.rules.contains("Ask first when") && !ActionApproval.full.rules.contains("Ask first"))
// Return becomes a pasted line break and never a key that could send a message.
for command in [["type":"computer.press","key":"return"],["type":"computer.press","key":"Enter","modifiers":["shift"]],
                ["type":"computer.press","character":"\n"],["type":"computer.hotkey","keys":["shift","return"]],
                ["type":"computer.text","text":"\n"]] as [[String:Any]] {
    precondition(GlideCursor.pastes(command) == "\n")
    precondition((command["key"] == nil && command["keys"] == nil) || !GlideCursor.permitsCarCommand(command))
    precondition(GlideCursor.carText(command) == nil && !GlideCursor.permitsCommand(command,outsideApp:false))
    rejected(command)
}
precondition(GlideCursor.pastes(["type":"computer.press","key":"return","count":2]) == "\n\n")
for command in [["type":"computer.press","key":"return","modifiers":["cmd"]],["type":"computer.hotkey","keys":["cmd","return"]],
                ["type":"computer.press","key":"return","count":50],["type":"computer.press","key":"home"],
                ["type":"computer.press","key":"delete"],["type":"computer.press","character":"a"]] as [[String:Any]] {
    precondition(GlideCursor.pastes(command) == nil)
}
func carKeys(_ text:String) -> [String]? { GlideCursor.carText(["type":"computer.text","text":text]) }
for (text, keys) in [("长沙南站","changshananzhan"),("重庆火锅","chongqinghuoguo"),("银行","yinhang"),("女儿国","nverguo"),
                     ("周杰伦 稻香","zhoujielun daoxiang"),("万达广场3号门","wandaguangchang 3haomen"),("附近KTV","fujin KTV"),("Apple Park","Apple Park")] {
    precondition(carKeys(text) == [keys])
    precondition(GlideCursor.permitsCarCommand(["type":"computer.text","text":text]))
}
let longCar = carKeys("长沙黄花国际机场二号航站楼出发层")!
precondition(longCar.count > 1 && longCar.allSatisfy { PhoneAction.typeText($0).inputValidationError == nil })
for text in ["","你好😀","你好，明天见","第一行\n第二行",String(repeating:"长",count:41),"[[skydive:maps]]","[[skydive:other]]"] { precondition(carKeys(text) == nil) }
precondition(GlideCursor.carText(["type":"computer.press","character":" "]) == [" "])
precondition(GlideCursor.carText(["type":"computer.press","key":"f4","character":"a"]) == nil)
precondition(!GlideCursor.permitsCarCommand(["type":"computer.press","key":"return"]))
precondition(!GlideCursor.permitsCommand(["type":"computer.text","text":"你好"],outsideApp:false))
rejected(["type":"computer.confirm"])
rejected(["type":"computer.press","key":"return"])
rejected(["type":"computer.click","button":"right"])
func state(_ background:Bool, _ input:Bool, _ frame:Bool, device:Bool = true, channel:Bool = true) -> GlideControlState {
    GlideControlState.evaluate(sameDevice:device,channelOpen:channel,background:background,inputReady:input,freshFrame:frame)
}
precondition(state(false,true,true) == .paused)
precondition(state(true,false,true) == .paused)
precondition(state(true,true,false) == .paused)
precondition(state(true,true,true) == .ready)
precondition(state(true,true,true,device:false) == .disconnected)
precondition(state(true,true,true,channel:false) == .disconnected)
precondition(GlideCursor.requestsHome(["type":"computer.press","key":"home"]))
precondition(!GlideCursor.requestsHome(["type":"computer.press","key":"power"]))
precondition(!GlideCursor.requestsHome(["type":"computer.press","key":"home","modifiers":["cmd"]]))
try check(#"{"type":"computer.drag","from":{"x":360,"y":300},"to":{"x":360,"y":1200}}"#,.swipe(fromX:0.5,fromY:0.2,toX:0.5,toY:0.8,duration:0.35))
try check(#"{"type":"computer.hold","key":"left"}"#,nil)
try check(#"{"type":"computer.move","x":144}"#,nil)
try check(#"{"type":"computer.release"}"#,.swipe(fromX:0.5,fromY:0.8,toX:0.2,toY:0.8,duration:0.35))
try check(#"{"type":"computer.scroll","dx":20,"dy":0}"#,.swipe(fromX:0.2,fromY:0.5,toX:0.8,toY:0.5,duration:0.35))
rejected(["type":"computer.drag","to":["x":100.0,"y":0.0]])
precondition(GlideCursor.requestsHome(["type":"computer.hotkey","name":"show_desktop"]))
precondition(GlideCursor.requestsHome(["type":"computer.press","key":"Home"]))
precondition(!GlideCursor.requestsHome(["type":"computer.hotkey","keys":["cmd","home"]]))
try check(#"{"type":"computer.hotkey","name":"spotlight"}"#,.swipe(fromX:0.5,fromY:0.3,toX:0.5,toY:0.77,duration:0.3))
try check(#"{"type":"computer.text","text":"Spotify"}"#,.typeText("Spotify"))
try check(#"{"type":"computer.press","character":"a"}"#,.typeText("a"))
rejected(["type":"computer.press","character":"\n"])
rejected(["type":"computer.hotkey","name":"lock"])
for type in ["click","drag","scroll","text","press","move"] {
    let body = ["type":"computer." + type]
    precondition(!GlideCursor.permitsCommand(body,outsideApp:false))
    precondition(GlideCursor.permitsCommand(body,outsideApp:true))
}
precondition(GlideCursor.permitsCommand(["type":"computer.press","key":"home"],outsideApp:false))
precondition(GlideCursor.permitsCommand(["type":"computer.inspect"],outsideApp:false))
precondition(!GlideCursor.permitsCommand(["type":"computer.hotkey","name":"spotlight"],outsideApp:false))
let phoneView = GlideCursor(screen:CGSize(width:1320,height:2868),car:false)
precondition(phoneView.width == 720 && phoneView.height == 1564)
let wide = GlideCursor(screen:CGSize(width:1921,height:721),car:true)
precondition(wide.width == 1280 && wide.height == 480)
var carView = GlideCursor(screen:CGSize(width:850,height:510),car:true)
precondition(carView.width == 850 && carView.height == 510 && carView.cleared.car)
// CarPlay's buttons can sit where the phone reserves its edges.
let edge: [String:Any] = ["type":"computer.click","x":52.0,"y":493.0]
let edgeTap = try carView.decode(edge)
precondition(edgeTap == .tap(x:52.0/850,y:493.0/510))
var phoneEdge = GlideCursor(width:850,height:510)
do { _ = try phoneEdge.decode(edge); fatalError() } catch {}
for kind in ["click","move","drag","hold","release","scroll","inspect","wait","sleep"] {
    precondition(GlideCursor.permitsCarCommand(["type":"computer.\(kind)"]))
}
for kind in ["text","press","hotkey","unknown"] { precondition(!GlideCursor.permitsCarCommand(["type":"computer.\(kind)","key":"home"])) }
// Screenshots are intercepted on every surface and never typed.
let shot: [String:Any] = ["type":"computer.text","text":"[[skydive:screenshot]]"]
precondition(GlideCursor.requestsScreenshot(shot) && QuickLaunch.parse(shot) == nil)
precondition(GlideCursor.permitsCarCommand(shot) && GlideCursor.permitsCommand(shot,outsideApp:false))
rejected(shot)
for other in [["type":"computer.text","text":"[[skydive:screenshot]] now"],["type":"computer.ink","text":"[[skydive:screenshot]]"],
              ["type":"computer.text","text":"screenshot"],["type":"computer.text","text":"[[skydive:screenshot]]","modifiers":["cmd"]]] as [[String:Any]] {
    precondition(!GlideCursor.requestsScreenshot(other))
    precondition(GlideCursor.permitsCarCommand(other) == (other["text"] as? String == "screenshot"))
}
var held = GlideCursor(width:720,height:1500)
_ = try held.decode(["type":"computer.move","x":360.0,"y":750.0])
for _ in 0..<2 {
    let down = try held.contact(["type":"computer.drag"])
    precondition(down == [.touch(x:0.5,y:0.5,phase:.began)])
    let wait = try held.contact(["type":"computer.sleep","duration":1.2])
    precondition(wait == nil && held.dragStart != nil)
    let up = try held.contact(["type":"computer.release"])
    precondition(up == [.touch(x:0.5,y:0.5,phase:.ended)] && held.dragStart == nil)
}
_ = try held.contact(["type":"computer.drag"])
let moves = try held.contact(["type":"computer.move","x":540.0,"y":1200.0])!
precondition(moves.count > 1 && moves.last == .touch(x:0.75,y:0.8,phase:.moved))
precondition(held.isVerticalDrag)
guard case let .touch(_, penultimate, _) = moves[moves.count-2] else { fatalError() }
precondition(penultimate > 0.79 && penultimate < 0.8)
let drop = try held.contact(["type":"computer.release"])
precondition(!held.isVerticalDrag)
precondition(drop == [.touch(x:0.75,y:0.8,phase:.ended)])
do { _ = try held.contact(["type":"computer.release"]); fatalError() } catch {}
let raw = #"{"rate_limit":{"primary_window":{"used_percent":30,"limit_window_seconds":18000,"reset_at":12345}}}"#
let baseline = try JSONDecoder().decode(AccountUsage.self,from:Data(raw.utf8))
let usage = try JSONDecoder().decode(AccountUsage.self,from:Data(raw.replacingOccurrences(of:"30",with:"32").utf8))
precondition(usage.changes(since:baseline).first?.points == 2)
let reset = try JSONDecoder().decode(AccountUsage.self,from:Data(raw.replacingOccurrences(of:"12345",with:"56789").utf8))
precondition(usage.changes(since:reset).isEmpty)
var swipeCursor = GlideCursor(width:720,height:1500)
_ = try swipeCursor.decode(["type":"computer.move","x":36.0,"y":150.0])
_ = try swipeCursor.contact(["type":"computer.drag"])
let swipeMove = try swipeCursor.contact(["type":"computer.move","x":684.0,"y":1350.0])!
precondition(swipeMove.count == 12)
let swipeEnd = try swipeCursor.contact(["type":"computer.release"])
precondition(swipeEnd == [.touch(x:0.95,y:0.9,phase:.ended)])
var feedback = NavigationFeedback()
let lift = Date(timeIntervalSinceReferenceDate:100)
precondition(feedback.accepts(arrival:0,kind:"computer.click"))
feedback.began(at:lift)
precondition(!feedback.ready(previous:lift-0.1,frame:lift+0.7))
precondition(!feedback.ready(previous:lift+0.1,frame:lift+0.25))
precondition(!feedback.accepts(arrival:3,kind:"computer.drag"))
precondition(feedback.accepts(arrival:3,kind:"computer.inspect"))
precondition(feedback.ready(previous:lift+0.3,frame:lift+0.7))
feedback.published(at:4)
precondition(!feedback.accepts(arrival:3.9,kind:"computer.click"))
precondition(feedback.accepts(arrival:4.1,kind:"computer.drag"))
feedback.began(at:lift+2)
precondition(!feedback.accepts(arrival:6,kind:"computer.hotkey"))
feedback.began(at:lift+3,tap:true)
precondition(!feedback.ready(previous:lift+2.99,frame:lift+3.2))
precondition(!feedback.ready(previous:lift+3.01,frame:lift+3.09))
precondition(feedback.ready(previous:lift+3.01,frame:lift+3.15))
precondition(!feedback.accepts(arrival:8,kind:"computer.click"))
feedback.published(at:8.1)
precondition(!feedback.accepts(arrival:8,kind:"computer.click"))
precondition(feedback.accepts(arrival:8.2,kind:"computer.click"))
feedback.began(at:lift,tap:true,target:CGPoint(x:0.9,y:0.5))
precondition(!feedback.ready(previous:lift-0.1,frame:lift+0.19))
precondition(feedback.ready(previous:lift-0.1,frame:lift+0.19,switchChanged:true))
precondition(!feedback.ready(previous:lift-0.1,frame:lift+0.05,switchChanged:true))
feedback.began(at:lift,vertical:true)
precondition(feedback.canSample(previous:lift-0.1,frame:lift+0.15))
precondition(!feedback.ready(previous:lift-0.1,frame:lift+0.15))
precondition(feedback.ready(previous:lift+0.15,frame:lift+0.3))
precondition(!feedback.accepts(arrival:20,kind:"computer.click"))
// The end of a long task must be understood, with or without words.
for text in ["[done]","[done] Stopped"] {
    precondition(SessionNote.ink(["type":"computer.ink","ink":["tool":"text1","text":text]])?.kind == .done)
}
precondition(SessionNote.ink(["type":"computer.ink","ink":["tool":"text1","text":"[help]"]]) == nil)
// Swipes already on their way after a stop don't bring the reminders back.
var halted = AutoContinue()
for i in 0..<60 { halted.acted(at:Double(i)) }
halted.spoke()
for i in 60..<66 { halted.acted(at:Double(i)) }
precondition(!halted.due(at:78,clear:true) && !halted.due(at:300,clear:true))
// Speech from the person ends the reminders while only leftover swipes arrive.
func worked(_ times: [Double]) -> AutoContinue { var a = AutoContinue(); for t in times { a.acted(at:t) }; return a }
let minute = (0..<60).map(Double.init)
var spokenStop = worked(minute)
spokenStop.listened(at:60)
for i in 0..<6 { spokenStop.acted(at:60.2+Double(i)*0.3) }
precondition(!spokenStop.due(at:200,clear:true))
// The service also reports speech during normal play. Work that goes on isn't a stop.
var playing = worked(minute)
playing.listened(at:60)
for t in [60.4,62.4,62.5,62.6,63.6,63.7] { playing.acted(at:t) }
precondition(!playing.due(at:71,clear:true) && playing.due(at:71.8,clear:true))
playing.listened(at:73); playing.listened(at:74) // Its own reminder, reported twice.
precondition(playing.due(at:77,clear:true))
// After a stop or an answer, a few inputs change nothing, but real work counts again.
var restarted = worked(minute)
restarted.spoke()
for i in 0..<9 { restarted.acted(at:70+Double(i)) }
precondition(!restarted.due(at:300,clear:true))
restarted.acted(at:301)
precondition(restarted.due(at:309,clear:true))
// Ask only after a long stretch, never over a question, and less often if ignored.
var going = AutoContinue()
for i in 0..<29 { going.acted(at:Double(i)) }
going.listened(at:28.5)
precondition(!going.due(at:100,clear:true)) // A short task.
going = worked((0..<30).map(Double.init))
precondition(!going.due(at:36,clear:true) && !going.due(at:37,clear:false) && going.due(at:37,clear:true))
precondition(going.attempt == 0 && !going.due(at:41,clear:true) && going.due(at:42,clear:true) && going.attempt == 1)
precondition(going.due(at:48,clear:true) && !going.ignored && !going.due(at:59,clear:true) && going.due(at:60,clear:true) && going.ignored)
precondition(going.due(at:90,clear:true) && !going.due(at:149,clear:true) && going.due(at:150,clear:true) && !going.due(at:5000,clear:true))
for i in 0..<10 { going.acted(at:6000+Double(i)) }
going.heard(at:6015)
precondition(!going.ignored && !going.due(at:6022,clear:true) && going.due(at:6023,clear:true)) // Progress labels count as life.
going.spoke()
precondition(!going.due(at:9000,clear:true)) // Perhaps a question.
going.acted(at:9001)
precondition(!going.due(at:9100,clear:true))
// A card game: declared at once, few inputs, waits between turns, game sounds taken for speech.
var cards = AutoContinue()
cards.began(at:0)
for i in 1...6 { cards.worked(at:Double(i)*3) }
precondition(!cards.due(at:25,clear:true) && cards.due(at:26,clear:true) && cards.due(at:31,clear:true))
cards.acted(at:33)
precondition(!cards.due(at:40,clear:true) && cards.due(at:41,clear:true)) // One move restarts the count.
cards.acted(at:43); cards.listened(at:60)
precondition(!cards.due(at:79,clear:true) && cards.due(at:80,clear:true))
cards.acted(at:82); cards.spoke() // A question waits for as long as it takes, then play goes on.
precondition(!cards.due(at:500,clear:true))
cards.acted(at:501)
precondition(cards.due(at:509,clear:true))
cards.acted(at:511); cards.listened(at:512); cards.ended() // The person said stop.
cards.acted(at:512.5); cards.worked(at:514)
precondition(!cards.due(at:600,clear:true) && !cards.due(at:5000,clear:true))
var thinker = AutoContinue()
thinker.patience = 6
thinker.began(at:0)
precondition(!thinker.due(at:13,clear:true) && thinker.due(at:14,clear:true))
let ongoing: [String:Any] = ["type":"computer.text","text":"[[skydive:ongoing]]"]
precondition(GlideCursor.requestsOngoing(ongoing) && !GlideCursor.permitsCarCommand(ongoing))
for other in [["type":"computer.text","text":"[[skydive:ongoing]] now"],["type":"computer.ink","text":"[[skydive:ongoing]]"],["type":"computer.text","text":"ongoing"]] {
    precondition(!GlideCursor.requestsOngoing(other))
}
// After a refusal, the rest of the run is refused too, however late it arrives.
var cut = NavigationFeedback()
cut.began(at:Date(),tap:true); cut.published(at:10)
precondition(cut.unseen(arrival:10.2) && !cut.unseen(arrival:10.3) && cut.accepts(arrival:10.3,kind:"computer.click"))
cut.refused(at:10.3)
precondition(!cut.accepts(arrival:10.6,kind:"computer.click") && cut.accepts(arrival:10.7,kind:"computer.click"))
// A run of taps: nothing before the first tap, no other input, not during a hold or a halt, and none after a refusal.
var run = TapChain()
precondition(!run.permits(kind:"computer.click",holding:false,halted:false))
run.tapped(queued:false)
precondition(!run.running && run.permits(kind:"computer.click",holding:false,halted:false) && run.permits(kind:"computer.move",holding:false,halted:false))
precondition(!run.permits(kind:"computer.click",holding:true,halted:false) && !run.permits(kind:"computer.click",holding:false,halted:true))
for kind in ["computer.text","computer.press","computer.scroll","computer.drag","computer.release","computer.hotkey"] {
    precondition(!run.permits(kind:kind,holding:false,halted:false))
}
run.tapped(queued:true); precondition(run.running && run.count == 2)
run.end(); precondition(!run.permits(kind:"computer.click",holding:false,halted:false))
run.tapped(queued:false); for _ in 0..<29 { run.tapped(queued:true) }
precondition(!run.permits(kind:"computer.click",holding:false,halted:false))
func waiting(_ types: [String], op: String = "ready") -> CommandQueue.Kind {
    CommandQueue.kind(try! JSONSerialization.data(withJSONObject:["type":"computer.commands","updates":types.map { ["op":op,"command_id":"a","command":["type":$0]] as [String:Any] }]))
}
precondition(waiting(["computer.move","computer.click"]) == .taps && waiting(["computer.move"]) == .other)
precondition(waiting(["computer.click","computer.text"]) == .other && waiting(["computer.click"],op:"started") == .silent)
precondition(waiting(["computer.click","computer.confirm"]) == .halt && waiting(["computer.hangup"]) == .halt)
for type in ["computer.safety.started","error","session.closed"] { precondition(CommandQueue.kind(Data("{\"type\":\"\(type)\"}".utf8)) == .halt) }
let queue = CommandQueue()
precondition(!queue.tapIsNext && !queue.halted)
queue.add(.silent); queue.add(.taps); queue.add(.halt)
precondition(queue.tapIsNext && queue.halted)
queue.took(); queue.took()
precondition(!queue.tapIsNext && queue.halted)
// A decision made during a wait ends it. One sent along with the wait doesn't.
let pausing = CommandQueue()
precondition(!pausing.overtakes(waitBegan:100))
pausing.add(.taps,at:99.9); pausing.add(.other,at:100.4); pausing.add(.silent,at:101)
precondition(!pausing.overtakes(waitBegan:100))
pausing.add(.taps,at:100.6)
precondition(pausing.overtakes(waitBegan:100) && !pausing.overtakes(waitBegan:100.3))
queue.took(); queue.took(); precondition(!queue.halted)
// Recorded frames: a settled view goes at once, anything else after 0.4 s.
feedback.instant = true
feedback.began(at:lift,tap:true,target:CGPoint(x:0.5,y:0.5))
precondition(!feedback.canSample(previous:lift-0.1,frame:lift+0.02) && feedback.canSample(previous:lift-0.1,frame:lift+0.05))
precondition(!feedback.ready(previous:lift+0.05,frame:lift+0.1,settled:true))
precondition(!feedback.ready(previous:lift+0.1,frame:lift+0.25))
precondition(feedback.ready(previous:lift+0.1,frame:lift+0.25,settled:true))
precondition(feedback.ready(previous:lift+0.35,frame:lift+0.41))
precondition(feedback.ready(previous:lift+0.1,frame:lift+0.16,chained:true) && !feedback.ready(previous:lift+0.1,frame:lift+0.14,chained:true))
feedback.began(at:lift)
precondition(!feedback.ready(previous:lift+0.1,frame:lift+0.3,settled:true))
feedback.instant = false
feedback.began(at:lift,tap:true,target:CGPoint(x:0.5,y:0.5))
precondition(!feedback.ready(previous:lift-0.1,frame:lift+0.3,chained:true))
print("Post-tap frame and stale click rejection passed")
print("In-flight capture, page settling, queued gesture and fresh navigation checks passed")
print("Touch delivery and account window checks passed")
print("Command, handoff and listening screen checks passed")
var controlWait = ControlWait()
precondition(controlWait.update(.screen,now:0) == nil)
precondition(controlWait.update(.screen,now:1.49) == nil)
precondition(controlWait.update(.touch,now:1.5) == nil)
precondition(controlWait.update(.touch,now:3) == .touch)
precondition(controlWait.update(nil,now:3.01) == nil)
precondition(controlWait.update(.orientation,now:4) == nil)
precondition(controlWait.update(.orientation,now:5.5) == .orientation)
precondition(controlWait.update(nil,now:6) == nil)
print("Brief stalls, distinct control failures and immediate recovery passed")
var inboxItems = [SavedReply]()
let replyDir = URL(fileURLWithPath:CommandLine.arguments[1]).appending(path:"Replies")
let replyFile = replyDir.appending(path:"history.json")
let storage = ReplyStorage()
let firstTime = Date(timeIntervalSinceReferenceDate:1000)
let firstReply = SavedReply(id:UUID(),date:firstTime,note:long)
for kind in [SessionNote.Kind.done,.help,.reply,.progress] {
    let note = SessionNote(kind,"Example")!
    let hides = kind == .reply || kind == .help
    precondition(note.needsAlert == (kind != .progress) && note.hidesPreview == hides)
    precondition(note.islandPreview(hidden:false).text == "Example")
    precondition(note.islandPreview(hidden:true).text == (hides ? "Message" : "Example"))
}
precondition(long.islandPreview(hidden:false).text.utf8.count <= 240)
ReplyPipeline.receive(firstReply,into:&inboxItems,persist:{storage.saveAsync($0,to:replyFile)})
ReplyPipeline.receive(firstReply,into:&inboxItems,persist:{_ in fatalError("Same ID persisted twice")})
let repeated = SavedReply(id:UUID(),date:firstTime+2,note:long)
ReplyPipeline.receive(repeated,into:&inboxItems,persist:{storage.saveAsync($0,to:replyFile)})
precondition(inboxItems.count == 2 && inboxItems.first?.note.text.utf8.count == 8000)
for i in 0..<30 {
    let entry = SavedReply(id:UUID(),date:firstTime+Double(50+i),note:SessionNote(.reply,"Reply \(i)")!)
    ReplyPipeline.receive(entry,into:&inboxItems,persist:{storage.saveAsync($0,to:replyFile)})
}
precondition(inboxItems.count == 30)
storage.drain()
let reloaded = try storage.load(from:replyFile)
precondition(reloaded == inboxItems)
try storage.clearSync(file:replyFile)
do { _ = try storage.load(from:replyFile); fatalError("Expected cleared file") } catch CocoaError.fileReadNoSuchFile {}
// Batch computer.ink lookahead coalescing.
let batchUpdates: [[String:Any]] = [
    ["op":"ready","command_id":"c1","command":["type":"computer.ink","tool":"text1","text":"Part 1"]],
    ["op":"ready","command_id":"c2","command":["type":"computer.ink","tool":"text1","text":"Dup"]],
    ["op":"ready","command_id":"c3","command":["type":"computer.ink","tool":"text1","text":"Part 2"]],
    ["op":"ready","command_id":"c4","command":["type":"computer.ink","tool":"text1","text":"[help] Blocked"]],
    ["op":"ready","command_id":"c5","command":["type":"computer.click","x":100.0,"y":200.0]]
]
let seenReceipts: [String:[String:Any]] = ["c2":["command_id":"c2","status":"succeeded"]]
precondition(ReplyPipeline.nextInkCoalesces(in:batchUpdates,after:0,receipts:seenReceipts,allowed:true))
precondition(!ReplyPipeline.nextInkCoalesces(in:batchUpdates,after:0,receipts:seenReceipts,allowed:false))
precondition(!ReplyPipeline.nextInkCoalesces(in:batchUpdates,after:2,receipts:seenReceipts,allowed:true))
precondition(!ReplyPipeline.nextInkCoalesces(in:batchUpdates,after:3,receipts:seenReceipts,allowed:true))
// Off-main-actor fast-path classification for pure reply / label messages.
let pureInkJSON = Data(#"{"type":"computer.commands","updates":[{"op":"ready","command_id":"r1","command":{"type":"computer.ink","tool":"text1","text":"Part A"}},{"op":"ready","command_id":"r2","command":{"type":"computer.ink","tool":"text","text":"Part B"}},{"op":"ready","command_id":"r3","command":{"type":"computer.annotations.clear"}}]}"#.utf8)
guard case .inkBatch(let fastCmds) = ReplyPipeline.extractFastFeedback(from:pureInkJSON) else { fatalError("Expected fast ink batch") }
precondition(fastCmds.count == 3 && fastCmds[0].note?.text == "Part A" && fastCmds[1].note?.text == "Part B" && fastCmds[2].isClear)
precondition(ReplyPipeline.nextInkCommandCoalesces(in:fastCmds,after:0,receipts:[:],allowed:true))
precondition(!ReplyPipeline.nextInkCommandCoalesces(in:fastCmds,after:1,receipts:[:],allowed:true))
let mixedJSON = Data(#"{"type":"computer.commands","updates":[{"op":"ready","command_id":"m1","command":{"type":"computer.click","x":100.0,"y":200.0}},{"op":"ready","command_id":"m2","command":{"type":"computer.ink","tool":"text1","text":"Done"}}]}"#.utf8)
precondition(ReplyPipeline.extractFastFeedback(from:mixedJSON) == nil)
let labelJSON = Data(#"{"type":"computer.label.updated","title":"Thinking…"}"#.utf8)
guard case .label(let fastLabel) = ReplyPipeline.extractFastFeedback(from:labelJSON) else { fatalError("Expected fast label") }
precondition(fastLabel.kind == .progress && fastLabel.text == "Thinking…")
let blankLabelJSON = Data(#"{"type":"computer.label.updated","title":"   "}"#.utf8)
precondition(ReplyPipeline.extractFastFeedback(from:blankLabelJSON) == .ignore)
let safetyJSON = Data(#"{"type":"computer.safety.started"}"#.utf8)
precondition(ReplyPipeline.extractFastFeedback(from:safetyJSON) == nil)
// Reply & help protection against annotations.clear, progress labels, stale local hints, and .done suppression.
let replyNote = SessionNote(.reply,"72 degrees")!
let doneNote = SessionNote(.done,"Went to home screen")!
let helpNote = SessionNote(.help,"Unlock iPhone")!
let progressNote = SessionNote(.progress,"Working…")!
precondition(!ReplyPipeline.shouldClearNote(replyNote))
precondition(!ReplyPipeline.shouldClearNote(helpNote))
precondition(ReplyPipeline.shouldClearNote(progressNote))
precondition(ReplyPipeline.shouldIgnoreDisplay(incoming:doneNote,current:nil,isLocal:false,sinceLastServerReply:10))
precondition(!ReplyPipeline.shouldIgnoreDisplay(incoming:doneNote,current:nil,isLocal:true,sinceLastServerReply:10))
precondition(ReplyPipeline.shouldIgnoreDisplay(incoming:progressNote,current:replyNote,isLocal:false,sinceLastServerReply:10))
precondition(ReplyPipeline.shouldIgnoreDisplay(incoming:progressNote,current:helpNote,isLocal:false,sinceLastServerReply:10))
precondition(ReplyPipeline.shouldIgnoreDisplay(incoming:helpNote,current:replyNote,isLocal:true,sinceLastServerReply:1.5))
precondition(!ReplyPipeline.shouldIgnoreDisplay(incoming:helpNote,current:replyNote,isLocal:false,sinceLastServerReply:1.5))
precondition(!ReplyPipeline.shouldIgnoreDisplay(incoming:replyNote,current:helpNote,isLocal:false,sinceLastServerReply:0.5))
// IslandDispatchState priority preemption, foreground budget conservation, and post-alert hold.
var dispatch = IslandDispatchState()
precondition(!dispatch.canPublishWaveform(now:10,feedback:nil,sharingActive:true))
dispatch.setBackgrounded(true)
precondition(dispatch.canPublishWaveform(now:10,feedback:nil,sharingActive:true))
let wavePlan = dispatch.scheduleNonAlert()
precondition(wavePlan.startLoop && !dispatch.canPublishWaveform(now:10.04,feedback:nil,sharingActive:true))
let replyPlan = dispatch.enqueueReply(replyNote,hidden:false,now:10.05)
precondition(replyPlan.preemptNonAlert && replyPlan.startLoop && replyPlan.generation != wavePlan.generation)
precondition(!dispatch.canPublishWaveform(now:10.06,feedback:replyNote,sharingActive:true))
precondition(!dispatch.canPublishActionTurn(now:10.06,feedback:replyNote))
let secondQueued = dispatch.enqueueReply(helpNote,hidden:false,now:10.06)
precondition(!secondQueued.preemptNonAlert && !secondQueued.startLoop)
precondition(dispatch.takeNextReply()?.note == helpNote)
dispatch.didFinishAlert(now:10.08)
dispatch.finishLoop(generation:replyPlan.generation)
precondition(!dispatch.canPublishWaveform(now:12.0,feedback:nil,sharingActive:true))
precondition(dispatch.canPublishWaveform(now:15.0,feedback:nil,sharingActive:true))
// An expanded alert covers the top of the screen until iOS collapses it.
precondition(IslandDispatchState().expandedUntil < 0 && abs(dispatch.expandedUntil-16.58) < 0.001)
dispatch.clearAlertState()
precondition(abs(dispatch.expandedUntil-16.58) < 0.001) // A later update doesn't collapse it.
precondition(IslandDispatchState.covers(CGPoint(x:0.5,y:0.12),landscape:false) && !IslandDispatchState.covers(CGPoint(x:0.5,y:0.25),landscape:false))
precondition(IslandDispatchState.covers(CGPoint(x:0.5,y:0.2),landscape:true) && !IslandDispatchState.covers(CGPoint(x:0.07,y:0.1),landscape:true))
var ended = dispatch
ended.resetSession()
precondition(ended.expandedUntil < 0)
dispatch.finishLoop(generation:wavePlan.generation) // Stale generation is ignored.
// CarPlay screen: fixed titles while driving, a way out of every state, no replies.
func car(_ change:(inout CarPlayScreen.Status) -> Void) -> CarPlayScreen {
    var status = CarPlayScreen.Status(active:true,connected:true,audioReady:true)
    change(&status)
    return CarPlayScreen(status)
}
precondition(CarPlayScreen(.init()).stage == .ready && CarPlayScreen(.init()).actions == [.start])
precondition(CarPlayScreen(.init(starting:true,problem:"old")).stage == .connecting)
precondition(CarPlayScreen(.init(starting:true,wait:"Turn it off")).detail == "Turn it off")
precondition(CarPlayScreen(.init(starting:true,wait:"Turn it off")).actions == [.stop])
precondition(CarPlayScreen(.init(wait:"old")).stage == .ready)
precondition(CarPlayScreen(.init(problem:"No Wi-Fi")).detail == "No Wi-Fi")
precondition(CarPlayScreen(.init(problem:"No Wi-Fi")).actions == [.start])
precondition(car { $0.connected = false }.actions == [.stop])
precondition(car { $0.audioReady = false }.stage == .connecting)
precondition(car { _ in }.stage == .listening && car { $0.note = .reply } == car { _ in })
precondition(car { $0.note = .progress }.stage == .working)
precondition(car { $0.note = .help }.stage == .attention)
precondition(car { $0.paused = true; $0.audioReady = false }.actions == [.resume,.stop])
precondition(car { $0.paused = true; $0.issue = .interrupted }.detail == ControlIssue.interrupted.title)
precondition(car { $0.paused = true }.paused && !car { $0.issue = .carPlay }.paused)
precondition(car { $0.issue = .carPlay }.actions == [.stop])
for stage in CarPlayScreen.Stage.allCases {
    precondition(CarPlayScreen.actions(for:stage).contains(.stop) == (stage != .ready))
}
print("CarPlay screen states passed")
@MainActor func gesture(_ words:String) -> TouchGesture? {
    let command: [String:Any] = ["type":"computer.text","text":"[[skydive:\(words)]]"]
    precondition(TouchGesture.requested(command) && !GlideCursor.permitsCarCommand(command))
    precondition(!GlideCursor.permitsCommand(command,outsideApp:false) && GlideCursor.pastes(command) == nil)
    rejected(command) // Never typed, even if nothing handles it.
    return TouchGesture(command,width:720,height:1560)
}
func spread(_ step:[CGPoint?]) -> Double { hypot((step[1]!.x-step[0]!.x)*720,(step[1]!.y-step[0]!.y)*1560) }
let zoomIn = gesture("zoom in 360 700")!.steps, zoomOut = gesture("zoom out 360 700")!.steps
precondition(spread(zoomIn.last!) > 3*spread(zoomIn[0]) && spread(zoomOut[0]) > 3*spread(zoomOut.last!))
let turn = gesture("rotate 90 360 700")!.steps
precondition(turn.allSatisfy { abs(spread($0)-spread(turn[0])) < 0.001 })
precondition(turn[0][1]!.x > 0.6 && abs(turn.last![1]!.x-0.5) < 0.001 && turn.last![1]!.y > turn[0][1]!.y) // Clockwise.
precondition(gesture("rotate -90 360 700")!.steps.last![1]!.y < turn[0][1]!.y)
let pan = gesture("pan2 360 900 360 500")!.steps
precondition(pan.allSatisfy { $0[0]!.y == $0[1]!.y && abs(spread($0)-spread(pan[0])) < 0.001 } && pan.last![0]!.y < pan[0][0]!.y)
let hold = gesture("hold 80 1100 tap 360 1200")!.steps
precondition(hold.allSatisfy { $0[0] == hold[0][0] } && hold[0][1] == nil && hold.last![1] == nil && hold.contains { $0[1] != nil })
// Every finger stays on the screen, also near its edges.
for x in stride(from:0,through:719,by:40) { for y in stride(from:0,through:1559,by:60) {
    for words in ["zoom in \(x) \(y)","zoom out \(x) \(y)","rotate 180 \(x) \(y)","pan2 \(x) \(y) 360 700","hold \(x) \(y) tap 360 700"] {
        for finger in (gesture(words)?.steps ?? []).joined().compactMap({ $0 }) {
            precondition((0.039...0.961).contains(finger.x) && (0.054...0.951).contains(finger.y))
        }
    }
} }
for words in ["zoom","zoom in","zoom up 360 700","zoom in 360 700 1","zoom in 360 abc","zoom in nan 700","zoom in 360 5","rotate 5 360 700",
              "rotate 270 360 700","rotate 90 10 700","pan2 360 700 360 700","hold 80 1100 360 1200","hold 80 1100 tap 82 1100","hold 80 1100 tap 9999 1200"] {
    precondition(gesture(words) == nil)
}
for other in [["type":"computer.text","text":"[[skydive:zoom in 360 700]] now"],["type":"computer.text","text":"zoom in 360 700"],
              ["type":"computer.ink","text":"[[skydive:zoom in 360 700]]"],["type":"computer.text","text":"[[skydive:maps]]"],
              ["type":"computer.text","text":"[[skydive:zoom in 360 700]]","modifiers":["cmd"]]] as [[String:Any]] {
    precondition(!TouchGesture.requested(other))
}
let taps = gesture("taps 360 300 660 420")!.steps
let firstUp = taps.firstIndex { $0[0] == nil }!, secondDown = taps.lastIndex { $0[0] == nil }!
precondition(taps[0][0] == CGPoint(x:360.0/720,y:300.0/1560) && taps.last![0] == CGPoint(x:660.0/720,y:420.0/1560))
precondition((45...65).contains(secondDown-firstUp) && taps.allSatisfy { $0[1] == nil }) // One finger. Not a double tap.
for words in ["taps 360 300","taps 360 300 362 301","taps 360 300 9999 420","taps 360 300 660 420 1"] { precondition(gesture(words) == nil) }
print("Two-finger gestures passed")
func limited(_ event:[String:Any]) -> Bool { SessionNote.rateLimited(event) }
precondition(limited(["type":"error","error":["code":"rate_limit_exceeded"]]) && limited(["type":"error","error":["type":"rate_limit_error"]]))
precondition(!limited(["type":"error","error":["code":"server_error"]]) && !limited(["type":"session.closed","code":"rate_limit_exceeded"]))
precondition(!limited(["type":"error","error":["code":"insufficient_quota","type":"rate_limit_error"]]))
precondition(SessionNote.serviceMessage(["error":["message":" Try again\n in 20s. "]]) == "Try again in 20s.")
precondition(SessionNote.serviceMessage(["error":["code":"x"]]) == nil && SessionNote.serviceMessage(["message":String(repeating:"a",count:900)])!.utf8.count <= 240)
print("Rate limits passed")
// Landscape uses the same scale with the sides swapped, and its own axes.
var side = GlideCursor(screen:CGSize(width:2868,height:1320),car:false)
let tall = GlideCursor(screen:CGSize(width:1320,height:2868),car:false)
precondition(side.width == tall.height && side.height == tall.width && side.height == 720)
let wideTap = try side.decode(["type":"computer.click","x":Double(side.width)*0.75,"y":180.0])
let cornerTap = try side.decode(["type":"computer.click","x":40.0,"y":20.0]) // Games put buttons there.
precondition(TouchGesture(["type":"computer.text","text":"[[skydive:taps 782 360 60 60]]"],width:side.width,height:side.height) != nil) // Back button.
precondition(wideTap == .tap(x:0.75,y:0.25) && cornerTap != nil)
for (x,y) in [(40.0,5.0),(40.0,715.0),(40.0,900.0),(1600.0,300.0)] {
    do { _ = try side.decode(["type":"computer.click","x":x,"y":y]); fatalError("Outside the landscape screen") } catch {}
}
for words in ["zoom in 780 360","zoom out 780 360","rotate 180 780 360","pan2 780 600 780 200","hold 200 600 tap 1400 600"] {
    let steps = TouchGesture(["type":"computer.text","text":"[[skydive:\(words)]]"],width:side.width,height:side.height)!.steps
    precondition(steps.joined().compactMap { $0 }.allSatisfy { (0.039...0.961).contains($0.x) && (0.019...0.961).contains($0.y) })
}
print("Landscape control passed")
print("Island routing, privacy, repeated answers, async storage, fast-path dispatch and priority scheduling passed")
SWIFT
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse -Xlinker -rpath -Xlinker "$tmp" Examples/SharedBrand/SessionNote.swift Examples/CellUseDemo/{GlideAccount,AccountUsage,GlideCommands,TouchGesture,BrowserLogin,ReplyPipeline,CarPlayScreen}.swift "$tmp/main.swift" -o "$tmp/check"
"$tmp/check" "$tmp/reply-store"
