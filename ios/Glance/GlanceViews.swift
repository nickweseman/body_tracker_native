import BodyCore
import SwiftUI
import WidgetKit

/// The small views shared by the Lock Screen, the Watch's complications and its Smart Stack.
struct GlanceEntry: TimelineEntry {
    var date: Date
    /// nil: nothing known on this device yet.
    var snapshot: Snapshot?
    var relevance: TimelineEntryRelevance?

    var glance: Glance? { snapshot?.glance(on: Day.key(date)) }
    var todayTotals: DayTotals? { snapshot?.days.first { $0.date == Day.key(date) } }
    var isStale: Bool { snapshot?.isStale(at: date) ?? false }

    /// "7:12 AM", or with its day when that is not today.
    var updatedText: String {
        guard let at = snapshot?.generatedAt else { return "Open the app" }
        return Day.key(at) == Day.key(date) ? at.formatted(date: .omitted, time: .shortened)
            : at.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    var weighInText: String? {
        snapshot?.lastWeighIn.map { "\($0.weightLb.formatted(.number.precision(.fractionLength(1)))) lb" }
    }

    /// Now, and just after each of the next two midnights, when the day and maybe the week start over.
    static func timeline(_ snapshot: Snapshot?, from now: Date) -> [GlanceEntry] {
        let first = Day.nextMidnight(after: now)
        return [now, first, Day.nextMidnight(after: first)].map { GlanceEntry(date: $0, snapshot: snapshot, relevance: relevance(at: $0)) }
    }

    private static func relevance(at date: Date) -> TimelineEntryRelevance? {
        let hour = Day.hour(date)
        return TimelineEntryRelevance(score: (5..<9).contains(hour) || (11..<13).contains(hour) || (19..<22).contains(hour) ? 60 : 10)
    }
}

enum GlanceViews {
    static let icon = "circle.dotted.and.circle"

    /// Protein first: it is the one to reach.
    struct Circular: View {
        let entry: GlanceEntry

        var body: some View {
            if let glance = entry.glance {
                VStack(spacing: -1) {
                    Text("\(glance.proteinLeft)").font(.system(size: 17, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                    Text("g left").font(.system(size: 9))
                }
                .opacity(entry.isStale ? 0.6 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(glance.proteinText)
            } else if let totals = entry.todayTotals {
                VStack(spacing: -1) {
                    Text("\(Int(totals.eaten.kcal.rounded()))").font(.system(size: 15, weight: .bold, design: .rounded)).minimumScaleFactor(0.6)
                    Text("kcal").font(.system(size: 9))
                }
                .opacity(entry.isStale ? 0.6 : 1)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(Int(totals.eaten.kcal.rounded())) calories eaten, goals unavailable")
            } else {
                Image(systemName: icon).font(.title3)
            }
        }
    }

    struct Rectangular: View {
        let entry: GlanceEntry

        var body: some View {
            VStack(alignment: .leading, spacing: 1) {
                if let glance = entry.glance {
                    Text(glance.proteinLeft == 0 ? "Protein done" : "\(glance.proteinLeft) g protein left").font(.headline).widgetAccentable()
                    Text("\(glance.kcalText)\(glance.kcalLeft < 0 ? "" : " kcal")").monospacedDigit()
                    Text([entry.weighInText, entry.isStale ? "as of \(entry.updatedText)" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                } else if let totals = entry.todayTotals {
                    Text("\(Int(totals.eaten.kcal.rounded())) kcal eaten").font(.headline).widgetAccentable()
                    Text("\(Int(totals.eaten.proteinG.rounded())) g protein · No goals").monospacedDigit()
                    Text([entry.weighInText, entry.isStale ? "as of \(entry.updatedText)" : nil].compactMap { $0 }.joined(separator: " · "))
                        .font(.caption2).foregroundStyle(.secondary)
                } else {
                    Label("Body Tracker", systemImage: icon).font(.headline)
                    Text(entry.snapshot == nil ? "Open the app once" : "Open to update").foregroundStyle(.secondary)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    struct Inline: View {
        let entry: GlanceEntry

        var body: some View {
            if let glance = entry.glance {
                Text("\(glance.proteinText) · \(glance.kcalText)")
            } else if let totals = entry.todayTotals {
                Text("\(Int(totals.eaten.kcal.rounded())) kcal · No goals")
            } else {
                Label("Body Tracker", systemImage: icon)
            }
        }
    }
}
