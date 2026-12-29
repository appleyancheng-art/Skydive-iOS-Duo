import UIKit

/// Pictures for the CarPlay screens. CarPlay draws its own layout, so the artwork is
/// all that Skydive can style: the emblem, the backdrop and round list icons.
@MainActor enum CarPlayArt {
    enum Look: Hashable { case ready, connecting, listening, working, paused, attention }

    private static let side = 150.0
    private static let blue = UIColor(red:0.36,green:0.66,blue:1,alpha:1)
    private static let mint = UIColor(red:0.36,green:0.93,blue:0.86,alpha:1)
    private static let violet = UIColor(red:0.62,green:0.55,blue:1,alpha:1)
    private static let amber = UIColor(red:1,green:0.72,blue:0.3,alpha:1)
    private static var cache: [Look:UIImage] = [:]
    private static var backdrops: [Look:UIImage] = [:]

    static func tint(_ look: Look) -> UIColor {
        switch look {
        case .ready, .connecting: blue
        case .listening: mint
        case .working: violet
        case .paused: .systemGray2
        case .attention: amber
        }
    }

    // MARK: Emblem

    static func emblem(_ look: Look, scale: CGFloat) -> UIImage {
        if let ready = cache[look] { return ready }
        // Animated pictures travel to another process, so keep them small.
        let moving = [.connecting,.listening,.working].contains(look)
        let count = moving ? 20 : 1
        let format = UIGraphicsImageRendererFormat()
        format.scale = moving ? min(scale,2) : scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format)
        let flower = flower(scale:format.scale)
        let frames = (0..<count).map { step in
            renderer.image { draw(look,flower,Double(step)/Double(count),in:$0.cgContext) }
        }
        let image = moving ? UIImage.animatedImage(with:frames,duration:look == .working ? 1.6 : 2) ?? frames[0] : frames[0]
        cache[look] = image
        return image
    }

    /// Same shape as `SkydiveEmblem`. SwiftUI's image renderer returned nothing here,
    /// where the car can be the only screen, so this draws it directly.
    private static func flower(scale: CGFloat) -> UIImage {
        let size = 108.0, area = CGRect(x:0,y:0,width:size,height:size)
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        let renderer = UIGraphicsImageRenderer(size:area.size,format:format)
        let shape = renderer.image { _ in
            UIImage(named:"SkydiveMark")?.draw(in:area)
            UIColor.black.setFill()
            UIBezierPath(ovalIn:area.insetBy(dx:size * 0.255,dy:size * 0.255)).fill()
        }
        return renderer.image { _ in
            let grow = size * 0.1175
            UIImage(named:"SkydiveHero")?.draw(in:area.insetBy(dx:-grow,dy:-grow))
            shape.draw(in:area,blendMode:.destinationIn,alpha:1)
        }
    }

    private static func draw(_ look: Look, _ flower: UIImage, _ time: Double, in context: CGContext) {
        let middle = CGPoint(x:side/2,y:side/2), color = tint(look)
        func circle(_ radius: Double) -> CGRect {
            CGRect(x:middle.x-radius,y:middle.y-radius,width:radius*2,height:radius*2)
        }
        let glow = [color.withAlphaComponent(look == .paused ? 0.18 : 0.42).cgColor,color.withAlphaComponent(0).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace:CGColorSpaceCreateDeviceRGB(),colors:glow,locations:[0.45,1]) {
            context.drawRadialGradient(gradient,startCenter:middle,startRadius:0,endCenter:middle,endRadius:side/2,options:[])
        }
        var size = 108.0, angle = 0.0
        switch look {
        case .ready, .paused, .attention: break
        case .connecting:
            context.setLineCap(.round)
            context.setLineWidth(4)
            context.setStrokeColor(color.withAlphaComponent(0.2).cgColor)
            context.strokeEllipse(in:circle(68))
            context.setStrokeColor(color.cgColor)
            context.addArc(center:middle,radius:68,startAngle:time * 2 * .pi,endAngle:time * 2 * .pi + 1.5,clockwise:false)
            context.strokePath()
        case .listening:
            // Two rings that spread and fade, half a cycle apart.
            context.setLineWidth(3)
            for offset in [0,0.5] {
                let progress = (time + offset).truncatingRemainder(dividingBy:1)
                context.setStrokeColor(color.withAlphaComponent((1-progress) * 0.9).cgColor)
                context.strokeEllipse(in:circle(52 + progress * 21))
            }
            size += 5 * sin(time * 2 * .pi)
        case .working:
            // Six petals look the same every sixth of a turn, so this loops cleanly.
            angle = time * .pi / 3
            for dot in 0..<3 {
                let turn = time * 2 * .pi / 3 + Double(dot) * 2 * .pi / 3
                context.setFillColor(color.cgColor)
                context.fillEllipse(in:CGRect(x:middle.x + cos(turn) * 68 - 4,y:middle.y + sin(turn) * 68 - 4,width:8,height:8))
            }
        }
        context.saveGState()
        context.translateBy(x:middle.x,y:middle.y)
        context.rotate(by:sin(angle * 6) * 0.12)
        let area = CGRect(x:-size/2,y:-size/2,width:size,height:size)
        flower.draw(in:area,blendMode:.normal,alpha:look == .paused ? 0.45 : look == .connecting ? 0.75 : 1)
        context.restoreGState()
        if look == .paused || look == .attention {
            badge(look == .paused ? "pause.fill" : "exclamationmark",color,at:CGPoint(x:middle.x + 36,y:middle.y + 36),in:context)
        }
    }

    private static func badge(_ symbol: String, _ color: UIColor, at point: CGPoint, in context: CGContext) {
        context.setFillColor(color.cgColor)
        context.fillEllipse(in:CGRect(x:point.x-18,y:point.y-18,width:36,height:36))
        glyph(symbol,size:18,color:UIColor(red:0.05,green:0.09,blue:0.18,alpha:1),at:point)
    }

    private static func glyph(_ symbol: String, size: CGFloat, color: UIColor, at point: CGPoint) {
        let style = UIImage.SymbolConfiguration(pointSize:size,weight:.bold)
        guard let image = UIImage(systemName:symbol,withConfiguration:style)?.withTintColor(color,renderingMode:.alwaysOriginal) else { return }
        image.draw(at:CGPoint(x:point.x-image.size.width/2,y:point.y-image.size.height/2))
    }

    // MARK: Backdrop

    /// A night sky with a soft light behind the emblem. No detail, so it can stretch.
    static func backdrop(_ look: Look) -> UIImage {
        if let ready = backdrops[look] { return ready }
        let size = CGSize(width:800,height:480), format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let image = UIGraphicsImageRenderer(size:size,format:format).image { renderer in
            let context = renderer.cgContext, space = CGColorSpaceCreateDeviceRGB()
            let sky = [UIColor(red:0.07,green:0.13,blue:0.27,alpha:1).cgColor,UIColor(red:0.02,green:0.03,blue:0.08,alpha:1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace:space,colors:sky,locations:[0,1]) {
                context.drawLinearGradient(gradient,start:.zero,end:CGPoint(x:0,y:size.height),options:[])
            }
            let color = tint(look), light = [color.withAlphaComponent(0.3).cgColor,color.withAlphaComponent(0).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace:space,colors:light,locations:[0,1]) {
                let middle = CGPoint(x:size.width/2,y:size.height/2)
                context.drawRadialGradient(gradient,startCenter:middle,startRadius:0,endCenter:middle,endRadius:340,options:[])
            }
        }
        backdrops[look] = image
        return image
    }

    // MARK: List icons

    static func icon(_ symbol: String, _ color: UIColor, side: CGFloat, scale: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale
        format.opaque = false
        return UIGraphicsImageRenderer(size:CGSize(width:side,height:side),format:format).image { renderer in
            renderer.cgContext.setFillColor(color.cgColor)
            renderer.cgContext.fillEllipse(in:CGRect(x:0,y:0,width:side,height:side))
            glyph(symbol,size:side * 0.42,color:.white,at:CGPoint(x:side/2,y:side/2))
        }
    }
}
