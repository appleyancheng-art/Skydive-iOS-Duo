import SwiftUI

/// Duo distribution (2026-12-26). Clip the independent wing to its silhouette.
struct SkydiveEmblem: View {
    let size: CGFloat
    var compact = false

    var body: some View {
        Image(compact ? "SkydiveIcon" : "SkydiveHero")
            .resizable()
            .frame(width:size,height:size)
            .mask { Image("SkydiveMark").resizable() }
            .accessibilityLabel("Skydive")
    }
}
