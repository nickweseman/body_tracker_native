import Foundation
import Testing
@testable import BodyCore

@Suite struct OutboxTests {
    let food = Event(.food(id: UUID(), grams: 50, estimated: false), date: "2026-12-29", slot: UUID())

    func make() throws -> (Outbox, FakeServer, Sync) {
        let outbox = try Outbox(folder: tempFolder(), owner: true), server = FakeServer()
        return (outbox, server, Sync(outbox: outbox, api: API(server)))
    }

    @Test func everyKindOfEventSurvivesAJSONRoundTrip() throws {
        let id = UUID(), when = at("2026-12-29T06:30:00.250-06:00")
        let bodies: [Event.Body] = [
            .food(id: id, grams: 52.5, estimated: true), .savedMeal(id: id), .repeatMeal(fromDate: "2026-12-28", fromSlot: id), .confirmSlot,
            .voice("two eggs"), .weight(lb: 172.4, at: when, source: .watch), .scale(grams: 78_150, impedance: 500, at: when, model: "ESF-551"),
            .biometric(.init(waistCm: 84.5, method: "jp3_men", chestMm: 10, abdomenMm: 20, thighMm: 12)), .claim(reading: id), .discard(reading: id), .undo(event: id),
        ]
        for body in bodies {
            let event = Event(body, date: "2026-12-29", slot: id)
            #expect(try JSONDecoder().decode(Event.self, from: ISO.encoder().encode(event)) == event)
        }
    }

    @Test func waitsWhileOfflineAndSendsOnce() async throws {
        let (outbox, server, sync) = try make()
        await server.set(.down)
        try outbox.add(food)
        try outbox.add(food)
        await #expect(throws: APIError.self) { try await sync.drain(snapshotFor: nil) }
        #expect(try outbox.waiting() == [food])
        await server.set(.normal)
        try await sync.drain(snapshotFor: nil)
        try await sync.drain(snapshotFor: nil)
        #expect(try outbox.waiting().isEmpty)
        #expect(await server.applied.count == 1)
        #expect(try outbox.row(food.id)?.state == .done)
    }

    @Test func aLostAnswerIsRetriedWithoutADuplicate() async throws {
        let (outbox, server, sync) = try make()
        try outbox.add(food)
        await server.set(.dropsAnswers)
        await #expect(throws: APIError.self) { try await sync.drain(snapshotFor: nil) }
        #expect(try outbox.waiting().count == 1)
        await server.set(.normal)
        let report = try await sync.drain(snapshotFor: nil)
        #expect(report.results.map(\.duplicate) == [true])
        #expect(await server.applied.count == 1)
    }

    @Test func notPairedKeepsEverything() async throws {
        let (outbox, server, sync) = try make()
        try outbox.add(food)
        await server.set(.unpaired)
        await #expect(throws: APIError.unpaired) { try await sync.drain(snapshotFor: nil) }
        #expect(try outbox.waiting().count == 1)
    }

    @Test func refusedStaysVisibleAndIsNotSentAgain() async throws {
        let (outbox, server, sync) = try make()
        try outbox.add(food)
        await server.judge(food.id, "conflict")
        try await sync.drain(snapshotFor: nil)
        #expect(try outbox.row(food.id)?.message == "because")
        #expect(try outbox.count(.refused) == 1)
        let before = await server.requests
        try await sync.drain(snapshotFor: nil)
        #expect(await server.requests == before)
        try outbox.dismiss(food.id)
        #expect(try outbox.rows().isEmpty)
    }

    @Test func retryIsLeftForNextTimeNotLooped() async throws {
        let (outbox, server, sync) = try make()
        try outbox.add(food)
        await server.judge(food.id, "retry")
        try await sync.drain(snapshotFor: nil)
        #expect(await server.requests == 1)
        #expect(try outbox.waiting().count == 1)
    }

    @Test func undoBeforeSendingNeverReachesTheServer() async throws {
        let (outbox, server, sync) = try make()
        try outbox.add(food)
        #expect(try outbox.undo(food.id))
        try await sync.drain(snapshotFor: nil)
        #expect(await server.requests == 0)
        #expect(try !outbox.undo(food.id), "Only once")
    }

    @Test func undoAfterATryIsSentToo() async throws {
        let (outbox, server, sync) = try make()
        try outbox.add(food)
        await server.set(.dropsAnswers)
        _ = try? await sync.drain(snapshotFor: nil)
        #expect(try outbox.undo(food.id))
        #expect(try outbox.waiting().map(\.kind) == ["food.log", "undo"], "The server may have it, so both go")
        await server.set(.normal)
        try await sync.drain(snapshotFor: nil)
        #expect(try outbox.undo(food.id), "A sent log can be taken back")
        #expect(try !outbox.undo(UUID()))
    }

    @Test func theLastLogIsTheOneToUndo() async throws {
        let (outbox, _, sync) = try make()
        let second = Event(.confirmSlot)
        try outbox.add(food)
        try outbox.add(second)
        try await sync.drain(snapshotFor: nil)
        #expect(try outbox.lastUndoable()?.id == second.id)
        try outbox.undo(second.id)
        #expect(try outbox.lastUndoable()?.id == food.id)
        try outbox.undo(food.id)
        #expect(try outbox.lastUndoable() == nil)
    }

    @Test func sendsInOrderInBatches() async throws {
        let (outbox, server, sync) = try make()
        let events = (0..<120).map { Event(.food(id: UUID(), grams: Double($0 + 1), estimated: false)) }
        for event in events { try outbox.add(event) }
        try await sync.drain(snapshotFor: nil)
        #expect(await server.requests == 3)
        #expect(await server.applied == events.map { $0.id.uuidString.lowercased() })
    }

    @Test func manyWritersAtOnce() async throws {
        let folder = try tempFolder()
        _ = try Outbox(folder: folder, owner: true)
        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<8 {
                group.addTask {
                    // Each its own connection, as separate processes have.
                    let outbox = try! Outbox(folder: folder, owner: false)
                    for _ in 0..<25 { try! outbox.add(Event(.confirmSlot)) }
                }
            }
        }
        let outbox = try Outbox(folder: folder, owner: true)
        #expect(try outbox.count(.waiting) == 200)
    }

    @Test func anExtensionNeverCreatesTheTableButLosesNothing() throws {
        let folder = try tempFolder()
        let widget = try Outbox(folder: folder, owner: false)
        try widget.add(food)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("outbox.sqlite").path))
        let app = try Outbox(folder: folder, owner: true)
        #expect(try app.waiting() == [food])
        #expect(try widget.waiting() == [food])
        try widget.add(food)
        #expect(try app.waiting().count == 1)
    }

    @Test func finishedEventsAreForgottenAfterAWeek() async throws {
        let (outbox, _, sync) = try make()
        try outbox.add(food)
        try await sync.drain(snapshotFor: nil)
        let waiting = Event(.confirmSlot)
        try outbox.add(waiting)
        try outbox.prune(at: .now + 6 * 86_400)
        #expect(try outbox.rows().count == 2)
        try outbox.prune(at: .now + 8 * 86_400)
        #expect(try outbox.rows().map(\.event) == [waiting], "Waiting ones never expire")
    }

    @Test func aBackupRestoresIntoAnEmptyPhone() throws {
        let (outbox, _, _) = try make()
        try outbox.add(food)
        let other = try Outbox(folder: tempFolder(), owner: true)
        for event in try outbox.export() { try other.add(event) }
        #expect(try other.waiting() == [food])
    }

    @Test func anOlderSnapshotNeverReplacesANewerOne() throws {
        let store = SnapshotStore(folder: try tempFolder())
        var snapshot = try testSnapshot()
        snapshot.cursor = 10
        #expect(try store.save(snapshot))
        snapshot.cursor = 9
        snapshot.generatedAt = .now
        #expect(try !store.save(snapshot))
        #expect(store.load()?.cursor == 10)
    }
}

@Suite struct WaitingEventsShowAtOnce {
    @Test func planEatenMovesOverAndTheTotalStays() throws {
        let snapshot = try testSnapshot()
        let meal = try #require(snapshot.planned.first)
        let before = try #require(snapshot.glance(on: snapshot.date))
        let after = snapshot.applying([QuickMeals.eat(meal)])
        let glance = try #require(after.glance(on: snapshot.date))
        #expect(abs(glance.kcalLeft - before.kcalLeft) <= 1)
        #expect(glance.kcalLeftBeforePlanned < before.kcalLeftBeforePlanned)
        #expect(after.planned.isEmpty)
        #expect(after.applying([QuickMeals.eat(meal)]) == after, "A second tap changes nothing")
    }

    @Test func foodsAndRepeatedMealsCount() throws {
        let snapshot = try testSnapshot()
        let food = try #require(snapshot.usuals.foods.first)
        let left = { (s: Snapshot) in s.glance(on: snapshot.date)!.kcalLeft }
        let double = Event(.food(id: food.id, grams: food.grams * 2, estimated: false), date: snapshot.date)
        #expect(abs(left(snapshot) - left(snapshot.applying([double])) - Int(food.kcal * 2)) <= 2)
        let meal = try #require(snapshot.lastMeal)
        let again = Event(.repeatMeal(fromDate: meal.date, fromSlot: meal.slotId), date: snapshot.date, slot: meal.slotId)
        #expect(abs(left(snapshot) - left(snapshot.applying([again])) - Int(meal.kcal)) <= 1)
        #expect(snapshot.applying([Event(.food(id: UUID(), grams: 5, estimated: false))]) == snapshot, "Unknown food: no guess")
    }
}
