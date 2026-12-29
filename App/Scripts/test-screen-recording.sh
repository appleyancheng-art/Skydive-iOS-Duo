#!/bin/bash
# Feed recorded frames to the production code on this Mac.
set -eu
cd "$(dirname "$0")/.."
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/main.swift" <<'SWIFT'
import CoreVideo
import Foundation
import QuartzCore

final class Box<T>: @unchecked Sendable {
    private let lock = NSLock(); private var stored: T
    init(_ v: T) { stored = v }
    var value: T { get { lock.withLock { stored } } set { lock.withLock { stored = newValue } } }
    func change(_ f: (inout T) -> Void) { lock.withLock { f(&stored) } }
}
func wait(_ seconds: Double, until done: () -> Bool = { false }) -> Bool {
    let end = Date()+seconds
    while Date() < end { if done() { return true }; usleep(5000) }
    return done()
}
// Black, with a white top left quarter.
func picture(_ width: Int, _ height: Int) -> CVPixelBuffer {
    var made: CVPixelBuffer?
    CVPixelBufferCreate(nil,width,height,kCVPixelFormatType_32BGRA,[kCVPixelBufferIOSurfacePropertiesKey:[:]] as CFDictionary,&made)
    CVPixelBufferLockBaseAddress(made!,[])
    let base = CVPixelBufferGetBaseAddress(made!)!, stride = CVPixelBufferGetBytesPerRow(made!)
    memset(base,0,stride*height)
    for y in 0..<height/2 { memset(base+y*stride,255,width/2*4) }
    CVPixelBufferUnlockBaseAddress(made!,[])
    return made!
}
func corners(_ image: CGImage) -> [Bool] {
    var bytes = [UInt8](repeating:0,count:image.width*image.height*4)
    let c = CGContext(data:&bytes,width:image.width,height:image.height,bitsPerComponent:8,bytesPerRow:image.width*4,
        space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.draw(image,in:CGRect(x:0,y:0,width:image.width,height:image.height))
    return [(1,1),(3,1),(1,3),(3,3)].map { x, y in bytes[(y*image.height/4*image.width+x*image.width/4)*4] > 128 }
}
let turn = Box<Int32>(0), got = Box([ScreenFrames.Frame]())
let frames = ScreenFrames(width:720,height:1564,turn:{ turn.value }) { f in got.change { $0.append(f) } }
nonisolated(unsafe) let tall = picture(1320,2868), wide = picture(2868,1320)
let source = Box(1) // 0 nothing, 1 upright shape, 2 wide shape, 3 unchanged
let feeder = Thread {
    while true {
        frames.queue.sync {
            switch source.value { case 1: frames.add(tall); case 2: frames.add(wide); case 3: frames.unchanged(); default: break }
        }
        usleep(16_000)
    }
}
feeder.start()
precondition(wait(3) { got.value.count >= 3 })
got.value = []; _ = wait(2)
let rate = Double(got.value.count)/2
precondition((8...17).contains(rate),"\(rate) frames a second")
let first = got.value.last!
precondition(first.image.width == 720 && first.image.height == 1564 && corners(first.image) == [true,false,false,false])
precondition((0...0.3).contains(CACurrentMediaTime()-first.time))
// The marked corner must land where touches are turned from:
// rot90 image (x,y) -> (y,1-x), rot270 -> (1-y,x).
for (degrees,expected) in [(Int32(90),[false,true,false,false]),(270,[false,false,true,false])] {
    turn.value = degrees
    precondition(wait(2) { got.value.last!.turn == degrees })
    let f = got.value.last!
    precondition(f.image.width == 1564 && f.image.height == 720 && corners(f.image) == expected,"\(degrees) \(corners(f.image))")
}
// Already wide: keep it. Wide while the phone counts as upright: publish nothing.
source.value = 2; _ = wait(0.3)
precondition(corners(got.value.last!.image) == [true,false,false,false] && got.value.last!.image.width == 1564)
turn.value = 0; _ = wait(0.2); got.value = []
precondition(!wait(0.5) { !got.value.isEmpty })
source.value = 1; turn.value = -1; _ = wait(0.2); got.value = []
precondition(!wait(0.5) { !got.value.isEmpty })
turn.value = 0; _ = wait(0.3)
// Without news, the last frame repeats briefly and then stops.
source.value = 0
let quiet = CACurrentMediaTime()
_ = wait(4)
let late = got.value.map { $0.time-quiet }.max()!
precondition((2.0...3.2).contains(late),"last repeat \(late)")
// iOS confirming that nothing changed keeps it alive.
source.value = 3; got.value = []
precondition(wait(1) { got.value.count >= 3 })
_ = wait(3.5); precondition(CACurrentMediaTime()-got.value.last!.time < 0.3)
print("Recorded frames: \(Int(rate)) a second, scaled, turned both ways, still and unknown direction passed")
exit(0)
SWIFT
swiftc -swift-version 6 -O "$tmp/main.swift" Examples/CellUseDemo/ScreenFrames.swift -o "$tmp/check"
"$tmp/check"
