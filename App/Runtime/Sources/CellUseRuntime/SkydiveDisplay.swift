// iPhone Duo adaptation by @做智能的姚老师
import CoreGraphics
import DeviceHubClient
import DeviceHubCore

public extension RemoteDisplayFrame {
    /// DeviceHub stores the native portrait size, while screenshots are already oriented.
    var skydiveDisplayReady: Bool {
        let expected = metadata.orientation.orientedSize(for: metadata.pixelSize)
        guard image.width == expected.width, image.height == expected.height else { return false }
        switch metadata.orientation {
        case .portrait: return image.height >= image.width
        case .landscapeLeft, .landscapeRight: return image.width > image.height
        case .portraitUpsideDown: return false
        }
    }

    /// Only use while the app's visible setup UI is on screen, never to judge a user's dark content.
    var skydiveHasContent: Bool {
        let side = 64
        var luma = [UInt8](repeating: 0, count: side * side)
        return luma.withUnsafeMutableBytes { bytes in
            guard let context = CGContext(data: bytes.baseAddress, width: side, height: side,
                bitsPerComponent: 8, bytesPerRow: side, space: CGColorSpaceCreateDeviceGray(),
                bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .low
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            return bytes.contains { $0 >= 8 }
        }
    }

    func matchesSkydiveDisplay(width: Int, height: Int, orientation: ScreenOrientation) -> Bool {
        skydiveDisplayReady && image.width == width && image.height == height && metadata.orientation == orientation
    }
}
