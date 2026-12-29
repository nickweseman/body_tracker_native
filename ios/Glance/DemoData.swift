#if DEBUG
import BodyCore
import Foundation

/// Invented numbers for screenshots.
enum DemoData {
    static func snapshot(at now: Date) -> Snapshot {
        let day = Day.key(.now), slots = ["Breakfast", "Lunch", "Dinner", "Snacks"].map { ($0, UUID()) }
        let times = ["11:00", "15:00", "17:00", "19:00"]
        func meal(_ i: Int, _ date: String, _ items: [String], _ kcal: Double, _ protein: Double) -> Snapshot.Meal {
            .init(date: date, slotId: slots[i].1, slotName: slots[i].0, items: items, kcal: kcal, proteinG: protein)
        }
        func food(_ name: String, _ grams: Double, _ kcal: Double, _ protein: Double, source: String? = nil) -> Snapshot.Food {
            .init(id: UUID(), name: name, brand: nil, source: source, grams: grams, kcal: kcal, proteinG: protein, byServing: false)
        }
        let start = Day.weekStart(day)
        let before = (0..<max(0, Day.distance(from: start, to: day))).map {
            DayTotals(date: Day.adding($0, to: start), eaten: .init(kcal: 2510, proteinG: 182, fatG: 70, netCarbsG: 260))
        }
        let days = before + [DayTotals(date: day, eaten: .init(kcal: 1105, proteinG: 88, fatG: 31, netCarbsG: 120), planned: .init(kcal: 610, proteinG: 52, fatG: 18, netCarbsG: 61))]
        return Snapshot(
            version: 1, cursor: 1, generatedAt: now, date: day, targets: .init(kcalMin: 2400, kcalMax: 2800, proteinG: 180, fatMaxG: 75, netCarbsMaxG: 350), days: days,
            slots: slots.enumerated().map { .init(id: $1.1, name: $1.0, defaultTime: times[$0], sortOrder: $0) },
            planned: [meal(2, day, ["Test chicken", "Test rice"], 610, 52)], lastMeal: meal(1, day, ["Test oats", "Test yogurt"], 454, 35),
            yesterday: (0..<4).map { meal($0, Day.adding(-1, to: day), ["Test bowl"], 520, 38) },
            usuals: .init(version: "demo", foods: [food("Test oats", 80, 304, 10.4), food("Test yogurt", 250, 150, 25), food("Test chicken", 220, 363, 68, source: "fatsecret"), food("Test banana", 120, 107, 1.3)]),
            savedMeals: [], lastWeighIn: .init(weightLb: 171.6, measuredAt: now, measuredOn: day, source: "phone", readingsThatDay: 1),
            lastCapture: .init(measuredAt: now, source: "phone"), quarantine: .init(count: 1), pendingApprovals: 0, health: .init(writesOn: false, pending: 0))
    }
}
#endif
