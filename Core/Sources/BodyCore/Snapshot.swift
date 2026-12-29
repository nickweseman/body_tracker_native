import Foundation

/// `GET /v1/native/snapshot`: all that the widget, watch and complication show.
public struct Snapshot: Codable, Equatable, Sendable {
    public struct Food: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var brand: String?
        /// "fatsecret" foods need the attribution line wherever the phone shows them.
        public var source: String?
        /// What one tap logs.
        public var grams: Double
        public var kcal: Double
        public var proteinG: Double
        public var byServing: Bool

        public var amountText: String {
            if byServing {
                let n = grams / 100
                return "\(n.formatted(.number.precision(.fractionLength(0...2)))) serving\(n == 1 ? "" : "s")"
            }
            return "\(grams.formatted(.number.precision(.fractionLength(0...1)))) g"
        }
    }

    public struct Slot: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        /// "15:00"
        public var defaultTime: String?
        public var sortOrder: Int
    }

    public struct Meal: Codable, Equatable, Sendable {
        public var date: String
        public var slotId: UUID
        public var slotName: String
        public var items: [String]
        public var kcal: Double
        public var proteinG: Double

        public var itemsText: String { items.joined(separator: ", ") }
    }

    public struct Usuals: Codable, Equatable, Sendable {
        public var version: String
        public var foods: [Food]
    }

    public struct SavedMeal: Codable, Equatable, Sendable, Identifiable {
        public var id: UUID
        public var name: String
        public var slotId: UUID?
        public var kcal: Double
        public var proteinG: Double
    }

    public struct WeighIn: Codable, Equatable, Sendable {
        public var weightLb: Double
        public var measuredAt: Date
        public var measuredOn: String
        public var source: String
        public var readingsThatDay: Int
    }

    public struct Capture: Codable, Equatable, Sendable {
        public var measuredAt: Date
        public var source: String
    }

    public struct Quarantine: Codable, Equatable, Sendable {
        public var count: Int
        public var prompt: String?
    }

    public struct Health: Codable, Equatable, Sendable {
        public var writesOn: Bool
        public var pending: Int
        public var oldestPendingAt: Date?
    }

    public var version: Int
    /// From a server sequence: of two snapshots, the higher one is newer. No clock is involved.
    public var cursor: Int
    public var generatedAt: Date
    public var date: String
    public var targets: Targets
    public var days: [DayTotals]
    public var slots: [Slot]
    public var planned: [Meal]
    public var lastMeal: Meal?
    public var yesterday: [Meal]
    public var usuals: Usuals
    public var savedMeals: [SavedMeal]
    public var lastWeighIn: WeighIn?
    public var lastCapture: Capture?
    public var quarantine: Quarantine
    public var pendingApprovals: Int
    public var health: Health

    /// nil when the snapshot is too old to know anything about that day.
    public func glance(on day: String) -> Glance? {
        guard days.contains(where: { $0.date == day }) else { return nil }
        return Glance(on: day, days: days, targets: targets)
    }

    /// Planned meals still belong to their own day after midnight.
    public func plannedMeals(on day: String) -> [Meal] { planned.filter { $0.date == day } }

    public func isStale(at now: Date, zone: TimeZone = .current) -> Bool {
        now.timeIntervalSince(generatedAt) > 12 * 3600 || Day.key(now, in: zone) != Day.key(generatedAt, in: zone)
    }

    /// FatSecret requires its attribution on phone surfaces that show its foods.
    public var showsFatSecret: Bool { usuals.foods.contains { $0.source == "fatsecret" } }

    /// What the numbers will be once waiting events reach the server. Only as much as is known here: the
    /// server's next snapshot replaces it.
    public func applying(_ events: [Event]) -> Snapshot {
        var next = self
        let undone = Set(events.compactMap { if case let .undo(id) = $0.body { id } else { nil } })
        for event in events where !undone.contains(event.id) { next.apply(event) }
        return next
    }

    private mutating func add(_ kcal: Double, _ protein: Double, on day: String, sign: Double = 1) {
        guard let i = days.firstIndex(where: { $0.date == day }) else { return }
        days[i].eaten.kcal += sign * kcal
        days[i].eaten.proteinG += sign * protein
    }

    private mutating func apply(_ event: Event) {
        switch event.body {
        case let .food(id, grams, _):
            guard let food = usuals.foods.first(where: { $0.id == id }), food.grams > 0 else { return }
            add(food.kcal * grams / food.grams, food.proteinG * grams / food.grams, on: event.date ?? date)
        case let .savedMeal(id):
            guard let meal = savedMeals.first(where: { $0.id == id }) else { return }
            add(meal.kcal, meal.proteinG, on: event.date ?? date)
        case let .repeatMeal(fromDate, fromSlot):
            guard let meal = ([lastMeal].compactMap { $0 } + yesterday).first(where: { $0.date == fromDate && $0.slotId == fromSlot })
            else { return }
            add(meal.kcal, meal.proteinG, on: event.date ?? date)
        case .confirmSlot:
            guard let slot = event.slot, let day = event.date,
                  let meal = planned.first(where: { $0.slotId == slot && $0.date == day }),
                  let i = days.firstIndex(where: { $0.date == day }) else { return }
            add(meal.kcal, meal.proteinG, on: day)
            days[i].planned.kcal = max(0, days[i].planned.kcal - meal.kcal)
            days[i].planned.proteinG = max(0, days[i].planned.proteinG - meal.proteinG)
            planned.removeAll { $0.slotId == slot && $0.date == day }
        case .claim, .discard:
            quarantine.count = max(0, quarantine.count - 1)
        case .voice, .weight, .scale, .biometric, .undo:
            break
        }
    }
}
