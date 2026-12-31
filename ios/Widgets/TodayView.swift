import AppIntents
import BodyCore
import SwiftUI
import WidgetKit

/// The Home Screen and Lock Screen widget. Also compiled into the app, whose tests photograph it.
struct TodayView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry
    /// Tests set the size themselves.
    var forced: WidgetFamily?

    private static let green = Color(red: 0.31, green: 0.78, blue: 0.55)

    var body: some View {
        switch forced ?? family {
        case .accessoryCircular: GlanceViews.Circular(entry: entry)
        case .accessoryRectangular: GlanceViews.Rectangular(entry: entry)
        case .accessoryInline: GlanceViews.Inline(entry: entry)
        case .systemMedium: medium.environment(\.colorScheme, .dark)
        case .systemLarge: large.environment(\.colorScheme, .dark)
        default: small.environment(\.colorScheme, .dark)
        }
    }

    // MARK: Numbers

    @ViewBuilder private func headline(_ glance: Glance) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(abs(glance.kcalLeft).formatted()).font(.system(size: 30, weight: .bold, design: .rounded))
                    .foregroundStyle(glance.kcalLeft < 0 ? Color.orange : Color.primary)
                Text(glance.kcalLeft < 0 ? "over" : "left").font(.caption).foregroundStyle(.secondary)
            }
            if let before = glance.beforePlannedText { Text(before).font(.caption2).foregroundStyle(.secondary) }
            Text(glance.proteinText).font(.subheadline.weight(.semibold)).foregroundStyle(Self.green)
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .accessibilityElement(children: .combine)
    }

    private func week(_ glance: Glance) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // Drawn here: a ProgressView is a system control, which the tests' pictures leave out.
            Capsule().fill(.white.opacity(0.15)).frame(height: 4).overlay {
                GeometryReader { box in
                    Capsule().fill(glance.weekSpent ? Color.orange : Self.green).frame(width: box.size.width * min(1, max(0, glance.weekFraction)))
                }
            }
            .accessibilityHidden(true)
            Text(glance.weekText).font(.caption2).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
        }
    }

    private var footer: some View {
        Text([entry.weighInText, (entry.isStale ? "as of " : "") + entry.updatedText].compactMap { $0 }.joined(separator: " · "))
            .font(.caption2).foregroundStyle(entry.isStale ? Color.orange : .secondary).lineLimit(1).minimumScaleFactor(0.7)
    }

    private func macros(_ glance: Glance) -> some View {
        func text(_ left: Int?, _ name: String) -> String? { left.map { $0 < 0 ? "\(name) \(-$0) g over" : "\(name) \($0) g" } }
        return Text([text(glance.fatLeft, "Fat"), text(glance.netCarbsLeft, "Net carbs")].compactMap { $0 }.joined(separator: " · "))
            .font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.7)
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let totals = entry.todayTotals {
                Text("\(Int(totals.eaten.kcal.rounded())) kcal").font(.title3.bold())
                Text("\(Int(totals.eaten.proteinG.rounded())) g protein").font(.subheadline.weight(.semibold)).foregroundStyle(Self.green)
                Text("Goals unavailable").font(.caption2).foregroundStyle(.secondary)
            } else {
                Image(systemName: GlanceViews.icon).foregroundStyle(Self.green)
                Text(entry.snapshot == nil ? "Open Body Tracker once" : "Open to update").font(.subheadline.weight(.semibold))
                if entry.snapshot != nil { Text("Last seen \(entry.updatedText)").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }

    // MARK: Buttons

    private struct Action: Identifiable {
        var id: String
        var title: String
        var detail: String
        var symbol: String
        var intent: any AppIntent
    }

    private func actions(foods: Int) -> [Action] {
        guard let snapshot = entry.snapshot else { return [] }
        var list = snapshot.plannedMeals(on: Day.key(entry.date)).prefix(1).map {
            Action(id: "planned", title: "Eat \($0.slotName)", detail: "\(Int($0.kcal.rounded())) kcal planned", symbol: "checkmark.circle", intent: EatPlannedIntent($0))
        }
        if let last = snapshot.lastMeal {
            list.append(Action(id: "last", title: "Repeat \(last.slotName)", detail: "\(Int(last.kcal.rounded())) kcal", symbol: "arrow.counterclockwise", intent: RepeatMealIntent(last)))
        }
        list += snapshot.usuals.foods.prefix(foods).map {
            Action(id: $0.id.uuidString, title: $0.name, detail: "\($0.amountText) · \(Int($0.kcal.rounded())) kcal", symbol: "plus.circle", intent: LogFoodIntent(FoodEntity($0)))
        }
        return list
    }

    private func button(_ action: Action) -> some View {
        AnyIntentButton(intent: action.intent) {
            HStack(spacing: 6) {
                Image(systemName: action.symbol).foregroundStyle(Self.green)
                VStack(alignment: .leading, spacing: 0) {
                    Text(action.title).font(.caption.weight(.semibold))
                    Text(action.detail).font(.caption2).foregroundStyle(.secondary)
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8).frame(maxWidth: .infinity, minHeight: 34).background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
        }
        .buttonStyle(.plain)
    }

    private var openers: some View {
        HStack(spacing: 6) {
            ForEach([(Screen.voice, "mic.fill", "Voice log"), (.scan, "barcode.viewfinder", "Scan a barcode")], id: \.1) { screen, symbol, label in
                Link(destination: screen.url) {
                    Image(systemName: symbol).frame(maxWidth: .infinity, minHeight: 32).background(.white.opacity(0.08), in: .rect(cornerRadius: 10))
                }
                .accessibilityLabel(label)
            }
        }
    }

    // MARK: Sizes

    @ViewBuilder private var small: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let glance = entry.glance {
                headline(glance)
                Spacer(minLength: 0)
                week(glance)
                footer
            } else { empty; Spacer(minLength: 0) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                if let glance = entry.glance {
                    headline(glance)
                    macros(glance)
                    Spacer(minLength: 0)
                    week(glance)
                    footer
                } else { empty; Spacer(minLength: 0) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(spacing: 6) {
                ForEach(Array(actions(foods: 2).prefix(2))) { button($0) }
                Spacer(minLength: 0)
                openers
            }
            .frame(maxWidth: .infinity)
        }
    }

    private var large: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let glance = entry.glance {
                headline(glance)
                macros(glance)
                week(glance)
            } else { empty }
            ForEach(Array(actions(foods: 5).prefix(4))) { button($0) }
            Spacer(minLength: 0)
            openers
            HStack {
                footer
                Spacer()
                // Their terms ask for this wherever their foods are shown.
                if entry.snapshot?.showsFatSecret == true { Text("Powered by fatsecret").font(.caption2).foregroundStyle(.secondary) }
            }
        }
    }
}

/// `Button(intent:)` needs the concrete type.
private struct AnyIntentButton<Label: View>: View {
    let intent: any AppIntent
    @ViewBuilder let label: () -> Label

    var body: some View { open(intent) }
    private func open(_ intent: some AppIntent) -> AnyView { AnyView(Button(intent: intent, label: label)) }
}
