import CoreGraphics
import CoreVideo
import Foundation

// Pace only the outgoing stream. A pending action or a new sharing
// boundary always takes priority over idle throttling.
struct ScreenPacing {
    private var lastAttempt = Date.distantPast
    private var unchanged = 0

    mutating func shouldRender(_ stamp: Date, urgent: Bool) -> Bool {
        let interval = urgent ? 0.05 : (unchanged >= 3 ? 0.32 : 0.125)
        guard stamp.timeIntervalSince(lastAttempt) >= interval else { return false }
        lastAttempt = stamp
        return true
    }

    mutating func rendered(duplicate: Bool) {
        unchanged = duplicate ? min(3,unchanged+1) : 0
    }
}

// The worker writes a pooled buffer once. From then on the app only reads it.
struct PreparedScreen: @unchecked Sendable {
    let buffer: CVPixelBuffer
    let duplicate: Bool
    var moving = false
    var settleLimitReached = false
    var switchChanged = false
    /// The screen answered the tap and has stopped changing.
    var settled = false
    /// When the screen last changed after a tap.
    var stillSince: Date?
    /// Apart from small changes, still the view before the first tap of a run.
    var kept = false
}

actor SkydiveRenderer {
    private var pool: CVPixelBufferPool?
    private var previous: CVPixelBuffer?
    private var previousTime = Date.distantPast
    // The view shared before a tap, and the first of the unchanged frames since.
    private var tapped: Date?
    private var before: CVPixelBuffer?
    private var anchor: CVPixelBuffer?
    private var still: (buffer: CVPixelBuffer, since: Date)?
    private let width: Int
    private let height: Int

    init(width:Int,height:Int) {
        self.width = width
        self.height = height
    }

    // Only use the early frame for a localized green switch transition.
    // Other taps, scrolling lists and unrelated animations use the normal gate.
    private func changedSwitch(at point: CGPoint, from previous: CVPixelBuffer?, base: UnsafeRawPointer, stride: Int) -> Bool {
        guard point.x > 0.73, let previous, CVPixelBufferGetBytesPerRow(previous) == stride,
              CVPixelBufferLockBaseAddress(previous,.readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(previous,.readOnly) }
        guard let old = CVPixelBufferGetBaseAddress(previous) else { return false }
        let cx = Int(point.x * Double(width)), cy = Int(point.y * Double(height))
        var gained = 0, lost = 0, outside = 0, samples = 0
        for y in Swift.stride(from:height/12,to:height-height/12,by:max(1,width/160)) {
            for x in Swift.stride(from:0,to:width,by:max(1,width/160)) {
                let offset = y*stride + x*4
                let a = old.load(fromByteOffset:offset,as:UInt32.self)
                let b = base.load(fromByteOffset:offset,as:UInt32.self)
                if abs(x-cx) < width/8 && abs(y-cy) < width/18 {
                    func green(_ pixel: UInt32) -> Bool {
                        let g = Int((pixel >> 8) & 255)
                        return g > 120 && g > Int((pixel >> 16) & 255)+48 && g > Int(pixel & 255)+36
                    }
                    if green(a) && !green(b) { lost += 1 }
                    if !green(a) && green(b) { gained += 1 }
                    samples += 1
                } else if a != b {
                    outside += 1
                    if outside > 24 { return false }
                }
            }
        }
        return samples > 0 && abs(gained-lost)*10 > samples
    }

    private func changes(_ old: CVPixelBuffer, base: UnsafeRawPointer, stride: Int) -> (changed: Int, samples: Int)? {
        guard CVPixelBufferGetBytesPerRow(old) == stride,
              CVPixelBufferLockBaseAddress(old,.readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(old,.readOnly) }
        guard let last = CVPixelBufferGetBaseAddress(old) else { return nil }
        var changed = 0, samples = 0
        // Leave out the clock and the Dynamic Island.
        for y in Swift.stride(from:height/14,to:height,by:max(1,height/160)) {
            for x in Swift.stride(from:0,to:width,by:max(1,width/96)) {
                let offset = y*stride + x*4
                for channel in 0..<3 where abs(Int(base.load(fromByteOffset:offset+channel,as:UInt8.self))
                                             - Int(last.load(fromByteOffset:offset+channel,as:UInt8.self))) > 16 {
                    changed += 1; break
                }
                samples += 1
            }
        }
        return (changed,samples)
    }

    /// Compare with the first still frame, not the last one, so a slow fade counts
    /// as movement. A small change may only be a highlighted button or row: wait longer.
    private func settled(_ pixel: CVPixelBuffer, base: UnsafeRawPointer, stride: Int, time: Date) -> Bool {
        guard let still, let moved = changes(still.buffer,base:base,stride:stride), moved.changed <= 6 else {
            still = (pixel,time)
            return false
        }
        guard let before, let answer = changes(before,base:base,stride:stride), answer.changed >= 8 else { return false }
        return time.timeIntervalSince(still.since) >= (answer.changed*10 > answer.samples ? 0.12 : 0.2)
    }

    private func draw(_ image: CGImage) -> CVPixelBuffer? {
        if pool == nil {
            let format: [CFString:Any] = [
                kCVPixelBufferIOSurfacePropertiesKey:[:] as CFDictionary,
                kCVPixelBufferWidthKey:width, kCVPixelBufferHeightKey:height,
                kCVPixelBufferPixelFormatTypeKey:kCVPixelFormatType_32BGRA,
                kCVPixelBufferCGImageCompatibilityKey:true,
                kCVPixelBufferCGBitmapContextCompatibilityKey:true
            ]
            guard CVPixelBufferPoolCreate(nil,nil,format as CFDictionary,&pool) == kCVReturnSuccess else { return nil }
        }
        var output: CVPixelBuffer?
        guard let pool, CVPixelBufferPoolCreatePixelBuffer(nil,pool,&output) == kCVReturnSuccess,
              let pixel = output, CVPixelBufferLockBaseAddress(pixel,[]) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixel,[]) }
        let stride = CVPixelBufferGetBytesPerRow(pixel)
        guard let base = CVPixelBufferGetBaseAddress(pixel),
              let context = CGContext(data:base,width:width,height:height,bitsPerComponent:8,bytesPerRow:stride,
                space:CGColorSpaceCreateDeviceRGB(),
                bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        context.setBlendMode(.copy)
        context.draw(image,in:CGRect(x:0,y:0,width:width,height:height))
        context.flush()
        return pixel
    }

    private func kept(base: UnsafeRawPointer, stride: Int) -> Bool {
        guard let anchor, let moved = changes(anchor,base:base,stride:stride) else { return false }
        return moved.changed*100 <= moved.samples*8
    }

    /// Whether the next tap of a run would land on what the assistant saw there.
    func holds(_ image: CGImage, at point: CGPoint) -> Bool {
        guard let anchor, let pixel = draw(image), CVPixelBufferGetBytesPerRow(anchor) == CVPixelBufferGetBytesPerRow(pixel),
              CVPixelBufferLockBaseAddress(pixel,.readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(pixel,.readOnly) }
        let stride = CVPixelBufferGetBytesPerRow(pixel)
        guard let base = CVPixelBufferGetBaseAddress(pixel), kept(base:base,stride:stride),
              CVPixelBufferLockBaseAddress(anchor,.readOnly) == kCVReturnSuccess else { return false }
        defer { CVPixelBufferUnlockBaseAddress(anchor,.readOnly) }
        guard let old = CVPixelBufferGetBaseAddress(anchor) else { return false }
        let cx = Int(point.x*Double(width)), cy = Int(point.y*Double(height)), reach = max(4,min(width,height)/14)
        var changed = 0, samples = 0
        for y in Swift.stride(from:max(0,cy-reach),to:min(height,cy+reach),by:max(1,width/240)) {
            for x in Swift.stride(from:max(0,cx-reach),to:min(width,cx+reach),by:max(1,width/240)) {
                let offset = y*stride + x*4
                for channel in 0..<3 where abs(Int(base.load(fromByteOffset:offset+channel,as:UInt8.self))
                                             - Int(old.load(fromByteOffset:offset+channel,as:UInt8.self))) > 24 {
                    changed += 1; break
                }
                samples += 1
            }
        }
        return samples > 0 && changed*100 <= samples*3
    }

    /// `recorded` frames come often enough to see when the screen stops changing.
    func prepare(_ image:CGImage, time:Date, compareWith:Date?, scrollEnded:Date? = nil,
                 tapTarget: CGPoint? = nil, reference: Date? = nil,
                 tapEnded: Date? = nil, recorded: Bool = false, chained: Bool = false,
                 scrollFocus: CGPoint? = nil) -> PreparedScreen? {
        guard !Task.isCancelled, let pixel = draw(image),
              CVPixelBufferLockBaseAddress(pixel,.readOnly) == kCVReturnSuccess else { return nil }
        defer { CVPixelBufferUnlockBaseAddress(pixel,.readOnly) }
        let stride = CVPixelBufferGetBytesPerRow(pixel)
        guard let base = CVPixelBufferGetBaseAddress(pixel) else { return nil }
        // Compare two distinct post-action captures. A short minimum gap
        // avoids treating a burst of identical decoder output as settled.
        if let lift = scrollEnded, time.timeIntervalSince(lift) < (recorded ? 1 : 2) {
            let spacing = 0.12
            if previousTime > lift, time.timeIntervalSince(previousTime) < spacing {
                return PreparedScreen(buffer:pixel,duplicate:false,moving:true)
            }
            var moving = true
            if previousTime > lift, let previous, CVPixelBufferGetBytesPerRow(previous) == stride,
               CVPixelBufferLockBaseAddress(previous,.readOnly) == kCVReturnSuccess {
                defer { CVPixelBufferUnlockBaseAddress(previous,.readOnly) }
                if let last = CVPixelBufferGetBaseAddress(previous) {
                    var changed = 0
                    var samples = 0
                    var firstChanged = height
                    var lastChanged = -1
                    // Preserve the full-screen motion check. Text moving in a
                    // narrow sidebar can be under 1% of the entire picture.
                    let focus = scrollFocus.flatMap { point -> CGRect? in
                        guard (0...1).contains(point.x), (0...1).contains(point.y) else { return nil }
                        let w = CGFloat(width), h = CGFloat(height)
                        return CGRect(x:(point.x-0.09)*w,y:(point.y-0.16)*h,width:0.18*w,height:0.32*h)
                    }
                    var localSamples = 0, localChanges = 0
                    var firstLocal = height, lastLocal = -1
                    let inset = height/6
                    for y in Swift.stride(from:inset,to:height-inset/2,by:max(1,height/160)) {
                        let before = changed
                        for x in Swift.stride(from:width/32,to:width-width/32,by:max(1,width/96)) {
                            let local = focus?.contains(CGPoint(x:x,y:y)) == true
                            if local { localSamples += 1 }
                            let offset = y * stride + x * 4
                            for channel in 0..<3 {
                                let a = Int(base.load(fromByteOffset:offset+channel,as:UInt8.self))
                                let b = Int(last.load(fromByteOffset:offset+channel,as:UInt8.self))
                                if abs(a-b) > 24 {
                                    changed += 1
                                    if local {
                                        localChanges += 1
                                        firstLocal = min(firstLocal,y)
                                        lastLocal = y
                                    }
                                    break
                                }
                            }
                            samples += 1
                        }
                        // Ignore isolated pixels when measuring how far changes span.
                        if changed - before >= 2 {
                            firstChanged = min(firstChanged,y)
                            lastChanged = y
                        }
                    }
                    // A fading control can keep changing after list rows stop.
                    // Give it an extra capture, then tolerate only a small patch
                    // confined to one short strip. Hold distributed row shifts.
                    let localized = time.timeIntervalSince(lift) >= 0.4 &&
                        lastChanged - firstChanged < height/9 && changed * 100 <= samples * 4
                    let localMotion = localSamples >= 32 && localChanges*100 > localSamples*2 &&
                        lastLocal-firstLocal >= max(2,height/24)
                    let playing = recorded && time.timeIntervalSince(lift) >= 0.5 && lastChanged - firstChanged < height/2
                    moving = localMotion || (changed * 100 > samples && !localized && !playing)
                }
            }
            previous = pixel
            previousTime = time
            return PreparedScreen(buffer:pixel,duplicate:false,moving:moving)
        }
        if compareWith == previousTime, let previous, CVPixelBufferGetBytesPerRow(previous) == stride,
           CVPixelBufferLockBaseAddress(previous,.readOnly) == kCVReturnSuccess {
            defer { CVPixelBufferUnlockBaseAddress(previous,.readOnly) }
            // Ignore clock / Dynamic Island animation only for duplicate
            // suppression. Every submitted frame still includes the full UI.
            let offset = (height / 20) * stride
            if let last = CVPixelBufferGetBaseAddress(previous),
               memcmp(base.advanced(by:offset),last.advanced(by:offset),stride*height-offset) == 0 {
                return PreparedScreen(buffer:pixel,duplicate:true)
            }
        }
        if tapEnded != tapped {
            tapped = tapEnded
            before = tapEnded != nil && reference == previousTime ? previous : nil
            if !chained { anchor = before }
            still = nil
        }
        let old = tapEnded != nil ? before : (reference == previousTime ? previous : nil)
        let changed = tapTarget.map { changedSwitch(at:$0,from:old,base:base,stride:stride) } ?? false
        let settled = recorded && tapEnded != nil && settled(pixel,base:base,stride:stride,time:time)
        previous = pixel
        previousTime = time
        return PreparedScreen(buffer:pixel,duplicate:false,settleLimitReached:scrollEnded != nil,switchChanged:changed,settled:settled,
                              stillSince:tapEnded != nil ? still?.since : nil,
                              kept:recorded && tapEnded != nil && kept(base:base,stride:stride))
    }
}
