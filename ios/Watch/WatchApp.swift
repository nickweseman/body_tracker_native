import BodyCore
import SwiftUI
import WatchKit

@main
struct BodyTrackerWatchApp: App {
    @WKApplicationDelegateAdaptor(WatchDelegate.self) private var delegate

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if Demo.name == "complications" { ComplicationGallery() } else { NavigationStack { MainView() } }
            #else
            NavigationStack { MainView() }
            #endif
        }
    }
}

@MainActor
final class WatchDelegate: NSObject, WKApplicationDelegate {
    func applicationDidFinishLaunching() { PhoneLink.shared.launch() }
    func applicationDidBecomeActive() { PhoneLink.shared.becameActive() }

    /// watchOS starts the app here when the iPhone sent something, so that the complication is right.
    func handle(_ tasks: Set<WKRefreshBackgroundTask>) {
        for task in tasks {
            Task { @MainActor in
                if task is WKWatchConnectivityRefreshBackgroundTask { try? await Task.sleep(for: .seconds(2)) }
                task.setTaskCompletedWithSnapshot(false)
            }
        }
    }
}

let green = Color(red: 0.31, green: 0.78, blue: 0.55)

struct MainView: View {
    @StateObject private var phone = PhoneLink.shared
    /// Read so that raising the wrist the next day draws the next day's meals.
    @Environment(\.scenePhase) private var phase

    var body: some View {
        let _ = phase
        if let snapshot = phone.snapshot {
            List {
                numbers(snapshot)
                if phone.lastID != nil || !phone.store.unsent.isEmpty || (phone.store.phone.canUndo && phone.store.lastUndoable(at: .now) != nil) { outcome }
                quick(snapshot)
                usuals(snapshot)
                weight(snapshot)
            }
            .navigationTitle("Today")
        } else {
            VStack(spacing: 8) {
                Image(systemName: "iphone").font(.title2)
                Text(phone.store.phone.paired ? "Waiting for the numbers from your iPhone" : "Open Body Tracker on your iPhone").multilineTextAlignment(.center)
            }
            .foregroundStyle(.secondary)
        }
    }

    // MARK: Numbers

    private func numbers(_ snapshot: Snapshot) -> some View {
        let entry = GlanceEntry(date: .now, snapshot: snapshot)
        return Section {
            VStack(alignment: .leading, spacing: 1) {
                if let glance = entry.glance {
                    Text(glance.proteinText).font(.title3.bold()).foregroundStyle(green)
                    Text("\(glance.kcalText)\(glance.kcalLeft < 0 ? "" : " kcal")").font(.headline).foregroundStyle(glance.kcalLeft < 0 ? Color.orange : Color.primary)
                    if let before = glance.beforePlannedText { Text(before).font(.caption2).foregroundStyle(.secondary) }
                    ProgressView(value: glance.weekFraction).tint(glance.weekSpent ? .orange : green)
                    Text(glance.weekText).font(.caption2).foregroundStyle(.secondary)
                } else if let totals = entry.todayTotals {
                    Text("\(Int(totals.eaten.kcal.rounded())) kcal eaten").font(.headline)
                    Text("\(Int(totals.eaten.proteinG.rounded())) g protein").font(.subheadline.bold()).foregroundStyle(green)
                    Text("Goals unavailable").font(.caption2).foregroundStyle(.secondary)
                } else { Text("Open the app on your iPhone to update.") }
                Text("\(entry.isStale ? "Old: " : "")as of \(entry.updatedText)").font(.caption2).foregroundStyle(entry.isStale ? Color.orange : Color.secondary)
            }
            .listRowBackground(Color.clear)
        }
    }

    // MARK: What the last tap came to

    private var outcome: some View {
        Section {
            if let id = phone.lastID {
                let answer = phone.store.outcome(of: id)
                if let answer, answer.refused {
                    Label(answer.summary ?? "Not logged", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else {
                    Label(answer?.summary ?? (answer == nil ? "Waiting for iPhone" : "On iPhone, waiting for the server"),
                          systemImage: answer?.summary == nil ? "clock" : "checkmark").foregroundStyle(answer?.summary == nil ? Color.secondary : green)
                }
            } else if !phone.store.unsent.isEmpty {
                Label("Waiting for iPhone", systemImage: "clock").foregroundStyle(.secondary)
            }
            if phone.store.phone.canUndo, phone.store.lastUndoable(at: .now) != nil { Button("Undo last log", systemImage: "arrow.uturn.backward") { phone.undo() } }
        }
        .font(.footnote)
    }

    // MARK: Logging

    private func quick(_ snapshot: Snapshot) -> some View {
        let quick = QuickMeals(snapshot, at: .now)
        return Section("Log") {
            TextFieldLink(prompt: Text("What did you eat?")) {
                Label("Say it", systemImage: "mic.fill").foregroundStyle(green)
            } onSubmit: { text in
                let when = MealTime.assign(at: .now, slots: snapshot.slots)
                if !text.isEmpty { phone.log(Event(.voice(text), date: when.date, slot: when.slot)) }
            }
            ForEach(quick.planned, id: \.slotId) { meal in
                row("Eat \(meal.slotName)", meal.itemsText, meal.kcal, "checkmark.circle") { phone.log(QuickMeals.eat(meal)) }
            }
            if let last = quick.last {
                row("Repeat last meal", last.itemsText, last.kcal, "arrow.counterclockwise") { phone.log(QuickMeals.again(last, slots: snapshot.slots, at: .now)) }
            }
            if let before = quick.yesterday {
                row("Yesterday’s \(before.slotName)", before.itemsText, before.kcal, "calendar") { phone.log(QuickMeals.again(before, slots: snapshot.slots, at: .now)) }
            }
        }
    }

    private func usuals(_ snapshot: Snapshot) -> some View {
        Section {
            ForEach(snapshot.usuals.foods.prefix(12)) { food in
                row(food.name, food.amountText, food.kcal, "plus.circle") { phone.log(QuickMeals.log(food, slots: snapshot.slots, at: .now)) }
            }
        } header: { Text("Usual foods") } footer: {
            Text((snapshot.isStale(at: .now) ? "Old list, from " : "From ") + GlanceEntry(date: .now, snapshot: snapshot).updatedText)
        }
    }

    private func row(_ title: String, _ detail: String, _ kcal: Double, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Image(systemName: symbol).foregroundStyle(green)
                VStack(alignment: .leading, spacing: 0) {
                    Text(title).lineLimit(2)
                    Text("\(detail) · \(Int(kcal.rounded())) kcal").font(.caption2).foregroundStyle(.secondary).lineLimit(2)
                }
            }
        }
    }

    // MARK: Weight

    private func weight(_ snapshot: Snapshot) -> some View {
        Section("Weight") {
            if let last = snapshot.lastWeighIn {
                VStack(alignment: .leading, spacing: 0) {
                    Text("\(last.weightLb.formatted(.number.precision(.fractionLength(1)))) lb").font(.headline)
                    Text("\(last.measuredAt.formatted(.dateTime.month(.abbreviated).day().hour().minute())) · \(CaptureSource.text(last.source))").font(.caption2).foregroundStyle(.secondary)
                }
            }
            if snapshot.quarantine.count > 0 {
                Label("\(snapshot.quarantine.count) held. Look on iPhone.", systemImage: "questionmark.circle").foregroundStyle(.orange).font(.footnote)
            }
            NavigationLink { WeightEntry(start: snapshot.lastWeighIn?.weightLb ?? 180) } label: { Label("Type a weight", systemImage: "scalemass") }
        }
    }
}

struct WeightEntry: View {
    @Environment(\.dismiss) private var dismiss
    @State private var tenths: Double

    init(start: Double) { _tenths = State(initialValue: (start * 10).rounded()) }

    private var pounds: Double { tenths.rounded() / 10 }

    var body: some View {
        VStack(spacing: 10) {
            Text("\(pounds.formatted(.number.precision(.fractionLength(1)))) lb").font(.title.bold()).monospacedDigit()
                .focusable()
                .digitalCrownRotation($tenths, from: 500, through: 7000, by: 1, sensitivity: .medium, isHapticFeedbackEnabled: true)
                .accessibilityValue("\(pounds) pounds")
            HStack {
                Button("−") { tenths -= 1 }.accessibilityLabel("Less")
                Button("+") { tenths += 1 }.accessibilityLabel("More")
            }
            Button("Log") {
                PhoneLink.shared.log(Event(.weight(lb: pounds, at: .now, source: .watch), date: Day.key(.now)))
                dismiss()
            }
            .tint(green)
        }
        .navigationTitle("Weight")
    }
}
