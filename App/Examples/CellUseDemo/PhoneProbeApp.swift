import PhoneProbeCore
import SwiftUI
import UIKit

@main
struct PhoneProbeApp: App {
    init() {
        SessionActivity.clearPreviousSessions()
        ContinuedWork.shared.prepareConfiguration()
        StartCarPlayIntent.start = { SkydiveLaunch.shared.request(car:true) }
        StartCarPlayIntent.unlocked = { UIApplication.shared.isProtectedDataAvailable }
    }
    var body: some Scene {
        WindowGroup { GlideHome() }
    }
}
