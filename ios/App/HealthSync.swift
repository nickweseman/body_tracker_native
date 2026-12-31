import BodyCore
import Combine
import HealthKit
import UIKit

/// Apple Health in both directions. The server decides what belongs in Health and keeps the list of what is
/// still missing; this writes it, reports back, and sends up what other apps and the Watch recorded.
///
/// Background wake-ups only make it sooner. Every run does everything that is due.
@MainActor
final class HealthSync: ObservableObject {
    static let shared = HealthSync()

    struct Status: Decodable {
        struct Failing: Decodable { var entityKind, entityId: String; var error: String? }
        var writesOn: Bool
        var writerState: String
        var writers: [WriterCheck.Writer]
        var checklist: [String: String]
        var optionalWrites: [String]
        var uploadVeto: [String]
        var bandLb: Double
        var outOfBandCount: Int
        var pending: Int
        var oldestPendingAt: Date?
        var lastError: String?
    }

    @Published private(set) var status: Status?
    @Published private(set) var problem: String?
    @Published private(set) var lastRun: Date?
    @Published private(set) var isRunning = false

    let store = HKHealthStore()
    private var again = false
    private var observing = false
    private let defaults = UserDefaults.standard

    /// The signing tool may have left Health out. Then everything else works and this says why.
    static let unavailableReason: String? = {
        if !HKHealthStore.isHealthDataAvailable() { return "This device has no Apple Health." }
        if !Signing.has("com.apple.developer.healthkit") {
            return "This copy of the app was signed without permission for Apple Health. Everything else works."
        }
        return nil
    }()

    static var isAvailable: Bool { unavailableReason == nil }

    // MARK: Permission

    private(set) var askedToWrite: Bool {
        get { defaults.bool(forKey: "healthAskedWrite") }
        set { defaults.set(newValue, forKey: "healthAskedWrite"); objectWillChange.send() }
    }
    private(set) var askedToRead: Bool {
        get { defaults.bool(forKey: "healthAskedRead") }
        set { defaults.set(newValue, forKey: "healthAskedRead"); objectWillChange.send() }
    }

    nonisolated private static func quantity(_ type: HealthType) -> HKQuantityType { HKQuantityType(HKQuantityTypeIdentifier(rawValue: type.identifier)) }
    nonisolated private static func unit(_ type: HealthType) -> HKUnit {
        switch type {
        case .energy: .kilocalorie()
        case .weight: .gramUnit(with: .kilo)
        case .waist: .meterUnit(with: .centi)
        case .sodium: .gramUnit(with: .milli)
        default: .gram()
        }
    }

    private static let steps = HKQuantityType(.stepCount), active = HKQuantityType(.activeEnergyBurned), basal = HKQuantityType(.basalEnergyBurned)
    private static let heart = HKQuantityType(.restingHeartRate), sleep = HKCategoryType(.sleepAnalysis), workout = HKWorkoutType.workoutType()
    private static let activity: [HKSampleType] = [steps, active, basal, heart, sleep, workout]
    /// Food kinds are read only to see whether another app writes them too, and to check this app's own totals.
    private static let readable: Set<HKObjectType> = {
        var types: [HKObjectType] = activity
        for type in HealthType.standard { types.append(quantity(type)) }
        return Set(types)
    }()

    private var optionalTypes: [HealthType] { (status?.optionalWrites ?? []).compactMap(HealthType.init) }

    /// First step: writing food and weight, nothing else.
    func askToWrite(also optional: [HealthType] = []) async {
        guard Self.isAvailable else { return }
        let types: [HKSampleType] = (HealthType.standard + optional).map { Self.quantity($0) }
        do {
            try await store.requestAuthorization(toShare: Set(types), read: [])
            askedToWrite = true
            problem = nil
        } catch { problem = error.localizedDescription }
        await run()
    }

    /// Second step, on its own.
    func askToRead() async {
        guard Self.isAvailable else { return }
        do {
            try await store.requestAuthorization(toShare: [], read: Self.readable)
            askedToRead = true
            problem = nil
        } catch { problem = error.localizedDescription }
        observe()
        await run()
    }

    private var writable: Set<HealthType> {
        Set(HealthType.allCases.filter { store.authorizationStatus(for: Self.quantity($0)) == .sharingAuthorized })
    }

    func isWritable(_ type: HealthType) -> Bool { writable.contains(type) }

    /// iOS never says whether reading was refused; at most it limits how far back it goes.
    var earliestReadable: Date { store.earliestPermittedSampleDate() }

    // MARK: Waking up

    /// On every launch. Without the observers iOS stops waking the app.
    func launch() {
        guard Self.isAvailable, askedToRead else { return }
        observe()
    }

    private func observe() {
        guard !observing, askedToRead else { return }
        observing = true
        for type in Self.activity + [Self.quantity(.weight)] where type != Self.basal {
            store.execute(HKObserverQuery(sampleType: type, predicate: nil) { _, done, error in
                let finished = Done(call: done)
                Task { @MainActor in
                    if error == nil, UIApplication.shared.applicationState == .background {
                        Log.add("woken by Health: \(type.identifier.replacingOccurrences(of: "HKQuantityTypeIdentifier", with: ""))")
                        await HealthSync.shared.run()
                    }
                    // Always, or iOS stops calling after three times.
                    finished.call()
                }
            })
            store.enableBackgroundDelivery(for: type, frequency: .hourly) { ok, error in
                if !ok { Log.add("background delivery off: \(error?.localizedDescription ?? "refused")") }
            }
        }
    }

    private struct Done: @unchecked Sendable { let call: HKObserverQueryCompletionHandler }

    // MARK: One full run

    func run() async {
        guard Self.isAvailable, Vault.isPaired, askedToWrite || askedToRead else { return }
        // A change during a run is looked at right after it.
        guard !isRunning else { again = true; return }
        isRunning = true
        defer { isRunning = false }
        let time = Background("health")
        defer { time.end() }
        repeat {
            again = false
            do {
                let api = Hub.api(timeout: 30)
                status = try await api.get("/v1/native/health/status")
                if askedToWrite { try await write(api) }
                if askedToRead {
                    try await reportWriters(api)
                    try await upload(api)
                }
                status = try await api.get("/v1/native/health/status")
                lastRun = .now
                problem = nil
            } catch {
                problem = (error as? HKError)?.code == .errorDatabaseInaccessible
                    ? "Apple Health is locked with the phone. It goes on when you unlock it." : error.localizedDescription
                Log.add("health run stopped: \(error.localizedDescription)")
            }
        } while again
    }

    // MARK: Writing

    private struct Acks: Encodable { var results: [HealthAck] }
    private struct Ignored: Decodable {}

    private func write(_ api: API) async throws {
        var failed = Set<String>()
        while true {
            let queue = try await api.get("/v1/native/health/pending", as: HealthQueue.self)
            let ops = queue.ops.filter { !failed.contains($0.entityId) }
            guard queue.enabled, !ops.isEmpty else { return }
            var acks: [HealthAck] = []
            for op in ops {
                let ack = try await apply(op)
                if !ack.ok { failed.insert(op.entityId) }
                acks.append(ack)
            }
            let _: Ignored = try await api.send("POST", "/v1/native/health/ack", Acks(results: acks))
            Log.add("health: \(acks.filter(\.ok).count) of \(acks.count) written")
        }
    }

    private func apply(_ op: HealthQueue.Op) async throws -> HealthAck {
        let (plan, refused) = HealthPlan.make(op, writable: writable)
        do {
            var own = ownDeletes
            plan.save.forEach { own.willSave($0.id) }
            plan.delete.forEach { own.willDelete($0) }
            ownDeletes = own
            if !plan.save.isEmpty { try await store.save(plan.save.map(Self.sample)) }
            for id in plan.delete { try await delete(id) }
            return HealthAck(op, saved: plan.save.map(\.id.type), refused: refused, error: nil)
        } catch let error as HKError where error.code == .errorDatabaseInaccessible {
            throw error // locked: stop here, everything stays on the server's list
        } catch {
            return HealthAck(op, saved: [], refused: refused, error: String(error.localizedDescription.prefix(250)))
        }
    }

    nonisolated static func sample(_ s: HealthPlan.Sample) -> HKQuantitySample {
        HKQuantitySample(type: quantity(s.id.type), quantity: HKQuantity(unit: unit(s.id.type), doubleValue: s.value), start: s.at, end: s.at, metadata: [
            HKMetadataKeySyncIdentifier: s.id.text, HKMetadataKeySyncVersion: s.version,
        ])
    }

    nonisolated private static func own(_ id: SyncID) -> NSPredicate {
        NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForObjects(from: HKSource.default()),
            HKQuery.predicateForObjects(withMetadataKey: HKMetadataKeySyncIdentifier, operatorType: .equalTo, value: id.text),
        ])
    }

    func delete(_ id: SyncID) async throws {
        do { _ = try await store.deleteObjects(of: Self.quantity(id.type), predicate: Self.own(id)) }
        catch let error as HKError where error.code == .errorNoData {}
    }

    private var ownDeletes: OwnDeletes {
        get { defaults.data(forKey: "healthOwnDeletes").flatMap { try? JSONDecoder().decode(OwnDeletes.self, from: $0) } ?? OwnDeletes() }
        set { defaults.set(try? JSONEncoder().encode(newValue), forKey: "healthOwnDeletes") }
    }

    // MARK: Who else writes

    private struct WriterReport: Encodable { var state: String; var writers: [WriterCheck.Writer] }

    /// The whole history, not only lately: an app that stopped can start again.
    private func reportWriters(_ api: API) async throws {
        var found: [HealthType: [(name: String, bundleId: String)]] = [:]
        for type in HealthType.standard { found[type] = try await others(Self.quantity(type)) }
        var visible = false
        for type in Self.activity where !visible { visible = try await !others(type).isEmpty }
        let (state, writers) = WriterCheck.judge(foundPerType: found, asked: askedToRead, otherDataVisible: visible)
        status = try await api.send("PUT", "/v1/native/health/writer", WriterReport(state: state.rawValue, writers: writers))
    }

    private func others(_ type: HKSampleType) async throws -> [(name: String, bundleId: String)] {
        let sources = try await HKSourceQueryDescriptor(predicate: .sample(type: type)).result(for: store)
        return sources.filter { $0 != HKSource.default() }.map { ($0.name, $0.bundleIdentifier) }
    }

    // MARK: Reading

    private struct Deleted: Encodable {
        struct Own: Encodable, Hashable { var entityKind, entityId: String }
        var own: [Own]
        var weights: [String]
    }

    /// Reading starts two weeks before the app first asked. Older history is left where it is.
    private var readFrom: Date {
        if let saved = defaults.object(forKey: "healthReadFrom") as? Date { return saved }
        let start = Day.date(Day.adding(-14, to: Hub.today)) ?? .now
        defaults.set(start, forKey: "healthReadFrom")
        return start
    }

    private struct Changes {
        var added: [HKSample] = []
        var deleted: [HKDeletedObject] = []
        var anchor: HKQueryAnchor
        var key: String
    }

    private func changes(_ type: HKSampleType) async throws -> Changes {
        let key = "healthAnchor.\(type.identifier)"
        let anchor = defaults.data(forKey: key).flatMap { try? NSKeyedUnarchiver.unarchivedObject(ofClass: HKQueryAnchor.self, from: $0) }
        let result = try await HKAnchoredObjectQueryDescriptor(
            predicates: [.sample(type: type, predicate: HKQuery.predicateForSamples(withStart: readFrom, end: nil))], anchor: anchor
        ).result(for: store)
        return Changes(added: result.addedSamples, deleted: result.deletedObjects, anchor: result.newAnchor, key: key)
    }

    private func upload(_ api: API) async throws {
        var anchors: [Changes] = []

        // Weigh-ins of other apps, and anything of ours that was deleted by hand.
        var weights: [HealthUpload.Weight] = [], removedWeights: [String] = [], reported: [SyncID] = []
        for type in HealthType.standard + optionalTypes {
            let change = try await changes(Self.quantity(type))
            anchors.append(change)
            for object in change.deleted {
                if let id = (object.metadata?[HKMetadataKeySyncIdentifier] as? String).flatMap(SyncID.init) { reported.append(id) }
                else if type == .weight { removedWeights.append(object.uuid.uuidString.lowercased()) }
            }
            guard type == .weight else { continue }
            for case let sample as HKQuantitySample in change.added where sample.sourceRevision.source != HKSource.default() {
                let kg = sample.quantity.doubleValue(for: .gramUnit(with: .kilo)), source = sample.sourceRevision.source
                guard (20...400).contains(kg) else { continue }
                weights.append(HealthUpload.Weight(externalId: sample.uuid.uuidString.lowercased(), weightKg: kg, measuredAt: sample.startDate,
                                                   sourceName: source.name, bundleId: source.bundleIdentifier))
            }
        }
        var existing = Set<SyncID>()
        for id in Set(reported) {
            let query = HKSampleQueryDescriptor(predicates: [.quantitySample(type: Self.quantity(id.type), predicate: Self.own(id))], sortDescriptors: [], limit: 1)
            if try await !query.result(for: store).isEmpty { existing.insert(id) }
        }
        let byHand = ownDeletes.byHand(reported: reported, existing: existing)
        if !byHand.isEmpty || !removedWeights.isEmpty {
            let own = Set(byHand.flatMap { id in Self.kinds(id.type).map { Deleted.Own(entityKind: $0, entityId: id.entity) } })
            let _: Ignored = try await api.send("POST", "/v1/native/health/deleted", Deleted(own: Array(own), weights: removedWeights))
            Log.add("health: \(byHand.count) own and \(removedWeights.count) other samples were deleted in Health")
        }

        // Daily values. Changes only say which days; the values are always added up anew.
        var changed: [Date] = [], anyDeleted = false
        for type in Self.activity {
            let change = try await changes(type)
            anchors.append(change)
            changed += change.added.map(\.startDate)
            anyDeleted = anyDeleted || !change.deleted.isEmpty
        }
        let days = DirtyDays.range(changed: changed, anyDeleted: anyDeleted, now: .now)
        let metrics = try await daily(days).filter { !(status?.uploadVeto ?? []).contains($0.type) }
        let size = 500
        for start in stride(from: 0, to: max(weights.count, metrics.count), by: size) {
            let part = HealthUpload(weights: Array(weights.dropFirst(start).prefix(size)), metrics: Array(metrics.dropFirst(start).prefix(size)))
            let _: Ignored = try await api.send("POST", "/v1/native/health/upload", part)
        }

        // Only now that the server has it all.
        for change in anchors {
            defaults.set(try? NSKeyedArchiver.archivedData(withRootObject: change.anchor, requiringSecureCoding: true), forKey: change.key)
        }
    }

    /// The list of the server names defaults and entries apart; a sample only has the ID.
    private static func kinds(_ type: HealthType) -> [String] {
        switch type {
        case .weight: ["weight"]
        case .waist: ["waist"]
        default: ["entry", "default"]
        }
    }

    private func daily(_ days: ClosedRange<String>) async throws -> [HealthUpload.Metric] {
        guard let start = Day.date(days.lowerBound) else { return [] }
        let steps = try await sums(Self.steps, .count(), from: start)
        let active = try await sums(Self.active, .kilocalorie(), from: start), basal = try await sums(Self.basal, .kilocalorie(), from: start)
        var metrics = steps.map { HealthUpload.Metric(type: "steps", date: $0.key, value: $0.value.rounded(), measuredAt: Day.date($0.key, hour: 12) ?? start) }
        metrics += active.map {
            HealthUpload.Metric(type: "active_kcal", date: $0.key, value: $0.value.rounded(), measuredAt: Day.date($0.key, hour: 12) ?? start,
                                metadata: .init(basalKcal: basal[$0.key]?.rounded()))
        }

        let since = { (from: Date) in HKQuery.predicateForSamples(withStart: from, end: nil) }
        // From noon two days before, so that a night is never cut in two.
        let sleepStart = start.addingTimeInterval(-36 * 3600)
        let asleep = HKCategoryValueSleepAnalysis.predicateForSamples(equalTo: HKCategoryValueSleepAnalysis.allAsleepValues)
        let sleep = try await HKSampleQueryDescriptor(
            predicates: [.categorySample(type: Self.sleep, predicate: NSCompoundPredicate(andPredicateWithSubpredicates: [since(sleepStart), asleep]))],
            sortDescriptors: []).result(for: store)
        let firstNight = Day.adding(-1, to: days.lowerBound)
        let nights = Sleep.nights(sleep.map { .init(start: $0.startDate, end: $0.endDate) }).filter { $0.date >= firstNight }
        let heart = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: Self.heart, predicate: since(start))], sortDescriptors: []).result(for: store)
        let workouts = try await HKSampleQueryDescriptor(predicates: [.workout(since(start))], sortDescriptors: []).result(for: store)
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        let beats = heart.map { (at: $0.startDate, bpm: $0.quantity.doubleValue(for: perMinute)) }
        let records = workouts.map {
            WorkoutRecord(id: $0.uuid, activity: Int($0.workoutActivityType.rawValue), start: $0.startDate, duration: $0.duration,
                          fromWatch: $0.sourceRevision.productType?.hasPrefix("Watch") ?? false, source: $0.sourceRevision.source.name)
        }
        return metrics + HealthUpload.metrics(nights: nights, heart: RestingHeartRate.daily(beats), workouts: WorkoutRecord.unique(records))
    }

    /// Health's own total per day, which counts steps recorded by both phone and Watch once.
    private func sums(_ type: HKQuantityType, _ unit: HKUnit, from start: Date, only predicate: NSPredicate? = nil) async throws -> [String: Double] {
        let inRange = HKQuery.predicateForSamples(withStart: start, end: nil)
        let all = NSCompoundPredicate(andPredicateWithSubpredicates: [inRange, predicate].compactMap { $0 })
        let collection = try await HKStatisticsCollectionQueryDescriptor(
            predicate: .quantitySample(type: type, predicate: all), options: .cumulativeSum, anchorDate: start, intervalComponents: DateComponents(day: 1)
        ).result(for: store)
        var days: [String: Double] = [:]
        for statistics in collection.statistics() { if let sum = statistics.sumQuantity() { days[Day.key(statistics.startDate)] = sum.doubleValue(for: unit) } }
        return days
    }

    // MARK: Checks a person can look at

    struct Compared: Identifiable {
        var id: String
        var unit: String
        var expected: Double?
        var inHealth: Double?
        /// 1 kcal, half a gram.
        var matches: Bool { abs((expected ?? 0) - (inHealth ?? 0)) <= (id == "energy" ? 1 : 0.5) }
    }

    private struct ExpectedDay: Decodable { var kcal, proteinG, fatG, carbsG, fiberG: Double? }

    /// What this app wrote for a day against what the server has eaten for it.
    func compare(_ day: String) async throws -> [Compared] {
        let expected: ExpectedDay = try await Hub.api().get("/v1/native/health/day?date=\(day)")
        guard let start = Day.date(day) else { return [] }
        let mine = HKQuery.predicateForObjects(from: HKSource.default())
        var rows: [Compared] = []
        for (type, value) in [(HealthType.energy, expected.kcal), (.protein, expected.proteinG), (.fat, expected.fatG), (.carbs, expected.carbsG), (.fiber, expected.fiberG)] {
            let sum = try await sums(Self.quantity(type), Self.unit(type), from: start, only: mine)[day]
            rows.append(Compared(id: type.rawValue, unit: type.unit, expected: value, inHealth: sum))
        }
        return rows
    }

    func reconcile() async throws -> Reconcile.Difference {
        let since = Day.adding(-30, to: Hub.today)
        let ledger: Reconcile.Ledger = try await Hub.api().get("/v1/native/health/ledger?since=\(since)")
        var found = Set<SyncID>()
        for type in HealthType.standard + optionalTypes {
            let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
                HKQuery.predicateForObjects(from: HKSource.default()), HKQuery.predicateForSamples(withStart: Day.date(since), end: nil)])
            let samples = try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: Self.quantity(type), predicate: predicate)], sortDescriptors: []).result(for: store)
            found.formUnion(samples.compactMap { ($0.metadata?[HKMetadataKeySyncIdentifier] as? String).flatMap(SyncID.init) })
        }
        return Reconcile.compare(ledger: ledger.entries.filter { ($0.measuredOn ?? "") > since }, inHealth: found)
    }

    // MARK: Settings kept on the server

    struct SettingsChange: Encodable {
        var healthWrites: Bool?
        var acceptedState: String?
        var optionalWrites: [String]?
        var uploadVeto: [String]?
        var bandLb: Double?
        var checklist: [String: String]?
    }

    func change(_ change: SettingsChange) async {
        do {
            status = try await Hub.api().send("PUT", "/v1/native/settings", change)
            problem = nil
        } catch { problem = error.localizedDescription }
        await run()
    }

    func refreshStatus() async {
        guard Vault.isPaired else { return }
        do { status = try await Hub.api().get("/v1/native/health/status") } catch { problem = error.localizedDescription }
    }

    // MARK: Self-test

    /// Writes, replaces, reads and deletes one made-up sample, then the same as a food correlation, and leaves
    /// nothing behind. The answer to "does Health work in this copy of the app".
    func selfTest() async -> [String] {
        guard Self.isAvailable else { return ["FAIL  \(Self.unavailableReason ?? "")"] }
        guard writable.contains(.energy), writable.contains(.protein) else { return ["FAIL  Writing calories and protein is not allowed yet"] }
        var lines: [String] = []
        let id = SyncID(entity: UUID().uuidString, type: .energy), at = Date.now
        let read = { () async throws -> [HKQuantitySample] in
            try await HKSampleQueryDescriptor(predicates: [.quantitySample(type: Self.quantity(.energy), predicate: Self.own(id))], sortDescriptors: []).result(for: self.store)
        }
        let line = { (ok: Bool, text: String) in lines.append("\(ok ? "PASS" : "FAIL")  \(text)") }
        do {
            try await store.save(Self.sample(.init(id: id, version: 1, value: 1, at: at)))
            line(try await read().count == 1, "write and read back one sample")
            try await store.save(Self.sample(.init(id: id, version: 2, value: 2, at: at)))
            let replaced = try await read()
            line(replaced.count == 1 && replaced.first?.quantity.doubleValue(for: .kilocalorie()) == 2, "a higher version replaces it (\(replaced.count) left)")
            try await store.save(Self.sample(.init(id: id, version: 1, value: 1, at: at)))
            line(try await read().first?.quantity.doubleValue(for: .kilocalorie()) == 2, "an older version changes nothing")
            try await delete(id)
            line(try await read().isEmpty, "delete it")
        } catch { line(false, "sample: \(error.localizedDescription)") }
        do {
            let parts: Set<HKSample> = [Self.sample(.init(id: id, version: 1, value: 1, at: at)),
                                        Self.sample(.init(id: SyncID(entity: id.entity, type: .protein), version: 1, value: 1, at: at))]
            let meal = HKCorrelation(type: HKCorrelationType(.food), start: at, end: at, objects: parts, metadata: [HKMetadataKeyFoodType: "Test"])
            try await store.save(meal)
            try await store.delete(meal)
            let left = try await read().count
            lines.append("NOTE  food correlation: saved and deleted, \(left) of its samples left behind")
            try await delete(id)
            try await delete(SyncID(entity: id.entity, type: .protein))
        } catch { lines.append("NOTE  food correlation: \(error.localizedDescription)") }
        lines.forEach { Log.add("health test \($0)") }
        return lines
    }
}
