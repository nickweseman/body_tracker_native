import BodyCore
import RelevanceKit
import SwiftUI
import WidgetKit

@main
struct WatchWidgets: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "Today", provider: Provider()) { entry in
            FamilyView(entry: entry).containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Body Tracker")
        .description("Protein and calories left today.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner, .accessoryInline])
    }
}

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { GlanceEntry(date: .now, snapshot: nil) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(GlanceEntry(date: .now, snapshot: WatchFile.load()?.shown))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        completion(Timeline(entries: GlanceEntry.timeline(WatchFile.load()?.shown, from: .now), policy: .atEnd))
    }

    /// Smart Stack: the morning weigh-in, the first meal, the evening look.
    func relevance() async -> WidgetRelevance<Void> {
        let today = Day.key(.now)
        let times = [0, 1].flatMap { day in
            [(5, 9), (11, 13), (19, 22)].compactMap { from, to -> WidgetRelevanceAttribute<Void>? in
                let key = Day.adding(day, to: today)
                guard let start = Day.date(key, hour: from), let end = Day.date(key, hour: to) else { return nil }
                return WidgetRelevanceAttribute(context: .date(from: start, to: end))
            }
        }
        return WidgetRelevance(times)
    }
}

struct FamilyView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        switch family {
        case .accessoryRectangular: GlanceViews.Rectangular(entry: entry)
        case .accessoryInline: GlanceViews.Inline(entry: entry)
        case .accessoryCorner:
            Text(entry.glance.map { "\($0.proteinLeft)g" } ?? entry.todayTotals.map { "\(Int($0.eaten.kcal.rounded()))" } ?? "–")
                .font(.title3.bold()).widgetCurvesContent()
                .widgetLabel { Text(entry.glance?.kcalText ?? (entry.todayTotals != nil ? "No goals" : "Body Tracker")) }
        default: GlanceViews.Circular(entry: entry)
        }
    }
}
