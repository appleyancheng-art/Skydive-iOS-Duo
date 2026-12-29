import Foundation
import ImageIO
import Photos
import UniformTypeIdentifiers

/// Saves the current screen to Photos with add-only access. Skydive can't read
/// the photo library.
enum ScreenshotSaver {
    enum Failure: Error { case denied, encoding }

    /// Asks once while Skydive is in the foreground. iOS can't show the prompt
    /// later, when a screenshot is requested over another app.
    static func requestAccess() async {
        guard PHPhotoLibrary.authorizationStatus(for:.addOnly) == .notDetermined else { return }
        _ = await PHPhotoLibrary.requestAuthorization(for:.addOnly)
    }

    @concurrent static func save(_ image: CGImage) async throws {
        let status = PHPhotoLibrary.authorizationStatus(for:.addOnly)
        guard status == .authorized || status == .limited else { throw Failure.denied }
        let data = try png(image)
        try await PHPhotoLibrary.shared().performChanges {
            PHAssetCreationRequest.forAsset().addResource(with:.photo,data:data,options:nil)
        }
    }

    private static func png(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(data,UTType.png.identifier as CFString,1,nil) else { throw Failure.encoding }
        CGImageDestinationAddImage(target,image,nil)
        guard CGImageDestinationFinalize(target) else { throw Failure.encoding }
        return data as Data
    }
}
