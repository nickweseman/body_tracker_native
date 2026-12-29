import Foundation

/// Turning Health samples into daily values.
public enum Sleep {
    /// A stretch marked asleep, in any stage. "In bed" and "awake" are left out before this.
    public struct Stretch: Equatable, Sendable {
        public var start, end: Date
        public init(start: Date, end: Date) {
            self.start = start
            self.end = end
        }
    }

    public struct Session: Codable, Equatable, Sendable {
        /// First asleep to final wake.
        public var start, end: Date
        /// Time asleep in between.
        public var minutes: Int
    }

    public struct Night: Equatable, Sendable {
        /// The evening it began, also when that was after midnight.
        public var date: String
        public var main: Session
        public var naps: [Session]
    }

    /// Awake longer than this and it is another sleep.
    static let gap: TimeInterval = 2 * 3600

    /// Overlaps between phone, Watch and other apps count once.
    static func sessions(_ stretches: [Stretch]) -> [Session] {
        var merged: [Stretch] = []
        for s in stretches.filter({ $0.end > $0.start }).sorted(by: { $0.start < $1.start }) {
            if let last = merged.last, s.start <= last.end {
                merged[merged.count - 1].end = max(last.end, s.end)
            } else {
                merged.append(s)
            }
        }
        var groups: [[Stretch]] = []
        for s in merged {
            if let last = groups.last?.last, s.start.timeIntervalSince(last.end) <= gap {
                groups[groups.count - 1].append(s)
            } else {
                groups.append([s])
            }
        }
        return groups.map { group in
            let asleep = group.reduce(0) { $0 + $1.end.timeIntervalSince($1.start) }
            return Session(start: group[0].start, end: group[group.count - 1].end, minutes: Int((asleep / 60).rounded()))
        }
    }

    /// Noon to noon belongs together. The longest sleep is the night; the rest are naps, never added to it.
    public static func nights(_ stretches: [Stretch], in zone: TimeZone = .current) -> [Night] {
        let byDay = Dictionary(grouping: sessions(stretches)) { Day.key($0.start.addingTimeInterval(-12 * 3600), in: zone) }
        return byDay.keys.sorted().compactMap { day in
            let all = byDay[day]!
            guard let main = all.max(by: { $0.minutes < $1.minutes }) else { return nil }
            // A lone afternoon nap is not a night.
            let hour = Day.hour(main.start, in: zone)
            guard main.minutes >= 180 || hour >= 19 || hour < 6 else { return nil }
            return Night(date: day, main: main, naps: all.filter { $0 != main })
        }
    }
}

public enum RestingHeartRate {
    /// The Watch works this out itself and corrects it during the day, so the last value is the day's.
    public static func daily(_ samples: [(at: Date, bpm: Double)], in zone: TimeZone = .current) -> [String: (at: Date, bpm: Double)] {
        samples.reduce(into: [:]) { days, sample in
            let key = Day.key(sample.at, in: zone)
            if days[key].map({ sample.at > $0.at }) ?? true { days[key] = sample }
        }
    }
}

public struct WorkoutRecord: Equatable, Sendable {
    public var id: UUID
    public var activity: Int
    public var start: Date
    public var duration: TimeInterval
    public var fromWatch: Bool
    public var source: String

    public init(id: UUID, activity: Int, start: Date, duration: TimeInterval, fromWatch: Bool, source: String) {
        self.id = id
        self.activity = activity
        self.start = start
        self.duration = duration
        self.fromWatch = fromWatch
        self.source = source
    }

    /// The same workout recorded by phone and Watch: same activity, start and length within a minute. The
    /// Watch's copy is kept, and always the same one, so a second look changes nothing.
    public static func unique(_ all: [WorkoutRecord]) -> [WorkoutRecord] {
        var kept: [WorkoutRecord] = []
        for w in all.sorted(by: { ($0.fromWatch ? 0 : 1, $0.id.uuidString) < ($1.fromWatch ? 0 : 1, $1.id.uuidString) })
        where !kept.contains(where: {
            $0.activity == w.activity && abs($0.start.timeIntervalSince(w.start)) <= 60 && abs($0.duration - w.duration) <= 60
        }) {
            kept.append(w)
        }
        return kept.sorted { $0.start < $1.start }
    }
}

/// Which days to add up again. New samples name their day; a deleted one does not, so a deletion means looking
/// at the last two weeks.
public enum DirtyDays {
    public static func range(changed: [Date], anyDeleted: Bool, now: Date, in zone: TimeZone = .current) -> ClosedRange<String> {
        let today = Day.key(now, in: zone)
        let oldest = Day.adding(-90, to: today)
        let base = Day.adding(anyDeleted ? -13 : -2, to: today)
        let first = changed.map { Day.key($0, in: zone) }.min().map { min($0, base) } ?? base
        return max(first, oldest)...today
    }
}

/// `POST /v1/native/health/upload`
public struct HealthUpload: Codable, Equatable, Sendable {
    public struct Weight: Codable, Equatable, Sendable {
        public var externalId: String
        public var weightKg: Double
        public var measuredAt: Date
        public var sourceName: String
        public var bundleId: String

        public init(externalId: String, weightKg: Double, measuredAt: Date, sourceName: String, bundleId: String) {
            self.externalId = externalId
            self.weightKg = weightKg
            self.measuredAt = measuredAt
            self.sourceName = sourceName
            self.bundleId = bundleId
        }
    }

    public struct Metric: Codable, Equatable, Sendable {
        public struct Extra: Codable, Equatable, Sendable {
            public var start, end: Date?
            public var naps: [Sleep.Session]?
            public var basalKcal: Double?
            public var activity: Int?

            public init(start: Date? = nil, end: Date? = nil, naps: [Sleep.Session]? = nil, basalKcal: Double? = nil, activity: Int? = nil) {
                self.start = start
                self.end = end
                self.naps = naps
                self.basalKcal = basalKcal
                self.activity = activity
            }
        }

        /// steps, active_kcal, sleep_min, resting_hr or workout
        public var type: String
        public var date: String
        public var value: Double
        public var measuredAt: Date
        public var externalId: String?
        public var sourceName: String?
        public var metadata: Extra?

        public init(type: String, date: String, value: Double, measuredAt: Date, externalId: String? = nil,
                    sourceName: String? = nil, metadata: Extra? = nil) {
            self.type = type
            self.date = date
            self.value = value
            self.measuredAt = measuredAt
            self.externalId = externalId
            self.sourceName = sourceName
            self.metadata = metadata
        }
    }

    public var weights: [Weight]
    public var metrics: [Metric]

    public init(weights: [Weight] = [], metrics: [Metric] = []) {
        self.weights = weights
        self.metrics = metrics
    }

    public static func metrics(nights: [Sleep.Night], heart: [String: (at: Date, bpm: Double)], workouts: [WorkoutRecord],
                               in zone: TimeZone = .current) -> [Metric] {
        nights.map {
            Metric(type: "sleep_min", date: $0.date, value: Double($0.main.minutes), measuredAt: $0.main.start,
                   metadata: .init(start: $0.main.start, end: $0.main.end, naps: $0.naps.isEmpty ? nil : $0.naps))
        } + heart.sorted { $0.key < $1.key }.map {
            Metric(type: "resting_hr", date: $0.key, value: $0.value.bpm, measuredAt: $0.value.at)
        } + workouts.map {
            Metric(type: "workout", date: Day.key($0.start, in: zone), value: ($0.duration / 60).rounded(), measuredAt: $0.start,
                   externalId: $0.id.uuidString.lowercased(), sourceName: $0.source, metadata: .init(activity: $0.activity))
        }
    }
}

/// Should-be compared with what is in Health, after a reinstall lost this phone's own notes.
public enum Reconcile {
    public struct Ledger: Codable, Sendable {
        public struct Entry: Codable, Equatable, Sendable {
            public var entityKind: String
            public var entityId: String
            public var revision: Int
            public var state: String
            public var types: [String]
            public var measuredOn: String?
        }
        public var entries: [Entry]
    }

    public struct Difference: Equatable, Sendable {
        /// Written once and gone now. Reported, never written again by itself.
        public var missing: [SyncID] = []
        /// In Health though the entry was deleted.
        public var extra: [SyncID] = []
        public var matching = 0
        public var isClean: Bool { missing.isEmpty && extra.isEmpty }
    }

    public static func compare(ledger: [Ledger.Entry], inHealth: Set<SyncID>) -> Difference {
        var result = Difference()
        var expected = Set<SyncID>()
        for entry in ledger where entry.state == "written" || entry.state == "partial" {
            for type in entry.types.compactMap(HealthType.init) { expected.insert(SyncID(entity: entry.entityId, type: type)) }
        }
        result.matching = expected.intersection(inHealth).count
        result.missing = expected.subtracting(inHealth).sorted { $0.text < $1.text }
        result.extra = inHealth.subtracting(expected).sorted { $0.text < $1.text }
        return result
    }
}
