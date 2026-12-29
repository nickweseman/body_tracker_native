#if DEBUG
import BodyCore
import SwiftUI
import WatchConnectivity
import WidgetKit

// Simulator only: invented data for screenshots, and a scripted run for the paired-simulator test.

enum Demo {
    /// BT_DEMO: main, stale, empty, complications
    static let name = ProcessInfo.processInfo.environment["BT_DEMO"]
    static var snapshot: Snapshot? {
        guard let name, name != "empty" else { return nil }
        return DemoData.snapshot(at: name == "stale" ? .now.addingTimeInterval(-14 * 3600) : .now)
    }
}

/// BT_SCRIPT=1: logs a food, logs a second, takes the second back, eats the planned meal, types a weight.
@MainActor
enum TestScript {
    private static var started = false

    static func step() {
        guard !started, ProcessInfo.processInfo.environment["BT_SCRIPT"] == "1", let snapshot = PhoneLink.shared.snapshot,
              snapshot.usuals.foods.count > 1 else { return }
        started = true
        let phone = PhoneLink.shared, slots = snapshot.slots
        Task {
            let pause = { try? await Task.sleep(for: .seconds(6)) }
            // Two simulators that have just started take a while to find each other.
            for _ in 0..<60 where !WCSession.default.isReachable { try? await Task.sleep(for: .seconds(1)) }
            await pause()
            phone.log(QuickMeals.log(snapshot.usuals.foods[0], slots: slots, at: .now))
            await pause()
            phone.log(QuickMeals.log(snapshot.usuals.foods[1], slots: slots, at: .now))
            await pause()
            phone.undo()
            await pause()
            if let meal = snapshot.planned.first { phone.log(QuickMeals.eat(meal)) }
            await pause()
            phone.log(Event(.weight(lb: 171.3, at: .now, source: .watch), date: Day.key(.now)))
        }
    }
}

/// The complications' own views at their real sizes. A watch face cannot be set up from a script.
struct ComplicationGallery: View {
    var body: some View {
        let entries = [GlanceEntry(date: .now, snapshot: DemoData.snapshot(at: .now)),
                       GlanceEntry(date: .now, snapshot: DemoData.snapshot(at: .now.addingTimeInterval(-14 * 3600))), GlanceEntry(date: .now, snapshot: nil)]
        ScrollView {
            HStack { ForEach(entries.indices, id: \.self) { GlanceViews.Circular(entry: entries[$0]).frame(width: 44, height: 44).background(.gray.opacity(0.25), in: .circle) } }
            ForEach(entries.indices, id: \.self) {
                GlanceViews.Rectangular(entry: entries[$0]).padding(4).frame(width: 160, height: 56).background(.gray.opacity(0.15), in: .rect(cornerRadius: 8))
            }
        }
    }
}
#endif
