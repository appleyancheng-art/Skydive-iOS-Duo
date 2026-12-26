import CoreGraphics
import DeviceHubClient
import DeviceHubCore
import Foundation
import CellUse
import CellUseRuntime
import Testing

private func display(_ w: Int, _ h: Int, _ orientation: ScreenOrientation, lit: Bool = true,
                     native: PixelSize? = nil) throws -> RemoteDisplayFrame {
    let canvas = try #require(CGContext(data: nil, width: w, height: h, bitsPerComponent: 8,
        bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue))
    canvas.setFillColor(gray: 0, alpha: 1)
    canvas.fill(CGRect(x: 0, y: 0, width: w, height: h))
    if lit {
        canvas.setFillColor(gray: 1, alpha: 1)
        canvas.fill(CGRect(x: w/4, y: h/4, width: w/8, height: h/8))
    }
    let image = try #require(canvas.makeImage())
    return RemoteDisplayFrame(metadata: .screenshot(.init(
        generation: SessionGeneration(rawValue: UUID()), receivedAt: Date(),
        pixelSize: native ?? PixelSize(width: min(w,h),height: max(w,h)), orientation: orientation)), image: image)
}

@Test func duoRejectsBlankAndWrongGeometry() throws {
    let inner = try display(2853, 2007, .landscapeRight)
    #expect(inner.skydiveDisplayReady)
    #expect(inner.skydiveHasContent)
    let dark = try display(1398, 2034, .portrait, lit: false)
    #expect(dark.skydiveDisplayReady)
    #expect(!dark.skydiveHasContent)
    let mismatch = try display(2853, 2007, .landscapeRight, native: .init(width: 2853, height: 2007))
    #expect(!mismatch.skydiveDisplayReady)
    let stale = try display(2853, 2007, .portrait)
    #expect(!stale.skydiveDisplayReady)
}

@Test func duoNeverReusesViewportAcrossFoldOrRotation() throws {
    let inner = try display(2853, 2007, .landscapeRight)
    let outer = try display(1398, 2034, .portrait)
    #expect(outer.skydiveHasContent && outer.skydiveDisplayReady)
    #expect(!inner.matchesSkydiveDisplay(width: 1398, height: 2034, orientation: .portrait))
    #expect(!inner.matchesSkydiveDisplay(width: 2853, height: 2007, orientation: .landscapeLeft))
    #expect(inner.matchesSkydiveDisplay(width: 2853, height: 2007, orientation: .landscapeRight))
}

@Test @MainActor func duoMapsInputsToNativePixels() {
    let tap = PhoneInputEvent.tap(x: 0.25, y: 0.75)
    let right = CellUseRuntime.nativeCommand(tap, width: 2853, height: 2007, orientation: .landscapeRight)
    let left = CellUseRuntime.nativeCommand(tap, width: 2853, height: 2007, orientation: .landscapeLeft)
    #expect(right == .tap(.init(x: 1504.5, y: 2139)))
    #expect(left == .tap(.init(x: 501.5, y: 713)))
    let middle = CellUseRuntime.nativeCommand(.tap(x: 0.5, y: 0.5), width: 2853, height: 2007, orientation: .landscapeRight)
    #expect(middle == .tap(.init(x: 1003, y: 1426)))
    let edge = CellUseRuntime.nativeCommand(.tap(x: 1, y: 1), width: 1398, height: 2034)
    #expect(edge == .tap(.init(x: 1397, y: 2033)))
    let invalid = CellUseRuntime.nativeCommand(.tap(x: .nan, y: 0.2), width: 2853, height: 2007, orientation: .landscapeRight)
    #expect(invalid == .releaseAllInput)
}

@Test @MainActor func duoDragUsesSameTransformAsTap() {
    let move = CellUseRuntime.nativeCommand(.touch(x: 0.25, y: 0.75, phase: .moved),
        width: 2853, height: 2007, orientation: .landscapeRight)
    #expect(move == .touch(.init(contactID: 0, point: .init(x: 1504.5, y: 2139), phase: .moved)))
}

import DeviceHubTransport
import ImageIO
import UniformTypeIdentifiers

@Test func duoAcceptsRealJPEGAndPNGAndRejectsMismatches() throws {
    let size = PixelSize(width: 2853, height: 2007)
    let wide = try display(size.width, size.height, .landscapeRight)
    for format in [UTType.jpeg, .png] {
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, format.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, wide.image, nil)
        #expect(CGImageDestinationFinalize(destination))
        let bytes = data as Data
        let actual = try NativeScreenshot(bytes: bytes, pixelSize: size)
        #expect(actual.pixelSize == size)
        #expect(throws: (any Error).self) {
            try NativeScreenshot(bytes: bytes, pixelSize: PixelSize(width: 2007, height: 2853))
        }
        if format == .jpeg {
            #expect(throws: (any Error).self) {
                try NativeScreenshot(bytes: Data(bytes.dropLast()), pixelSize: size)
            }
        }
    }
}

@Test @MainActor func duoPaneSwipesRemainOnTheirOwnColumnAfterRotation() async throws {
    for (w,h,orientation) in [(2853,2007,ScreenOrientation.landscapeRight),
                              (2853,2007,ScreenOrientation.landscapeLeft),
                              (1398,2034,ScreenOrientation.portrait)] {
        for x in [0.15,0.5,0.85] {
            var points = [TargetPixelPoint]()
            let action = PhoneAction.swipe(fromX:x,fromY:0.625,toX:x,toY:0.375,duration:0.23)
            try await PhoneInputDelivery.deliver(action,settleVertical:true,contextIsValid:{true},send:{ event in
                let command = CellUseRuntime.nativeCommand(event,width:w,height:h,orientation:orientation)
                guard case let .touch(t) = command else { Issue.record("Expected a touch update"); return }
                points.append(t.point)
                let column: Double
                switch orientation {
                case .landscapeRight: column = 1-t.point.y/Double(w-1)
                case .landscapeLeft: column = t.point.y/Double(w-1)
                default: column = t.point.x/Double(w)
                }
                #expect(abs(column - x) < 0.000001)
            },sleep:{_ in})
            #expect(points.count == 14)
            let start = try #require(points.first), end = try #require(points.last)
            switch orientation {
            case .landscapeRight: #expect(start.x > end.x)
            case .landscapeLeft: #expect(start.x < end.x)
            default: #expect(start.y > end.y)
            }
        }
    }
}
