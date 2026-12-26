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
        let duo = SkydiveRenderer(width:720,height:506)
        let source = CGContext(data:nil,width:2853,height:2007,bitsPerComponent:8,bytesPerRow:2853*4,
            space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
        source.setFillColor(CGColor(red:1,green:1,blue:1,alpha:1))
        source.fill(CGRect(x:0,y:0,width:1426,height:2007))
        source.setFillColor(CGColor(red:0,green:0,blue:0,alpha:1))
        source.fill(CGRect(x:1426,y:0,width:1427,height:2007))
        guard let screen = await duo.prepare(source.makeImage()!,time: Date(),compareWith:nil)
            else { fatalError("Failed to render wide frame") }
        let pixels = screen.buffer
        precondition(CVPixelBufferGetWidth(pixels)==720 && CVPixelBufferGetHeight(pixels)==506)
        precondition(CVPixelBufferLockBaseAddress(pixels,.readOnly) == kCVReturnSuccess)
        let row = CVPixelBufferGetBaseAddress(pixels)!.assumingMemoryBound(to:UInt8.self) + CVPixelBufferGetBytesPerRow(pixels)*253
        precondition(row[180*4] > 240 && row[540*4] < 16)
        CVPixelBufferUnlockBaseAddress(pixels,.readOnly)
        print("Duo 2853x2007 to 720x506 wide frame content and orientation passed")
        // The moving labels consume less than 1% of a Duo image. Check
        // that movement in the targeted sidebar still delays publication.
        func labels(_ delta: Int) -> CGImage {
            let c = CGContext(data:nil,width:720,height:506,bitsPerComponent:8,bytesPerRow:720*4,
                              space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.setFillColor(CGColor(gray:0.0,alpha:1))
            c.fill(CGRect(x:0,y:0,width:720,height:506))
            c.setFillColor(CGColor(gray:1,alpha:1))
            for y in [199,235,271,307] {
                c.fill(CGRect(x:87,y:y+delta,width:42,height:4))
            }
            return c.makeImage()!
        }
        let start=Date()
        for x in [0.15,0.85] {
            let panel = SkydiveRenderer(width:720,height:506)
            for (offset,dy,moving) in [(0.17,0,true),(0.42,9,x < 0.5),(0.61,9,false)] {
                let f = await panel.prepare(labels(dy),time:start+offset,compareWith:nil,
                                            scrollEnded:start,scrollFocus:CGPoint(x:x,y:0.5))
                precondition(f?.moving == moving)
            }
        }
        print("Narrow sidebar motion survives global noise threshold; stable frames and unrelated slivers passed")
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
        print("Local switch change, unchanged view, scroll and unrelated switch passed")
        print("Vertical scroll settling and animated content timeout passed")
        print("Frame pool, identical screen, single-pixel change, forced update and stale reference passed")
    }
}
SWIFT
swiftc -swift-version 6 Examples/CellUseDemo/SkydiveRenderer.swift "$tmp/check.swift" -o "$tmp/check"
"$tmp/check"
