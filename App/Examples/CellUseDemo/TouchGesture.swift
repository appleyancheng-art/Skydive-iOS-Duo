import CoreGraphics
import Foundation

/// One gesture with two fingers or two quick taps, as positions 16 ms apart. The voice service
/// has no command for these, so the model writes them as reserved text.
struct TouchGesture: Equatable {
    /// One row per step, with nil while that finger isn't touching.
    let steps: [[CGPoint?]]
    var seconds: Double { Double(steps.count)*0.016 }

    private static let prefix = "[[skydive:"
    private static let names: Set = ["zoom","rotate","pan2","hold","taps"]
    /// Stay clear of the edges, where iOS starts its own gestures.
    private static let columns = 0.04...0.96

    private static func words(_ command: [String:Any]) -> [String]? {
        guard QuickLaunch.reserved(command),
              command["modifiers"] == nil || (command["modifiers"] as? [Any])?.isEmpty == true,
              let text = command["text"] as? String, text.hasPrefix(prefix), text.hasSuffix("]]") else { return nil }
        let words = text.dropFirst(prefix.count).dropLast(2).split(separator:" ").map(String.init)
        return words.first.map(names.contains) == true ? words : nil
    }

    static func requested(_ command: [String:Any]) -> Bool { words(command) != nil }

    /// Reads a command in pixels of a `width` by `height` image. Nil when it is
    /// malformed or its fingers don't fit on the screen.
    init?(_ command: [String:Any], width: Int, height: Int) {
        guard let words = Self.words(command) else { return nil }
        let size = (w:Double(width),h:Double(height)), short = Double(min(width,height))
        let rows = GlideCursor.phoneRows(landscape:width > height)
        /// The numbers after `skip` words, exactly `count` of them.
        func numbers(_ skip: Int, _ count: Int) -> [Double]? {
            let values = words.dropFirst(skip).compactMap { Double($0) }.filter(\.isFinite)
            return values.count == count && words.count == skip + count ? values : nil
        }
        func point(_ x: Double, _ y: Double, in columns: ClosedRange<Double> = Self.columns) -> CGPoint? {
            let p = CGPoint(x:x/size.w,y:y/size.h)
            return columns.contains(p.x) && rows.contains(p.y) ? p : nil
        }
        /// Distance in pixels from a point to the nearest usable edge.
        func room(_ p: CGPoint) -> (x: Double, y: Double) {
            (min(p.x-Self.columns.lowerBound,Self.columns.upperBound-p.x)*size.w,
             min(p.y-rows.lowerBound,rows.upperBound-p.y)*size.h)
        }
        func ramp(_ count: Int, _ pair: (Double) -> [CGPoint?]) -> [[CGPoint?]] {
            (0...count).map { pair(Double($0)/Double(count)) }
        }
        var steps: [[CGPoint?]]
        switch words[0] {
        case "zoom":
            guard words.count == 4, ["in","out"].contains(words[1]),
                  let v = numbers(2,2), let center = point(v[0],v[1]) else { return nil }
            // Fingers move along the longer side of the screen.
            let wide = width > height
            let near = 0.05*short, far = min(0.32*short,wide ? room(center).x : room(center).y)
            guard far >= 3*near else { return nil }
            let (from,to) = words[1] == "in" ? (near,far) : (far,near)
            steps = ramp(30) { t in
                let d = from+(to-from)*t
                let dx = wide ? d/size.w : 0, dy = wide ? 0 : d/size.h
                return [CGPoint(x:center.x-dx,y:center.y-dy),CGPoint(x:center.x+dx,y:center.y+dy)]
            }
        case "rotate":
            guard let v = numbers(1,3), (10...180).contains(abs(v[0])), let center = point(v[1],v[2]) else { return nil }
            let space = room(center), radius = min(0.28*short,space.x,space.y)
            guard radius >= 0.12*short else { return nil }
            // y grows downwards, so a positive angle turns clockwise.
            steps = ramp(max(12,Int(abs(v[0])/3))) { t in
                let angle = v[0]*t * .pi/180
                let dx = radius*cos(angle)/size.w, dy = radius*sin(angle)/size.h
                return [CGPoint(x:center.x-dx,y:center.y-dy),CGPoint(x:center.x+dx,y:center.y+dy)]
            }
        case "pan2":
            guard let v = numbers(1,4), let from = point(v[0],v[1]), let to = point(v[2],v[3]), from != to else { return nil }
            let side = min(0.15*short,room(from).x,room(to).x)/size.w
            guard side*size.w >= 0.08*short else { return nil }
            steps = ramp(30) { t in
                let x = from.x+(to.x-from.x)*t, y = from.y+(to.y-from.y)*t
                return [CGPoint(x:x-side,y:y),CGPoint(x:x+side,y:y)]
            }
        case "hold":
            // hold x y tap x y
            guard words.count == 6, words[3] == "tap",
                  let hx = Double(words[1]), let hy = Double(words[2]), let tx = Double(words[4]), let ty = Double(words[5]),
                  let held = point(hx,hy), let tapped = point(tx,ty), hypot(hx-tx,hy-ty) >= 0.06*short else { return nil }
            steps = Array(repeating:[held,nil],count:20) + Array(repeating:[held,tapped],count:5) + Array(repeating:[held,nil],count:12)
        case "taps":
            // Two taps in a row, for controls that hide before the next image.
            // Taps can be nearer the sides, where players put Back and full screen.
            let columns = 0.01...0.99
            guard let v = numbers(1,4), let first = point(v[0],v[1],in:columns), let second = point(v[2],v[3],in:columns),
                  hypot(v[0]-v[2],v[1]-v[3]) >= 0.06*short else { return nil }
            // The same finger taps twice: iOS ignores the second one alone. Leave
            // time for the controls to appear, and not to count as a double tap.
            steps = Array(repeating:[first,nil],count:5) + Array(repeating:[nil,nil],count:56) + Array(repeating:[second,nil],count:5)
        default: return nil
        }
        // Rest before lifting, so content doesn't keep moving.
        if !["hold","taps"].contains(words[0]), let last = steps.last { steps += Array(repeating:last,count:8) }
        self.steps = steps
    }
}
