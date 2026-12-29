#!/bin/bash
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/check.swift" <<'SWIFT'
import CoreGraphics
import CoreVideo
import Foundation

@main struct Test {
    static func picture(_ change:Bool, row:Int = 0, status:Bool = false, green:Bool = false) -> CGImage {
        let c = CGContext(data:nil,width:64,height:128,bitsPerComponent:8,bytesPerRow:256,
                          space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(gray:0.5,alpha:1))
        c.fill(CGRect(x:0,y:0,width:64,height:128))
        if green {
            c.setFillColor(CGColor(red:0.1,green:0.85,blue:0.1,alpha:1))
            c.fill(CGRect(x:52,y:62,width:9,height:4))
        }
        if row > 0 {
            c.setFillColor(CGColor(gray:1,alpha:1))
            c.fill(CGRect(x:4,y:row,width:20,height:8))
        }
        if status {
            c.setFillColor(CGColor(gray:1,alpha:1))
            c.fill(CGRect(x:12,y:126,width:14,height:2))
        }
        if change {
            c.setFillColor(CGColor(gray:1,alpha:1))
            c.fill(CGRect(x:42,y:78,width:1,height:1))
        }
        return c.makeImage()!
    }
    static func main() async {
        let renderer = SkydiveRenderer(width:64,height:128)
        let t = Date()
        var pacing = ScreenPacing()
        for i in 0..<3 {
            precondition(pacing.shouldRender(t+Double(i)*0.15,urgent:false))
            pacing.rendered(duplicate:true)
        }
        precondition(!pacing.shouldRender(t+0.5,urgent:false))
        precondition(pacing.shouldRender(t+0.5,urgent:true))
        pacing.rendered(duplicate:false)
        precondition(pacing.shouldRender(t+0.65,urgent:false))
        let first = await renderer.prepare(picture(false),time:t,compareWith:nil)
        precondition(first?.duplicate == false)
        let repeatFrame = await renderer.prepare(picture(false),time:t+0.1,compareWith:t)
        precondition(repeatFrame?.duplicate == true)
        let status = await renderer.prepare(picture(false,status:true),time:t+0.15,compareWith:t)
        precondition(status?.duplicate == true)
        let changed = await renderer.prepare(picture(true),time:t+0.2,compareWith:t)
        precondition(changed?.duplicate == false)
        let forced = await renderer.prepare(picture(true),time:t+0.3,compareWith:nil)
        precondition(forced?.duplicate == false)
        let stale = await renderer.prepare(picture(true),time:t+0.4,compareWith:t)
        precondition(stale?.duplicate == false)
        let lift = t+1
        for (delay,row,expected) in [(0.4,30,true),(0.45,30,true),(0.7,50,true),(1.0,50,false),(2.1,60,false)] {
            let frame = await renderer.prepare(picture(false,row:row),time:lift+delay,compareWith:nil,scrollEnded:lift)
            precondition(frame?.moving == expected)
            precondition(frame?.settleLimitReached == (delay >= 2))
        }
        let secondLift = t+3
        for (delay,row,expected) in [(0.13,0,true),(0.27,50,true),(0.45,0,false),(0.61,50,false),(0.8,80,true)] {
            let frame = await renderer.prepare(picture(false,row:row),time:secondLift+delay,compareWith:nil,scrollEnded:secondLift)
            precondition(frame?.moving == expected && frame?.settleLimitReached == false)
        }
        let tick = t+5
        _ = await renderer.prepare(picture(false),time:tick,compareWith:nil)
        let point = CGPoint(x:0.88,y:0.5)
        let toggle = await renderer.prepare(picture(false,green:true),time:tick+0.2,compareWith:nil,tapTarget:point,reference:tick)
        precondition(toggle?.switchChanged == true)
        let unchanged = await renderer.prepare(picture(false,green:true),time:tick+0.4,compareWith:nil,tapTarget:point,reference:tick+0.2)
        precondition(unchanged?.switchChanged == false)
        let shifted = await renderer.prepare(picture(false,row:20),time:tick+0.6,compareWith:nil,tapTarget:point,reference:tick+0.4)
        precondition(shifted?.switchChanged == false)
        let unrelated = await renderer.prepare(picture(false,row:20,green:true),time:tick+0.8,compareWith:nil,tapTarget:CGPoint(x:0.88,y:0.3),reference:tick+0.6)
        precondition(unrelated?.switchChanged == false)
        // Taps seen in recorded frames: (delay, first row, settled).
        func tap(_ at: Date, _ frames: [(Double,Int,Bool)], recorded: Bool = true, green: Bool = false) async {
            _ = await renderer.prepare(picture(false),time:at-0.1,compareWith:nil)
            for (delay,row,expected) in frames {
                let f = await renderer.prepare(picture(false,row:row),time:at+delay,compareWith:nil,
                    tapTarget:CGPoint(x:0.5,y:0.5),reference:at-0.1,tapEnded:at,recorded:recorded)
                precondition(f?.settled == expected,"\(delay) \(row)")
            }
        }
        // A small change, such as a highlighted row, must hold for 0.2 s.
        await tap(t+10,[(0.05,0,false),(0.11,40,false),(0.24,40,false),(0.32,40,true)])
        await tap(t+11,[(0.05,0,false),(0.15,0,false),(0.38,0,false)]) // No answer.
        await tap(t+12,[(0.05,20,false),(0.12,30,false),(0.24,40,false),(0.36,50,false)]) // Still moving.
        await tap(t+13,[(0.05,40,false),(0.3,40,false)],recorded:false)
        // A new screen goes after 0.12 s; a slow fade never counts as still.
        func gray(_ level: Double) -> CGImage {
            let c = CGContext(data:nil,width:64,height:128,bitsPerComponent:8,bytesPerRow:256,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(gray:level,alpha:1)); c.fill(CGRect(x:0,y:0,width:64,height:128))
            return c.makeImage()!
        }
        for (start,steps) in [(t+14,[(0.05,0.9,false),(0.11,0.9,false),(0.18,0.9,true)]),
                              (t+15,[(0.05,0.60,false),(0.11,0.64,false),(0.18,0.68,false),(0.24,0.72,false),(0.30,0.76,false)])] {
            _ = await renderer.prepare(picture(false),time:start-0.1,compareWith:nil)
            for (delay,level,expected) in steps {
                let f = await renderer.prepare(gray(level),time:start+delay,compareWith:nil,
                    tapTarget:CGPoint(x:0.5,y:0.5),reference:start-0.1,tapEnded:start,recorded:true)
                precondition(f?.settled == expected,"\(delay) \(level)")
            }
        }
        // A switch is still seen when an earlier frame was looked at first.
        let press = t+16
        _ = await renderer.prepare(picture(false),time:press-0.1,compareWith:nil)
        for (delay,green) in [(0.05,false),(0.15,true)] {
            let f = await renderer.prepare(picture(false,green:green),time:press+delay,compareWith:nil,
                tapTarget:point,reference:press-0.1,tapEnded:press,recorded:true)
            precondition(f?.switchChanged == green)
        }
        // A run of taps goes on while the layout and the next button stay the same.
        let run = SkydiveRenderer(width:64,height:128), key = CGPoint(x:0.5,y:0.5)
        func tapRun(_ image: CGImage, _ at: Date, chained: Bool) async -> PreparedScreen? {
            await run.prepare(image,time:at+0.15,compareWith:nil,tapTarget:key,reference:at-0.1,tapEnded:at,recorded:true,chained:chained)
        }
        let noAnchor = await run.holds(picture(false),at:key)
        precondition(!noAnchor)
        _ = await run.prepare(picture(false),time:t+29.9,compareWith:nil)
        let one = await tapRun(picture(false,row:100),t+30,chained:false)
        precondition(one?.kept == true)
        let two = await tapRun(picture(true,row:100),t+30.25,chained:true)
        precondition(two?.kept == true)
        var holds = await run.holds(picture(true,row:100),at:key); precondition(holds)
        // Something new under the next tap, or a new screen.
        holds = await run.holds(picture(false,row:100,green:true),at:CGPoint(x:0.88,y:0.5)); precondition(!holds)
        holds = await run.holds(gray(0.9),at:key); precondition(!holds)
        let new = await tapRun(gray(0.9),t+30.5,chained:true)
        precondition(new?.kept == false)
        // The next run starts from the view it can see.
        _ = await run.prepare(gray(0.9),time:t+30.9,compareWith:nil)
        let again = await tapRun(gray(0.9),t+31,chained:false)
        precondition(again?.kept == true)
        print("Runs of taps, changed buttons and changed screens passed")
        // A video in the page holds a scroll for half a second, whole-page movement for one.
        let play = t+20
        for (delay,row,expected) in [(0.13,40,true),(0.27,60,true),(0.42,40,true),(0.56,60,false)] {
            let f = await renderer.prepare(picture(false,row:row),time:play+delay,compareWith:nil,scrollEnded:play,recorded:true)
            precondition(f?.moving == expected,"\(delay)")
        }
        let roll = t+22
        for (delay,row,expected) in [(0.13,12,true),(0.6,100,true),(0.8,12,true),(1.01,100,false)] {
            let f = await renderer.prepare(picture(false,row:row),time:roll+delay,compareWith:nil,scrollEnded:roll,recorded:true)
            precondition(f?.moving == expected,"\(delay)")
        }
        print("Settled taps, slow fades, highlights and playing videos passed")
        print("Local switch change, unchanged view, scroll and unrelated switch passed")
        print("Vertical scroll settling and animated content timeout passed")
        print("Frame pool, identical screen, single-pixel change, forced update and stale reference passed")
    }
}
SWIFT
swiftc -swift-version 6 Examples/CellUseDemo/SkydiveRenderer.swift "$tmp/check.swift" -o "$tmp/check"
"$tmp/check"
