#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
swiftc -swift-version 6 -emit-module -emit-library -module-name CellUse Sources/CellUse/*.swift -o "$tmp/libCellUse.dylib" -emit-module-path "$tmp/CellUse.swiftmodule"
cat >"$tmp/main.swift" <<'SWIFT'
import Foundation
import CellUse
precondition(GlideCommand.local("Scroll down.") == .swipe(fromX:0.5,fromY:0.73,toX:0.5,toY:1.05-0.73,duration:0.5))
precondition(GlideCommand.local("TYPE Hello") == .typeText("Hello"))
precondition(GlideCommand.local("Type " + String(repeating:"x",count:33)) == nil)
precondition(GlideCommand.local("send email") == nil)
precondition(GlideCommand.local("向下滚动。") == GlideCommand.local("Scroll down"))
precondition(GlideCommand.local("向上滚动") == GlideCommand.local("Scroll up"))
precondition(GlideCommand.local("输入 Hello") == .typeText("Hello") && GlideCommand.local("输入Hello") == .typeText("Hello"))
precondition(GlideCommand.local("输入你好") == nil && GlideCommand.local("输入") == nil)
precondition(LabelAgent.label("点按 通用") == "通用" && LabelAgent.label("轻点通用。") == "通用" && LabelAgent.label("点击 Wi-Fi") == "wi-fi")
precondition(LabelAgent.label("点按") == nil && LabelAgent.label("打开通用") == nil && LabelAgent.label("Tap General") == "general")
func parse(_ json: String) -> PhoneAction? {
    try? JSONDecoder().decode(GlideAgent.Reply.self, from: Data(json.utf8)).validated()
}
precondition(parse(#"{"action":"tap","x":0.2,"y":0.4}"#) == .tap(x:0.2,y:0.4))
precondition(parse(#"{"action":"tap","x":1.2,"y":0.4}"#) == nil)
precondition(parse(#"{"action":"tap"}"#) == nil)
precondition(parse(#"{"action":"submit"}"#) == nil)
precondition(parse(#"{"action":"type","text":"abc\n"}"#) == nil)
precondition(parse(#"{"action":"finish"}"#) == .finish)
import AppKit
func sample(_ labels: [String]) throws -> PhoneObservation {
    let image = NSImage(size: NSSize(width: 600, height: 1000))
    image.lockFocus()
    NSColor.white.setFill()
    NSRect(x: 0, y: 0, width: 600, height: 1000).fill()
    for (i, text) in labels.enumerated() {
        (text as NSString).draw(at: CGPoint(x:100,y:700-i*200), withAttributes:[.font:NSFont.systemFont(ofSize:48),.foregroundColor:NSColor.black])
    }
    image.unlockFocus()
    let png = NSBitmapImageRep(data:image.tiffRepresentation!)!.representation(using:.png, properties:[:])!
    return PhoneObservation(frame:PhoneFrame(runID:UUID(),width:600,height:1000,capturedAt:0),screenshotPNG:png,decisionIndex:0,acceptedTapCount:0)
}
let agent = LabelAgent(target:"general")
let single = try await agent.nextAction(for: sample(["General","Accessibility"]))
guard case .tap(let x,let y) = single.action, (0.2...0.4).contains(x), (0.2...0.35).contains(y) else { fatalError("Unexpected OCR coordinates") }
let duplicate = try await agent.nextAction(for: sample(["General","General"]))
precondition(duplicate.action == .finish)
let missing = try await agent.nextAction(for: sample(["Music"]))
precondition(missing.action == .finish)
let chinese = LabelAgent(target:"通用")
let found = try await chinese.nextAction(for: sample(["通用","辅助功能"]))
guard case .tap(let cx,let cy) = found.action, (0.15...0.4).contains(cx), (0.2...0.35).contains(cy) else { fatalError("Chinese label not found") }
let repeated = try await chinese.nextAction(for: sample(["通用","通用"]))
precondition(repeated.action == .finish)
let absent = try await chinese.nextAction(for: sample(["辅助功能"]))
precondition(absent.action == .finish)
print("English and Chinese Glide checks passed")
SWIFT
swiftc -swift-version 6 -I "$tmp" -L "$tmp" -lCellUse -Xlinker -rpath -Xlinker "$tmp" Examples/CellUseDemo/GlideAgent.swift "$tmp/main.swift" -o "$tmp/check"
"$tmp/check"
