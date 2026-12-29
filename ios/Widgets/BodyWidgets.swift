import AppIntents
import BodyCore
import SwiftUI
import WidgetKit

@main
struct BodyWidgets: WidgetBundle {
    var body: some Widget {
        TodayWidget()
        VoiceControl()
        ScanControl()
        WeighControl()
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: Provider()) { entry in
            TodayView(entry: entry).containerBackground(for: .widget) { Color(red: 0.059, green: 0.075, blue: 0.102) }
        }
        .configurationDisplayName("Today")
        .description("What is left today, and one-tap logging.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: .now, snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: .now, snapshot: Hub.shown()))
    }

    /// The app and every logged thing ask for a new timeline; in between, one look at the server about every hour.
    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let done = Completion(call: completion)
        Task {
            if Hub.lastSync.map({ Date.now.timeIntervalSince($0) > 45 * 60 }) ?? true { _ = try? await Hub.sync(timeout: 6) }
            done.call(Timeline(entries: GlanceEntry.timeline(Hub.shown(), from: .now), policy: .after(.now.addingTimeInterval(3600))))
        }
    }

    private struct Completion: @unchecked Sendable { let call: (Timeline<GlanceEntry>) -> Void }
}

struct VoiceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Voice") {
            ControlWidgetButton(action: OpenScreenIntent(.voice)) { Label("Voice Log", systemImage: "mic.fill") }
        }
        .displayName("Voice Log")
        .description("Say what you ate.")
    }
}

struct ScanControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Scan") {
            ControlWidgetButton(action: OpenScreenIntent(.scan)) { Label("Scan Barcode", systemImage: "barcode.viewfinder") }
        }
        .displayName("Scan Barcode")
        .description("Open the barcode scanner.")
    }
}

struct WeighControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "Weigh") {
            ControlWidgetButton(action: OpenScreenIntent(.weigh)) { Label("Weigh Now", systemImage: "scalemass.fill") }
        }
        .displayName("Weigh Now")
        .description("Live weight from the body scale.")
    }
}
