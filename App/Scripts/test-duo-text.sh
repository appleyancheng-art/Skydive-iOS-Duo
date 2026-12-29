#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -emit-library -module-name CellUse Sources/CellUse/*.swift -o "$tmp/libCellUse.dylib" -emit-module-path "$tmp/CellUse.swiftmodule"
cat > "$tmp/check.swift" <<'SWIFT'
import Foundation
@main struct Check {
    @MainActor static func main() async throws {
        var checks = 0
        func ok(_ condition:Bool,_ line:Int = #line) {
            precondition(condition,"Unexpected result at line \(line)")
            checks += 1
        }
        typealias Body = [String:Any]
        func text(_ s:String) -> Body { ["type":"computer.text","text":s] }
        func key(_ s:String) -> Body { ["type":"computer.press","key":s] }
        func character(_ s:String) -> Body { ["type":"computer.press","character":s] }
        func plan(_ body:Body, _ paste:Bool=true, _ available:Bool=true) -> DuoText.Plan? {
            try? DuoText.plan(body,pasteEnabled:paste,available:available)
        }
        for value in ["你好","会议改到下午 3 点半，地址不变 👍","👨‍👩‍👧‍👦", "mañana!", "a\u{301}", "المكتب", "hello 世界", "👍🏽", String(repeating:"文",count:500)] {
            ok(plan(text(value)) == .paste(value))
            ok(plan(text(value),false) == nil)
            ok(plan(text(value),true,false) == nil)
        }
        for n in [1,31,32,33,500,501,3999,4000,4001] {
            let s = String(repeating:"a",count:n)
            ok(plan(text(s)) == (n <= 32 ? .keyboard(s) : (n <= 4000 ? .paste(s) : nil)))
            ok(plan(text(s),false) == (n <= 32 ? .keyboard(s) : nil))
            ok(plan(text(s),true,false) == (n <= 32 ? .keyboard(s) : nil))
        }
        let boundary = "a"+String(repeating:"\u{301}",count:7999)+"z"
        ok(boundary.utf8.count == 16000 && plan(text(boundary)) == .paste(boundary))
        ok(plan(text(boundary+"z")) == nil)
        for value in ["", "a\u{0}","\u{7f}","\u{85}","\u{202E}号", "\u{2067}a","\u{2028}", "a\u{2029}", "\u{200B}", "\u{200D}", "[[skydive:clock]]", " [[Skydive:maps]]", "[[skydive:test]]"] {
            ok(plan(text(value)) == nil)
        }
        ok(plan(character("王")) == .paste("王"))
        ok(plan(character("🙂")) == .paste("🙂"))
        ok(plan(character("n")) == .keyboard("n"))
        ok(plan(character("\n")) == .paste("\n"))
        ok(plan(character("中文")) == nil)
        for name in ["return","enter","Enter","RETURN"] {
            ok(DuoText.candidate(key(name)) && plan(key(name)) == .paste("\n"))
        }
        for name in ["f1","f5","home","tab","cmd+v","shift+enter"] {
            ok(!DuoText.candidate(key(name)) && plan(key(name)) == nil)
        }
        for kind in ["computer.ink","computer.hotkey","computer.confirm","computer.click"] {
            let cmd:Body = ["type":kind,"text":"x","key":"enter"]
            ok(!DuoText.candidate(cmd) && plan(cmd) == nil)
        }
        for body in [text("abc"),key("return"),character("q")] {
            for (name,v) in [("count",true as Any),("count",2),("count",1.5),("modifiers",["cmd"]),("modifiers",""),("keys",["return"]),("send",true)] {
                var wrong = body
                wrong[name] = v
                ok(plan(wrong) == nil)
            }
        }
        ok(plan(["type":"computer.press","key":"return","character":"y"]) == nil)
        ok(plan(["type":"computer.text","text":"中文","key":"enter"]) == nil)
        ok(plan(["type":"computer.press","key":"enter","count":1,"modifiers":[]]) == .paste("\n"))
        var draft = DuoText.Draft()
        ok(!draft.takeSubmission(enabled:true,count:1,arrival:11,now:11.1))
        draft.record(now:10)
        ok(!draft.takeSubmission(enabled:true,count:1,arrival:12,now:12.1))
        for t in [0,10,10.1,55.1,Double.nan] {
            draft.record(now:10)
            draft.question(arrival:t)
            ok(!draft.hasQuestion)
        }
        for (flag,count,arrival,now) in [(false,1,12.0,12.1),(true,2,12,12.1),(true,1,11.5,11.6),
                                        (true,1,12,14.1),(true,1,55.1,55.2),(true,1,12,11.1),
                                        (true,1,.nan,11.1),(true,1,12,.infinity)] {
            draft.record(now:10)
            draft.question(arrival:11)
            ok(draft.hasQuestion)
            ok(!draft.takeSubmission(enabled:flag,count:count,arrival:arrival,now:now))
            ok(!draft.recent(now:11))
        }
        draft.record(now:10)
        draft.question(arrival:11)
        draft.clear()
        ok(!draft.takeSubmission(enabled:true,count:1,arrival:12,now:12.1))
        draft.record(now:10)
        draft.question(arrival:11)
        draft.record(now:12)
        ok(!draft.takeSubmission(enabled:true,count:1,arrival:14,now:14.1))
        draft.record(now:10)
        draft.question(arrival:11)
        ok(draft.takeSubmission(enabled:true,count:1,arrival:12,now:12.1))
        ok(!draft.takeSubmission(enabled:true,count:1,arrival:13,now:13.1))
        // This is the actual command-to-key sender, including the previous
        // regression where enabling Unicode made every Spotlight query paste.
        for query in ["skydive84","Maps","tv","v","V","3.14","abc 123","A+b","weather","WeiXin","2026"] {
            for enabled in [false,true] {
                for available in [false,true] {
                    ok(plan(text(query),enabled,available) == .keyboard(query))
                }
            }
            let payload = try JSONSerialization.data(withJSONObject:text(query))
            let input = try JSONSerialization.jsonObject(with:payload) as! Body
            let route = try DuoText.plan(input,pasteEnabled:true,available:true)
            var keys = [DuoText.Stroke]()
            try await DuoText.perform(route,valid:{true},stage:{ _ in fatalError("Short search touched pasteboard") },
                                      stroke:{keys.append($0)})
            ok(keys == query.map { .character($0) })
        }
        var stoppedKeys = [DuoText.Stroke]()
        do {
            try await DuoText.perform(.keyboard("abc"),valid:{stoppedKeys.isEmpty},stage:{ _ in fatalError() },
                                      stroke:{stoppedKeys.append($0)})
            fatalError()
        } catch { ok(stoppedKeys == [.character("a"),.releaseKeys]) }
        do {
            try await DuoText.perform(.paste("short"),valid:{true},stage:{ _ in fatalError() },stroke:{ _ in fatalError() })
            fatalError()
        } catch DuoText.Problem.invalid { ok(true) }
        ok(DuoText.continuesKeyRun(character("s"),next:character("k")))
        for next in [key("return"),key("home"),character("😊"),text("next"),["type":"computer.click"]] {
            ok(!DuoText.continuesKeyRun(character("s"),next:next))
        }
        ok(!DuoText.continuesKeyRun(text("x"),next:character("y")))
        ok(!DuoText.continuesKeyRun(character("x"),next:nil))
        let sample = DuoText.sample
        for expected in [DuoText.searchSample,sample] {
            ok(DuoText.check(expected,expected:expected) == .exact)
            ok(DuoText.check("v",expected:expected) == .loneV)
            ok(DuoText.check("V",expected:expected) == .loneV)
            ok(DuoText.check(nil,expected:expected) == .missing)
            ok(DuoText.check("",expected:expected) == .missing)
            ok(DuoText.check(expected+"v",expected:expected) == .other)
        }
        ok(DuoText.check("v",expected:"v") == .exact)
        ok(DuoText.check("V",expected:"V") == .exact)
        ok(DuoText.check("é",expected:"e\u{301}") == .other)
        ok(plan(text(sample)) == .paste(sample))
        ok(plan(text(DuoText.searchSample)) == .keyboard(DuoText.searchSample))
        var log:[DuoText.Stroke] = []
        var stages = 0
        var valid = true
        try await DuoText.perform(.paste(sample),valid:{valid},stage:{ s in
            ok(s == sample); stages += 1
        },stroke:{log.append($0)})
        ok(stages == 1 && log == [.paste])
        try await DuoText.perform(.submit,valid:{valid},stage:{_ in fatalError()},stroke:{log.append($0)})
        ok(stages == 1 && log == [.paste,.submit])
        log.removeAll()
        for failure in [DuoText.Problem.mismatch, .unavailable, .expired] {
            do {
                try await DuoText.perform(.paste(sample),valid:{true},stage:{_ in throw failure},stroke:{ log.append($0) })
                fatalError()
            } catch let problem as DuoText.Problem { ok(problem == failure && log.isEmpty) }
        }
        do {
            try await DuoText.perform(.paste(sample),valid:{valid},stage:{_ in valid=false},stroke:{log.append($0)})
            fatalError()
        } catch DuoText.Problem.changed { ok(log.isEmpty) }
        do {
            try await DuoText.perform(.submit,valid:{false},stage:{ _ in fatalError() },stroke:{log.append($0)})
            fatalError()
        } catch DuoText.Problem.changed { ok(log.isEmpty) }
        do {
            try await DuoText.perform(.paste("ABC\u{00}"),valid:{true},stage:{ _ in fatalError() },stroke:{log.append($0)})
            fatalError()
        } catch DuoText.Problem.invalid { ok(log.isEmpty) }
        let cancelled = Task { @MainActor in
            try await DuoText.perform(.paste(sample),valid:{true},stage:{ _ in
                withUnsafeCurrentTask { $0?.cancel() }
            },stroke:{ _ in fatalError("Cancelled request emitted a key") })
        }
        do { try await cancelled.value; fatalError() } catch is CancellationError { ok(log.isEmpty) }
        for (a,b) in [("A\r\nB","A\nB"),("A\rB","A\nB"),("行1\n行2","行1\n行2"),("abc\t","abc\t"),("\n","\n")] {
            ok(plan(text(a)) == .paste(b))
            ok(plan(text(a),false) == nil)
        }
        for mode in ActionApproval.allCases {
            let rules=mode.rules
            ok(rules.contains("passwords or verification codes"))
            ok(rules.contains("Only the user's own spoken words"))
            ok(rules.contains("Never repeat"))
            ok(rules.contains("turned off approval requests") == (mode == .full))
            ok(rules.contains("Ask before sending any message") == (mode == .confirm))
        }
        ok(ActionApproval(stored:nil) == .confirm)
        ok(ActionApproval(stored:"invalid") == .confirm)
        ok(ActionApproval(stored:"full") == .full)
        for mode in ActionApproval.allCases {
            for enabled in [false,true] {
                for prompted in [false,true] {
                    for mic in [false,true] {
                        for count in [1,2] {
                            draft.record(now:10)
                            if prompted { draft.question(arrival:11) }
                            let allowed = mic && count == 1 && (mode != .confirm || (enabled && prompted))
                            ok(mode.authorizeSubmission(draft:&draft, enabled:enabled,micReady:mic,count:count,arrival:13,now:13.1) == allowed)
                            ok(!mode.authorizeSubmission(draft:&draft, enabled:true,micReady:true,count:1,arrival:13.2,now:13.3))
                        }
                    }
                }
            }
            for (arrival,now) in [(9.0,10.2),(11.0,13.2),(12.0,11.0),(100.0,100.1),(.nan,12)] {
                draft.record(now:10)
                draft.question(arrival:10.8)
                ok(!mode.authorizeSubmission(draft:&draft,enabled:true,micReady:true,count:1,arrival:arrival,now:now))
            }
        }
        print("Duo text: \(checks) checks passed (local fixtures only)")
    }
}
SWIFT
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse -Xlinker -rpath -Xlinker "$tmp" Examples/CellUseDemo/{DuoText,GlideAccount,AccountUsage,BrowserLogin}.swift "$tmp/check.swift" -o "$tmp/check"
"$tmp/check"
