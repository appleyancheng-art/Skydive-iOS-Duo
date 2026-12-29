import SwiftUI
import WidgetKit

/// CarPlay shows small widgets, so this starts a session from the car's screen.
struct CarPlayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind:"SkydiveCarPlay",provider:Provider()) { _ in
            Button(intent:StartCarPlayIntent()) {
                VStack(spacing:8) {
                    SkydiveEmblem(size:64,compact:true)
                    Text("Start").font(.title3.bold()).lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth:.infinity,maxHeight:.infinity)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Start Skydive on CarPlay")
            .containerBackground(.background,for:.widget)
        }
        .configurationDisplayName("Start on CarPlay")
        .description("Start controlling CarPlay by voice.")
        .supportedFamilies([.systemSmall])
    }

    struct Entry: TimelineEntry { let date: Date }
    struct Provider: TimelineProvider {
        func placeholder(in: Context) -> Entry { Entry(date:.now) }
        func getSnapshot(in: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date:.now)) }
        func getTimeline(in: Context, completion: @escaping (Timeline<Entry>) -> Void) {
            completion(Timeline(entries:[Entry(date:.now)],policy:.never))
        }
    }
}
