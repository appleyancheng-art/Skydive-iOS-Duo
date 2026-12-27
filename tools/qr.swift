// Optional, run from the project root on macOS. Only builds public static links.
import CoreImage
import Foundation
import ImageIO
import Vision
let ctx = CIContext()
let urls = [
 "clash-mi": "https://apps.apple.com/us/app/clash-mi/id6744321968",
 "loopback": "https://raw.githubusercontent.com/appleyancheng-art/Skydive-iOS-Duo/v0.30.0-duo.82/config/Skydive-Loopback.yaml"
]
for (slug, str) in urls {
    let qr = CIFilter(name:"CIQRCodeGenerator")!
    qr.setValue(Data(str.utf8), forKey:"inputMessage")
    qr.setValue("M", forKey:"inputCorrectionLevel")
    let image = qr.outputImage!
    let white = CIImage(color:.white).cropped(to:image.extent.insetBy(dx:-4,dy:-4))
    let expanded = image.composited(over:white).transformed(by:CGAffineTransform(scaleX:10,y:10))
    let pixels = ctx.createCGImage(expanded,from:expanded.extent)!
    let url = URL(fileURLWithPath:"docs/assets/\(slug).png")
    let dst = CGImageDestinationCreateWithURL(url as CFURL,"public.png" as CFString,1,nil)!
    CGImageDestinationAddImage(dst,pixels,nil)
    precondition(CGImageDestinationFinalize(dst))
    let req = VNDetectBarcodesRequest()
    req.symbologies = [.qr]
    try VNImageRequestHandler(url:url).perform([req])
    guard req.results?.first?.payloadStringValue == str else { fatalError("QR read-back failed") }
    print("Verified",str)
}
