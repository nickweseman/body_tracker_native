import Foundation

/// What the phone tells the Watch. The Watch has no server access of its own.
public struct PhoneState: Codable, Equatable, Sendable {
    public struct Handled: Codable, Equatable, Sendable {
        public var id: UUID
        /// The server's words: "Eggs · 140 kcal · Breakfast". nil while the phone is still waiting for it.
        public var summary: String?
        public var refused: Bool

        public init(id: UUID, summary: String?, refused: Bool) {
            self.id = id
            self.summary = summary
            self.refused = refused
        }
    }

    public var sentAt: Date
    public var paired: Bool
    /// nil until the phone has one.
    public var snapshot: Snapshot?
    /// Watch events the phone has safely stored.
    public var handled: [Handled]
    /// False in fallback API-token mode where Watch undo is unsupported and hidden.
    public var canUndo: Bool

    public init(sentAt: Date = .now, paired: Bool = false, snapshot: Snapshot? = nil, handled: [Handled] = [], canUndo: Bool = true) {
        self.sentAt = sentAt
        self.paired = paired
        self.snapshot = snapshot
        self.handled = handled
        self.canUndo = canUndo
    }

    private enum CodingKeys: String, CodingKey {
        case sentAt, paired, snapshot, handled, canUndo
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        sentAt = try c.decode(Date.self, forKey: .sentAt)
        paired = try c.decode(Bool.self, forKey: .paired)
        snapshot = try c.decodeIfPresent(Snapshot.self, forKey: .snapshot)
        handled = try c.decodeIfPresent([Handled].self, forKey: .handled) ?? []
        canUndo = try c.decodeIfPresent(Bool.self, forKey: .canUndo) ?? true
    }
}

public enum WatchMessage {
    public static let stateKey = "state", eventsKey = "events", requestKey = "request"
    /// WatchConnectivity refuses large messages; the documented limit for a message is 64 KB.
    public static let limit = 60_000

    public static func encode(_ value: some Encodable) -> Data? { try? ISO.encoder().encode(value) }
    public static func decode<T: Decodable>(_ type: T.Type, from value: Any?) -> T? {
        (value as? Data).flatMap { try? ISO.decoder().decode(type, from: $0) }
    }

    /// The Watch shows a dozen foods; a longer list only costs space. Shortened further if it still does not fit.
    public static func encode(fitting state: PhoneState) -> Data? {
        for foods in [12, 8, 4, 0] {
            var smaller = state
            if var snapshot = state.snapshot {
                snapshot.usuals.foods = Array(snapshot.usuals.foods.prefix(foods))
                snapshot.savedMeals = Array(snapshot.savedMeals.prefix(foods))
                smaller.snapshot = snapshot
            }
            if let data = encode(smaller), data.count <= limit { return data }
        }
        return nil
    }
}

/// The Watch's own side: the last state from the phone and the taps the phone has not confirmed.
public struct WatchStore: Codable, Equatable, Sendable {
    public private(set) var phone = PhoneState(sentAt: .distantPast)
    public private(set) var unsent: [Event] = []
    /// Logged here lately, newest last, for the undo button.
    public private(set) var recent: [Event] = []

    public init() {}

    public mutating func log(_ event: Event) {
        unsent.append(event)
        if case .undo = event.body { return }
        recent = Array((recent + [event]).suffix(10))
    }

    /// Yesterday's last log is not "the last" any more.
    public func lastUndoable(at now: Date) -> Event? {
        recent.last.flatMap { now.timeIntervalSince($0.capturedAt) <= Outbox.undoLastWithin ? $0 : nil }
    }

    /// Takes back the last log from this Watch. A tap still here is simply dropped.
    public mutating func undoLast(at now: Date) -> Event? {
        guard let last = lastUndoable(at: now) else { return nil }
        recent.removeLast()
        if let i = unsent.firstIndex(where: { $0.id == last.id }) {
            // It may already be on its way, so the phone is told either way; undo-before-event is understood.
            unsent.remove(at: i)
        }
        unsent.append(Event(.undo(event: last.id), at: now))
        return last
    }

    /// Older states can arrive after newer ones. Returns whether it was used.
    @discardableResult
    public mutating func receive(_ state: PhoneState) -> Bool {
        guard state.sentAt >= phone.sentAt else { return false }
        phone = state
        let known = Set(state.handled.map(\.id))
        unsent.removeAll { known.contains($0.id) }
        return true
    }

    /// The phone's numbers plus what was tapped here since. Undoing hides the log again at once.
    public var shown: Snapshot? { phone.snapshot?.applying(unsent) }

    public func outcome(of id: UUID) -> PhoneState.Handled? { phone.handled.first { $0.id == id } }
}

/// The meals the Watch and widget offer with one tap.
public struct QuickMeals: Equatable, Sendable {
    /// Planned for today, in order.
    public var planned: [Snapshot.Meal]
    /// The last meal eaten today, else the same one yesterday.
    public var last: Snapshot.Meal?
    /// What was eaten yesterday in the meal it is now.
    public var yesterday: Snapshot.Meal?

    public init(_ snapshot: Snapshot, at now: Date, zone: TimeZone = .current) {
        let slot = MealTime.assign(at: now, slots: snapshot.slots, zone: zone)
        let day = Day.key(now, in: zone)
        planned = snapshot.plannedMeals(on: day)
        last = snapshot.lastMeal
        let before = Day.adding(-1, to: slot.date)
        yesterday = snapshot.yesterday.first { $0.slotId == slot.slot && $0.date == before }
    }

    public static func eat(_ meal: Snapshot.Meal) -> Event { Event(.confirmSlot, date: meal.date, slot: meal.slotId) }

    /// Repeats a meal now, in the meal it is now.
    public static func again(_ meal: Snapshot.Meal, slots: [Snapshot.Slot], at now: Date, zone: TimeZone = .current) -> Event {
        let when = MealTime.assign(at: now, slots: slots, zone: zone)
        return Event(.repeatMeal(fromDate: meal.date, fromSlot: meal.slotId), date: when.date, slot: when.slot ?? meal.slotId, at: now)
    }

    public static func log(_ food: Snapshot.Food, slots: [Snapshot.Slot], at now: Date, zone: TimeZone = .current) -> Event {
        let when = MealTime.assign(at: now, slots: slots, zone: zone)
        return Event(.food(id: food.id, grams: food.grams, estimated: false), date: when.date, slot: when.slot, at: now)
    }
}
