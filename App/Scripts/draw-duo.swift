// Public edition · Original vector folded wing, © 2026 Duo contributors.
// Run from App/ on macOS with: swift Scripts/draw-duo.swift
import Foundation
import CoreGraphics
import ImageIO
let art = "Examples/SharedBrand/Brand.xcassets/"
let wing = CGMutablePath()
wing.move(to: CGPoint(x:512,y:108))
func curve(_ path:CGMutablePath, _ a:Int,_ b:Int,_ c:Int,_ d:Int,_ e:Int,_ f:Int) {
    path.addCurve(to:CGPoint(x:e,y:f), control1:CGPoint(x:a,y:b), control2:CGPoint(x:c,y:d))
}
curve(wing,572,108,878,277,902,353)
curve(wing,922,422,660,815,552,891)
curve(wing,527,909,497,909,472,891)
curve(wing,364,815,102,422,122,353)
curve(wing,146,277,452,108,512,108)
wing.closeSubpath()
let inset = CGMutablePath()
inset.move(to:CGPoint(x:512,y:465))
inset.addLine(to:CGPoint(x:704,y:368))
curve(inset,736,352,754,379,737,405)
inset.addLine(to:CGPoint(x:543,y:675))
curve(inset,528,696,496,696,481,675)
inset.addLine(to:CGPoint(x:287,y:405))
curve(inset,270,379,288,352,320,368)
inset.closeSubpath()
let space=CGColorSpace(name:CGColorSpace.sRGB)!
func render(_ size:Int,_ name:String,hero:Bool=false) throws {
    let cg=CGContext(data:nil,width:size,height:size,bitsPerComponent:8,bytesPerRow:0,space:space,bitmapInfo:CGImageAlphaInfo.noneSkipLast.rawValue)!
    cg.translateBy(x:0,y:CGFloat(size))
    cg.scaleBy(x:CGFloat(size)/1024,y:-CGFloat(size)/1024)
    func fill(_ rgb:[Int],_ a:Int,_ b:Int,_ c:Int,_ d:Int) {
        let colors = rgb.map { v in CGColor(red:CGFloat(v >> 16)/255,green:CGFloat(v >> 8 & 255)/255,blue:CGFloat(v & 255)/255,alpha:1) }
        let g=CGGradient(colorsSpace:space,colors:colors as CFArray,locations:nil)!
        cg.drawLinearGradient(g,start:CGPoint(x:a,y:b),end:CGPoint(x:c,y:d),options:[.drawsBeforeStartLocation,.drawsAfterEndLocation])
    }
    func region(_ path:CGPath,_ rgb:[Int],_ a:Int,_ b:Int,_ c:Int,_ d:Int) {
        cg.saveGState()
        cg.addPath(path)
        cg.clip()
        fill(rgb,a,b,c,d)
        cg.restoreGState()
    }
    fill([0x182E65,0x0A1540,0x080D2B],128,0,750,1040)
    cg.saveGState()
    cg.addPath(wing)
    cg.clip()
    fill([0xDAFFFD,0x5DE8FF,0x3781FA,0x5036E9],490,94,536,900)
    let left=CGMutablePath()
    left.addLines(between:[CGPoint(x:50,y:328),CGPoint(x:512,y:544),CGPoint(x:512,y:950),CGPoint(x:50,y:950)])
    left.closeSubpath()
    region(left,[0xF2FFFF,0x69C8FF,0x4145E2],122,365,540,882)
    let right=CGMutablePath()
    right.addLines(between:[CGPoint(x:974,y:328),CGPoint(x:512,y:544),CGPoint(x:512,y:950),CGPoint(x:974,y:950)])
    right.closeSubpath()
    region(right,[0xA9FFF6,0x28DDDC,0x1078FE],844,350,530,870)
    let top=CGMutablePath()
    top.addLines(between:[CGPoint(x:96,y:247),CGPoint(x:512,y:465),CGPoint(x:926,y:248),CGPoint(x:512,y:66)])
    top.closeSubpath()
    region(top,[0xEDFFFA,0x7BF9EE,0x52C6FD],640,184,527,470)
    cg.restoreGState()
    if !hero { region(inset,[0x162C6E,0x081440],555,365,490,693) }
    let url=URL(fileURLWithPath:name)
    let out=CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil)!
    CGImageDestinationAddImage(out,cg.makeImage()!,nil)
    precondition(CGImageDestinationFinalize(out))
}
try render(1024,"Examples/CellUseDemo/App.xcassets/AppIcon.appiconset/Skydive.png")
try render(144,art+"SkydiveIcon.imageset/Icon.png")
try render(600,"Examples/CellUseDemo/SkydiveHero.png",hero:true)
let vector="""
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 1024 1024" width="1024" height="1024">
<path fill-rule="evenodd" d="M512 108C572 108 878 277 902 353C922 422 660 815 552 891C527 909 497 909 472 891C364 815 102 422 122 353C146 277 452 108 512 108Z M512 465L704 368C736 352 754 379 737 405L543 675C528 696 496 696 481 675L287 405C270 379 288 352 320 368Z"/>
</svg>
"""
try vector.write(toFile:art+"SkydiveMark.imageset/SkydiveMark.svg",atomically:true,encoding:.utf8)
