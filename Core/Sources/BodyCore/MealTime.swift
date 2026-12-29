import Foundation

/// Which day and meal a log made outside the main screens belongs to.
public enum MealTime {
    public struct Assignment: Equatable, Sendable {
        public var date: String
        public var slot: UUID?
        /// Between midnight and 5 the phone asks which day was meant.
        public var asks: Bool
    }

    static func minutes(_ time: String?) -> Int? {
        guard let parts = time?.split(separator: ":").compactMap({ Int($0) }), parts.count >= 2,
              (0..<24).contains(parts[0]), (0..<60).contains(parts[1]) else { return nil }
        return parts[0] * 60 + parts[1]
    }

    /// The slot whose usual time is nearest, the later one on a tie. With the usual 11 AM, 3, 5 and 7 PM that
    /// gives the windows until 1, 1 to 4, 4 to 6, and 6 on. The server does the same for events without a slot.
    public static func slot(at now: Date, in slots: [Snapshot.Slot], zone: TimeZone = .current) -> Snapshot.Slot? {
        let minute = Day.minutes(now, in: zone)
        var best: (slot: Snapshot.Slot, distance: Int, time: Int)?
        for slot in slots {
            guard let time = minutes(slot.defaultTime) else { continue }
            let distance = abs(time - minute)
            if let b = best, distance > b.distance || (distance == b.distance && time < b.time) { continue }
            best = (slot, distance, time)
        }
        return best?.slot ?? slots.max { $0.sortOrder < $1.sortOrder }
    }

    /// After midnight the last meal of the day (Snacks) is what is being eaten, and it still belongs to yesterday.
    public static func assign(at now: Date, slots: [Snapshot.Slot], zone: TimeZone = .current) -> Assignment {
        let today = Day.key(now, in: zone)
        guard Day.hour(now, in: zone) < 5 else {
            return Assignment(date: today, slot: slot(at: now, in: slots, zone: zone)?.id, asks: false)
        }
        let last = slots.max { a, b in
            let first = minutes(a.defaultTime) ?? -1, second = minutes(b.defaultTime) ?? -1
            return first == second ? a.sortOrder < b.sortOrder : first < second
        }
        return Assignment(date: Day.adding(-1, to: today), slot: last?.id, asks: true)
    }
}
