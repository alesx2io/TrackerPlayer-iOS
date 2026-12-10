#if YE_WIDGET_TEST
import AppIntents
import SwiftUI
import WidgetKit

// Solo nelle IPA di prova (YE_WIDGET_TEST): quattro widget, ognuno con un pezzo in più del widget vero.
// Quali si disegnano e quali restano grigi dice quale pezzo iOS rifiuta su quel telefono.

struct YeTestEntry: TimelineEntry {
    let date: Date
    let title: String
    let image: UIImage?
}

struct YeTestProvider: TimelineProvider {
    let name: String
    let usesData: Bool

    func placeholder(in context: Context) -> YeTestEntry { YeTestEntry(date: Date(), title: "…", image: nil) }
    func getSnapshot(in context: Context, completion: @escaping (YeTestEntry) -> Void) { completion(entry()) }
    func getTimeline(in context: Context, completion: @escaping (Timeline<YeTestEntry>) -> Void) {
        YeAppGroup.captureWidgetErrors()
        let entry = entry()
        YeAppGroup.recordWidgetRun(name, entry.title)
        completion(Timeline(entries: [entry], policy: .after(Date().addingTimeInterval(900))))
    }

    private func entry() -> YeTestEntry {
        guard usesData else { return YeTestEntry(date: Date(), title: "ok", image: nil) }
        return YeTestEntry(date: Date(), title: WidgetDataManager.shared.getCurrentTrack()?.title ?? "no song",
                           image: WidgetDataManager.shared.getArtwork().flatMap { YeWidgetImage.load($0, maxPixels: 200) })
    }
}

private struct YeTestLabel: View {
    let name: String
    let title: String
    var body: some View {
        VStack(alignment: .leading) {
            Text(verbatim: name).font(.headline)
            Text(verbatim: title).font(.caption).lineLimit(2)
        }
    }
}

struct YeTest1: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "YeTest1", provider: YeTestProvider(name: "Test 1", usesData: false)) { entry in
            YeTestLabel(name: "Test 1", title: entry.title).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: "Test 1 · text")).supportedFamilies([.systemSmall])
    }
}

struct YeTest2: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "YeTest2", provider: YeTestProvider(name: "Test 2", usesData: true)) { entry in
            YeTestLabel(name: "Test 2", title: entry.title).containerBackground(.background, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: "Test 2 · song")).supportedFamilies([.systemSmall])
    }
}

struct YeTest3: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "YeTest3", provider: YeTestProvider(name: "Test 3", usesData: true)) { entry in
            VStack(alignment: .leading) {
                if let image = entry.image { Image(uiImage: image).resizable().frame(width: 56, height: 56) }
                YeTestLabel(name: "Test 3", title: entry.title)
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: "Test 3 · cover")).supportedFamilies([.systemSmall])
    }
}

struct YeTest4: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "YeTest4", provider: YeTestProvider(name: "Test 4", usesData: true)) { entry in
            VStack(alignment: .leading) {
                YeTestLabel(name: "Test 4", title: entry.title)
                Button(intent: YeWidgetPlayPauseIntent()) { Image(systemName: "playpause.fill") }
            }
            .containerBackground(.background, for: .widget)
        }
        .configurationDisplayName(Text(verbatim: "Test 4 · button")).supportedFamilies([.systemSmall])
    }
}
#endif
