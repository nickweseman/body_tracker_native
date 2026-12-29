import Foundation
import Testing
@testable import BodyCore

/// Yesterday's state must not come back today, nor one meal's in another. (Lift Log once brought an edit of an
/// old workout into a new one.)
@Suite struct StaleStateTests {
    func food(_ s: Snapshot, on day: String, at now: Date) -> Event {
        Event(.food(id: s.usuals.foods[0].id, grams: s.usuals.foods[0].grams, estimated: false), date: day, slot: s.slots[0].id, at: now)
    }

    @Test func anOldWaitingLogCountsOnItsOwnDayOnly() throws {
        let s = try testSnapshot(), today = s.date, yesterday = Day.adding(-1, to: today)
        let shown = s.applying([food(s, on: yesterday, at: .now)])
        let eaten = { (s: Snapshot, day: String) in s.days.first { $0.date == day }!.eaten.kcal }
        #expect(eaten(shown, today) == eaten(s, today))
        #expect(eaten(shown, yesterday) > eaten(s, yesterday))
        // From a week the snapshot no longer has: nowhere at all.
        #expect(s.applying([food(s, on: Day.adding(-30, to: today), at: .now)]).days == s.days)
    }

    @Test func theNextDayStartsWithoutTodaysFood() throws {
        let s = try testSnapshot(), tomorrow = Day.adding(1, to: s.date)
        let shown = s.applying([food(s, on: s.date, at: .now)])
        #expect(shown.glance(on: tomorrow)?.proteinLeft == Int(s.targets.proteinG))
        #expect(shown.plannedMeals(on: tomorrow).allSatisfy { $0.date == tomorrow })
    }

    @Test func eatingOnePlannedMealLeavesTheSameMealOfAnotherDay() throws {
        var s = try testSnapshot()
        var other = try #require(s.planned.first)
        let meal = other
        other.date = Day.adding(1, to: meal.date)
        s.planned.append(other)
        let shown = s.applying([QuickMeals.eat(meal)])
        #expect(shown.planned == [other])
    }

    @Test func undoLastNeverReachesBackToAnotherDay() async throws {
        let s = try testSnapshot(), start = at("2026-12-28T19:00:00-06:00"), morning = at("2026-12-29T07:00:00-06:00")
        let outbox = try Outbox(folder: tempFolder(), owner: true)
        let old = food(s, on: "2026-12-28", at: start)
        try outbox.add(old)
        #expect(try outbox.lastUndoable(at: start.addingTimeInterval(60))?.id == old.id)
        #expect(try outbox.lastUndoable(at: morning) == nil)
        #expect(try outbox.undoable().map(\.id) == [old.id], "Still there to be taken back by name")

        var watch = WatchStore()
        watch.log(old)
        #expect(watch.lastUndoable(at: morning) == nil)
        let refused = watch.undoLast(at: morning)
        #expect(refused == nil)
        #expect(watch.unsent.map(\.id) == [old.id], "Nothing sent, nothing lost")
        let undone = watch.undoLast(at: start.addingTimeInterval(60))
        #expect(undone?.id == old.id)
    }

    @Test func theSameWeightTheNextMorningIsANewWeighIn() {
        var session = BodyScale.Session()
        let monday = at("2026-12-28T06:30:00-06:00"), tuesday = at("2026-12-29T06:31:00-06:00"), last = bodyFrame(grams: 78_150, final: true)
        let first = session.feed(last, at: monday)
        let again = session.feed(last, at: monday.addingTimeInterval(20))
        let next = session.feed(last, at: tuesday)
        #expect(first == .reading(grams: 78_150, impedance: nil))
        #expect(again == .repeated, "Reconnected while it repeats")
        #expect(next == .reading(grams: 78_150, impedance: nil))
    }

    @Test func repeatingYesterdaysMealIsLoggedNowNotThen() throws {
        var s = try testSnapshot()
        let now = at("2026-12-29T15:10:00-06:00"), zone = TimeZone(identifier: "America/Chicago")!
        var meal = try #require(s.yesterday.first)
        meal.date = "2026-12-28"
        s.lastMeal = meal
        let event = QuickMeals.again(meal, slots: s.slots, at: now, zone: zone)
        #expect(event.date == "2026-12-29")
        #expect(event.body == .repeatMeal(fromDate: "2026-12-28", fromSlot: meal.slotId))
        // Two days later, what was "yesterday" is not offered as yesterday's.
        #expect(QuickMeals(s, at: now.addingTimeInterval(2 * 86_400), zone: zone).yesterday == nil)
    }

    @Test func anOlderStateFromThePhoneBringsNothingBack() throws {
        let s = try testSnapshot(), event = food(s, on: s.date, at: .now)
        var watch = WatchStore()
        watch.log(event)
        let taken = watch.receive(PhoneState(sentAt: at("2026-12-29T12:00:00Z"), paired: true, snapshot: s, handled: [.init(id: event.id, summary: "Logged", refused: false)]))
        #expect(taken)
        #expect(watch.unsent.isEmpty)
        let older = watch.receive(PhoneState(sentAt: at("2026-12-28T12:00:00Z"), paired: true))
        #expect(!older)
        #expect(watch.phone.snapshot == s)
    }

    @Test func aDeletionByHandIsNotRememberedPastANewWrite() {
        let id = SyncID(entity: UUID().uuidString, type: .energy)
        var own = OwnDeletes()
        own.willDelete(id)
        let app = own.byHand(reported: [id], existing: [])
        #expect(app.isEmpty)
        own.willSave(id) // the entry was edited and written again
        let hand = own.byHand(reported: [id], existing: [])
        #expect(hand == [id], "This time it was by hand")
    }
}
