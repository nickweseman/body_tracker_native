#if DEBUG
import BodyCore
import Foundation

/// Invented numbers for screenshots.
enum DemoData {
    static func snapshot(at now: Date) -> Snapshot {
        let day = Day.key(.now), yesterday = Day.adding(-1, to: day)
        let names = ["Breakfast", "Lunch", "Dinner", "Snacks"], times = ["11:00", "15:00", "17:00", "19:00"]
        let slots: [Snapshot.Slot] = names.indices.map { Snapshot.Slot(id: UUID(), name: names[$0], defaultTime: times[$0], sortOrder: $0) }

        func meal(_ i: Int, _ date: String, _ items: [String], _ kcal: Double, _ protein: Double) -> Snapshot.Meal {
            Snapshot.Meal(date: date, slotId: slots[i].id, slotName: slots[i].name, items: items, kcal: kcal, proteinG: protein)
        }
        func food(_ name: String, _ grams: Double, _ kcal: Double, _ protein: Double, source: String? = nil) -> Snapshot.Food {
            Snapshot.Food(id: UUID(), name: name, source: source, grams: grams, kcal: kcal, proteinG: protein)
        }

        let start = Day.weekStart(day)
        let full = Nutrients(kcal: 2510, proteinG: 182, fatG: 70, netCarbsG: 260)
        var days: [DayTotals] = (0..<max(0, Day.distance(from: start, to: day))).map { DayTotals(date: Day.adding($0, to: start), eaten: full) }
        days.append(DayTotals(date: day, eaten: Nutrients(kcal: 1105, proteinG: 88, fatG: 31, netCarbsG: 120),
                              planned: Nutrients(kcal: 610, proteinG: 52, fatG: 18, netCarbsG: 61)))

        let foods = [food("Test oats", 80, 304, 10.4), food("Test yogurt", 250, 150, 25),
                     food("Test chicken", 220, 363, 68, source: "fatsecret"), food("Test banana", 120, 107, 1.3)]
        let before: [Snapshot.Meal] = (0..<4).map { meal($0, yesterday, ["Test bowl"], 520, 38) }
        return Snapshot(
            version: 1, cursor: 1, generatedAt: now, date: day,
            targets: Targets(kcalMin: 2400, kcalMax: 2800, proteinG: 180, fatMaxG: 75, netCarbsMaxG: 350),
            days: days, slots: slots,
            planned: [meal(2, day, ["Test chicken", "Test rice"], 610, 52)],
            lastMeal: meal(1, day, ["Test oats", "Test yogurt"], 454, 35),
            yesterday: before,
            usuals: Snapshot.Usuals(version: "demo", foods: foods),
            savedMeals: [],
            lastWeighIn: Snapshot.WeighIn(weightLb: 171.6, measuredAt: now, measuredOn: day, source: "phone"),
            lastCapture: Snapshot.Capture(measuredAt: now, source: "phone"),
            quarantine: Snapshot.Quarantine(count: 1), pendingApprovals: 0,
            health: Snapshot.Health(writesOn: false, pending: 0))
    }
}
#endif
