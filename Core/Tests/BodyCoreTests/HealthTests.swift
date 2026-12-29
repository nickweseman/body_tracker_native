import Foundation
import Testing
@testable import BodyCore

@Suite struct HealthPlanTests {
    let entry = "1b4e28ba-2fa1-11d2-883f-0016d3cca427"
    let when = at("2026-12-29T17:00:00Z")
    let all = Set(HealthType.standard)

    func write(_ revision: Int, _ values: HealthQueue.Values, kind: String = "entry", partial: [String]? = nil) -> HealthQueue.Op {
        .init(entityKind: kind, entityId: entry, revision: revision, op: "write", at: when, measuredOn: "2026-12-29", values: values, partial: partial)
    }

    @Test func carbsAreTheTotalWithFiberBeside() {
        let (plan, refused) = HealthPlan.make(write(3, .init(kcal: 380, proteinG: 13, fatG: 7, carbsG: 60, fiberG: 10)), writable: all)
        #expect(refused.isEmpty)
        #expect(plan.save.map(\.id.type) == [.energy, .protein, .fat, .carbs, .fiber])
        #expect(plan.save.map(\.value) == [380, 13, 7, 60, 10])
        #expect(plan.save.allSatisfy { $0.version == 3 && $0.at == when })
        #expect(plan.save[0].id.text == "bodytracker:\(entry):energy")
        #expect(plan.delete.isEmpty)
    }

    @Test func aValueThatWentAwayIsDeleted() {
        let (plan, _) = HealthPlan.make(write(4, .init(kcal: 100, proteinG: 1, fatG: 0, carbsG: 20)), writable: all)
        #expect(plan.save.map(\.id.type) == [.energy, .protein, .carbs])
        #expect(plan.delete.map(\.type) == [.fat, .fiber])
    }

    @Test func deleteTakesEveryKind() {
        let op = HealthQueue.Op(entityKind: "entry", entityId: entry, revision: 5, op: "delete")
        #expect(HealthPlan.make(op, writable: all).plan == HealthPlan(save: [], delete: [.energy, .protein, .fat, .carbs, .fiber].map { SyncID(entity: entry, type: $0) }))
        let blocked = HealthPlan.make(op, writable: [])
        #expect(!HealthAck(op, saved: [], refused: blocked.refused, error: nil).ok, "Without permission iOS keeps the samples")
        let weight = HealthQueue.Op(entityKind: "weight", entityId: entry, revision: 1, op: "delete")
        #expect(HealthPlan.make(weight, writable: all).plan.delete.map(\.type) == [.weight])
    }

    @Test func aKindSwitchedOffIsPartialAllOfThemIsAFailure() {
        let op = write(1, .init(kcal: 100, proteinG: 5, fiberG: 2), partial: ["fatG"])
        let some = HealthPlan.make(op, writable: [.energy, .protein])
        let ack = HealthAck(op, saved: some.plan.save.map(\.id.type), refused: some.refused, error: nil)
        #expect(ack.ok && ack.types == ["energy", "protein"] && ack.partial == ["fatG", "not allowed: fiber"])
        let none = HealthPlan.make(op, writable: [])
        #expect(!HealthAck(op, saved: [], refused: none.refused, error: nil).ok)
    }

    @Test func thereIsNoWayToWriteBodyFat() throws {
        #expect(HealthType.allCases.allSatisfy { !$0.identifier.contains("BodyFat") && !$0.identifier.contains("Lean") && !$0.identifier.contains("BodyMassIndex") })
        let json = #"{"enabled":true,"pending":1,"held":0,"ops":[{"entityKind":"weight","entityId":"1b4e28ba-2fa1-11d2-883f-0016d3cca427","revision":1,"op":"write","at":"2026-12-29T12:00:00.000Z","values":{"weightKg":78,"bodyFatPct":18,"bmi":24}}]}"#
        let queue = try ISO.decoder().decode(HealthQueue.self, from: Data(json.utf8))
        #expect(HealthPlan.make(queue.ops[0], writable: Set(HealthType.allCases)).plan.save.map(\.id.type) == [.weight])
    }

    @Test func syncIDs() {
        #expect(SyncID("bodytracker:\(entry.uppercased()):carbs") == SyncID(entity: entry, type: .carbs))
        for bad in ["", "other:\(entry):carbs", "bodytracker:x:carbs", "bodytracker:\(entry):bodyfat"] { #expect(SyncID(bad) == nil) }
    }

    @Test func onlyDeletionsByHandAreReported() {
        let mine = SyncID(entity: entry, type: .fiber), replaced = SyncID(entity: entry, type: .energy), byHand = SyncID(entity: entry, type: .protein)
        var own = OwnDeletes()
        own.willDelete(mine)
        #expect(own.byHand(reported: [mine, replaced, byHand, byHand], existing: [replaced]) == [byHand])
        own.willSave(mine) // written again, then deleted in Health
        #expect(own.byHand(reported: [mine], existing: []) == [mine])
    }

    @Test func emptyIsNotProofOfNoOtherWriter() {
        #expect(WriterCheck.judge(foundPerType: [:], asked: false, otherDataVisible: true).state == .cannotSee)
        #expect(WriterCheck.judge(foundPerType: [:], asked: true, otherDataVisible: false).state == .cannotSee)
        #expect(WriterCheck.judge(foundPerType: [:], asked: true, otherDataVisible: true).state == .none)
        let app = (name: "Other", bundleId: "com.example.other")
        let found = WriterCheck.judge(foundPerType: [.energy: [app], .weight: [app]], asked: true, otherDataVisible: true)
        #expect(found.state == .found)
        #expect(found.writers == [.init(name: "Other", bundleId: "com.example.other", types: ["energy", "weight"])])
        #expect(WriterCheck.State.cannotSee.rawValue == "cannot_see")
    }

    @Test func reconcilingReportsButDoesNotRestore() {
        let ledger = [Reconcile.Ledger.Entry(entityKind: "entry", entityId: entry, revision: 1, state: "written", types: ["energy", "protein"]),
                      .init(entityKind: "entry", entityId: UUID().uuidString, revision: 2, state: "deleted", types: [])]
        let stray = SyncID(entity: UUID().uuidString, type: .energy)
        let result = Reconcile.compare(ledger: ledger, inHealth: [SyncID(entity: entry, type: .energy), stray])
        #expect(result == .init(missing: [SyncID(entity: entry, type: .protein)], extra: [stray], matching: 1))
    }
}

@Suite struct HealthReadTests {
    func asleep(_ from: String, _ to: String) -> Sleep.Stretch { .init(start: at(from + ":00-06:00"), end: at(to + ":00-06:00")) }

    @Test func aNightIsFirstAsleepToFinalWake() throws {
        let nights = Sleep.nights([
            asleep("2026-12-28T23:10", "2026-12-29T02:00"), asleep("2026-12-29T02:20", "2026-12-29T06:30"),
            asleep("2026-12-28T23:00", "2026-12-29T01:00"), // the phone's idea of the same night
            asleep("2026-12-29T14:00", "2026-12-29T14:40"),
        ], in: chicago)
        let night = try #require(nights.first)
        #expect(nights.count == 1, "A nap alone is not a night")
        #expect(night.date == "2026-12-28")
        #expect(night.main.start == at("2026-12-28T23:00:00-06:00") && night.main.end == at("2026-12-29T06:30:00-06:00"))
        #expect(night.main.minutes == 180 + 250)
        #expect(night.naps.isEmpty)
    }

    @Test func aLateBedtimeKeepsItsEveningAndNapsStayApart() throws {
        let nights = Sleep.nights([
            asleep("2026-12-28T13:00", "2026-12-28T13:45"), asleep("2026-12-29T00:40", "2026-12-29T07:00"), asleep("2026-12-29T22:30", "2026-12-30T06:00"),
        ], in: chicago)
        #expect(nights.map(\.date) == ["2026-12-28", "2026-12-29"])
        #expect(nights[0].main.minutes == 380)
        #expect(nights[0].naps.map(\.minutes) == [45])
    }

    @Test func sleepingThroughTheClockChange() {
        let night = Sleep.nights([.init(start: at("2027-03-13T23:00:00-06:00"), end: at("2027-03-14T07:00:00-05:00"))], in: chicago)
        #expect(night.map(\.main.minutes) == [420])
        #expect(Sleep.nights([], in: chicago).isEmpty)
        #expect(Sleep.nights([.init(start: .now, end: .now - 60)], in: chicago).isEmpty)
    }

    @Test func restingHeartRateIsTheDaysLastValue() {
        let days = RestingHeartRate.daily([(at("2026-12-29T20:00:00-06:00"), 53), (at("2026-12-29T08:00:00-06:00"), 58), (at("2026-12-30T08:00:00-06:00"), 55)], in: chicago)
        #expect(days["2026-12-29"]?.bpm == 53)
        #expect(days["2026-12-30"]?.bpm == 55)
    }

    @Test func oneWorkoutRecordedTwice() {
        let start = at("2026-12-29T18:00:00Z")
        func w(_ offset: Double, _ length: Double, watch: Bool, activity: Int = 50) -> WorkoutRecord {
            .init(id: UUID(), activity: activity, start: start + offset, duration: length, fromWatch: watch, source: watch ? "Watch" : "Phone")
        }
        let phone = w(20, 3630, watch: false), watch = w(0, 3600, watch: true), later = w(7200, 3600, watch: true), run = w(0, 3600, watch: true, activity: 37)
        #expect(Set(WorkoutRecord.unique([phone, watch, later, run]).map(\.id)) == [watch.id, later.id, run.id])
        #expect(WorkoutRecord.unique([watch, phone]) == WorkoutRecord.unique([phone, watch]))
        #expect(WorkoutRecord.unique([watch, w(0, 3700, watch: false)]).count == 2, "Lengths differ too much")
    }

    @Test func daysToAddUpAgain() {
        let now = at("2026-12-29T12:00:00-06:00")
        #expect(DirtyDays.range(changed: [], anyDeleted: false, now: now, in: chicago) == "2026-12-27"..."2026-12-29")
        #expect(DirtyDays.range(changed: [at("2026-12-20T12:00:00-06:00")], anyDeleted: false, now: now, in: chicago).lowerBound == "2026-12-20")
        #expect(DirtyDays.range(changed: [], anyDeleted: true, now: now, in: chicago).lowerBound == "2026-12-16")
        #expect(DirtyDays.range(changed: [at("2020-01-01T12:00:00-06:00")], anyDeleted: false, now: now, in: chicago).lowerBound == "2026-09-30")
    }

    @Test func uploadsNameTheirDay() throws {
        let night = Sleep.nights([asleep("2026-12-29T00:40", "2026-12-29T07:00")], in: chicago)
        let metrics = HealthUpload.metrics(nights: night, heart: ["2026-12-29": (at("2026-12-29T20:00:00Z"), 53)], workouts: [], in: chicago)
        #expect(metrics.map(\.type) == ["sleep_min", "resting_hr"])
        #expect(metrics[0].date == "2026-12-28" && metrics[0].value == 380)
        #expect(metrics[0].metadata?.end == at("2026-12-29T07:00:00-06:00"))
    }
}

@Suite struct WatchTests {
    @Test func tapsWaitUntilThePhoneHasThem() throws {
        let snapshot = try testSnapshot()
        var watch = WatchStore()
        #expect(watch.receive(PhoneState(sentAt: at("2026-12-29T12:00:00Z"), paired: true, snapshot: snapshot)) == true)
        let event = QuickMeals.log(snapshot.usuals.foods[0], slots: snapshot.slots, at: .now)
        watch.log(event)
        #expect(watch.unsent == [event])
        #expect(watch.receive(PhoneState(sentAt: at("2026-12-29T11:00:00Z"))) == false, "An older state arriving late")
        watch.receive(PhoneState(sentAt: at("2026-12-29T12:01:00Z"), paired: true, snapshot: snapshot, handled: [.init(id: event.id, summary: "Oats", refused: false)]))
        #expect(watch.unsent.isEmpty)
        #expect(watch.outcome(of: event.id)?.summary == "Oats")
        let copy = try ISO.decoder().decode(WatchStore.self, from: ISO.encoder().encode(watch))
        #expect(copy.recent == [event])
    }

    @Test func undoTakesBackTheLastTapOnly() throws {
        let snapshot = try testSnapshot()
        var watch = WatchStore()
        watch.receive(PhoneState(sentAt: .now, paired: true, snapshot: snapshot))
        let food = snapshot.usuals.foods[0]
        let log = { Event(.food(id: food.id, grams: food.grams, estimated: false), date: snapshot.date) }
        let first = log(), second = log()
        watch.log(first)
        let shown = watch.shown
        watch.log(second)
        #expect(watch.undoLast(at: .now)?.id == second.id)
        #expect(watch.unsent.map(\.kind) == ["food.log", "undo"])
        #expect(watch.shown?.days == shown?.days)
        #expect(watch.undoLast(at: .now)?.id == first.id)
        #expect(watch.undoLast(at: .now) == nil)
    }

    @Test func messagesStaySmallEnough() throws {
        var snapshot = try testSnapshot()
        let food = snapshot.usuals.foods[0]
        snapshot.usuals.foods = (0..<24).map { _ in
            var f = food
            f.id = UUID()
            f.name = String(repeating: "Long name ", count: 400)
            return f
        }
        let data = try #require(WatchMessage.encode(fitting: PhoneState(paired: true, snapshot: snapshot)))
        #expect(data.count <= WatchMessage.limit)
        #expect(WatchMessage.decode(PhoneState.self, from: data)?.snapshot != nil)
        #expect(WatchMessage.decode(PhoneState.self, from: "nonsense") == nil)
    }

    @Test func quickMeals() throws {
        var snapshot = try testSnapshot()
        let day = snapshot.date
        let noon = Day.date(day, hour: 12, in: chicago)!
        let quick = QuickMeals(snapshot, at: noon, zone: chicago)
        #expect(quick.planned == snapshot.planned)
        #expect(quick.yesterday?.date == Day.adding(-1, to: day))
        snapshot.planned = []
        #expect(QuickMeals(snapshot, at: noon + 86_400, zone: chicago).yesterday == nil, "Yesterday's list is a day old by then")
        let night = QuickMeals.log(snapshot.usuals.foods[0], slots: snapshot.slots, at: Day.date(day, hour: 1, in: chicago)!, zone: chicago)
        #expect(night.date == Day.adding(-1, to: day))
    }
}
