import Foundation
import Testing
@testable import BodyCore

/// Stateful stand-in for the existing production `calorie_tracker` `/v1/tools/*` + `/v1/health/export`
/// surface. Intentionally rejects any `/v1/native/*` route with 404 to prove fallback mode never calls one.
actor MockToolsServer: Transport {
    struct Entry {
        var id: UUID
        var foodId: String
        var name: String
        var slot: String
        var grams: Double
        var kcal: Double
        var fatG: Double
        var carbsG: Double
        var netCarbsG: Double
        var proteinG: Double
        var status: String
    }

    let validToken: String
    var presentedToken: String
    var rejectGetDays = false
    var failGetGoals = false
    var noGoalsSet = false
    var failListMealSlots = false
    var dropNextLogMealAnswer = false
    var dropNextSavedMealAnswer = false
    var logMealDelayNs: UInt64 = 0
    var logMealRequests = 0
    var savedMealRequests = 0
    var idempotentReplies: [String: String] = [:]
    var pathsCalled: [String] = []
    var entries: [Entry] = []
    var latestWeightLb: Double?
    var latestWeightDate: String?

    let breakfastSlotId = UUID(uuidString: "11111111-1111-4111-8111-111111111111")!
    let dinnerSlotId = UUID(uuidString: "22222222-2222-4222-8222-222222222222")!
    let oatsFoodId = UUID(uuidString: "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa")!
    let savedMealId = UUID(uuidString: "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb")!

    init(validToken: String = "valid-test-token", presentedToken: String = "valid-test-token") {
        self.validToken = validToken
        self.presentedToken = presentedToken
    }

    func setToken(_ token: String) { presentedToken = token }
    func setRejectGetDays(_ value: Bool) { rejectGetDays = value }
    func setFailGetGoals(_ value: Bool) { failGetGoals = value }
    func setNoGoalsSet(_ value: Bool) { noGoalsSet = value }
    func setFailListMealSlots(_ value: Bool) { failListMealSlots = value }
    func setDropNextLogMealAnswer(_ value: Bool) { dropNextLogMealAnswer = value }
    func setDropNextSavedMealAnswer(_ value: Bool) { dropNextSavedMealAnswer = value }
    func setLogMealDelayNs(_ value: UInt64) { logMealDelayNs = value }
    func addEntry(_ entry: Entry) { entries.append(entry) }

    private func resolveSlotSlug(_ raw: String) -> String? {
        let lower = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if lower == "breakfast" || lower == breakfastSlotId.uuidString.lowercased() { return "breakfast" }
        if lower == "dinner" || lower == dinnerSlotId.uuidString.lowercased() { return "dinner" }
        return nil
    }

    private func toolJSON(_ text: String, isError: Bool = false) throws -> APIResponse {
        let data = try JSONSerialization.data(withJSONObject: ["isError": isError, "text": text])
        return APIResponse(status: 200, body: data)
    }

    func send(_ method: String, _ path: String, _ body: Data?) async throws -> APIResponse {
        pathsCalled.append("\(method) \(path)")
        if path.hasPrefix("/v1/native/") {
            return APIResponse(status: 404, body: Data(#"{"error":"Not found"}"#.utf8))
        }
        guard presentedToken == validToken else {
            return APIResponse(status: 401, body: Data(#"{"error":"Missing or invalid API key."}"#.utf8))
        }

        if method == "GET", path.hasPrefix("/v1/health/export") {
            let payload: [String: Any] = [
                "days": [
                    ["date": "2026-12-28", "hasNutrition": true, "nutrition": ["kcal": 2500, "fatG": 65, "netCarbsG": 260, "proteinG": 185]],
                    ["date": "2026-12-29", "hasNutrition": true, "nutrition": ["kcal": 2600, "fatG": 70, "netCarbsG": 270, "proteinG": 190]],
                ]
            ]
            return APIResponse(status: 200, body: try JSONSerialization.data(withJSONObject: payload))
        }

        let args = (body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) ?? [:]
        guard method == "POST", path.hasPrefix("/v1/tools/") else {
            return APIResponse(status: 404, body: Data(#"{"error":"Unknown route"}"#.utf8))
        }
        let tool = String(path.dropFirst("/v1/tools/".count))

        switch tool {
        case "list_meal_slots":
            if failListMealSlots {
                return APIResponse(status: 500, body: Data(#"{"error":"Temporary slot error"}"#.utf8))
            }
            let text = """
            Breakfast (slug breakfast) around 11:00 — id \(breakfastSlotId.uuidString.lowercased())
            Dinner (slug dinner) around 19:00 — id \(dinnerSlotId.uuidString.lowercased())
            """
            return try toolJSON(text)

        case "get_goals":
            if failGetGoals {
                return APIResponse(status: 500, body: Data(#"{"error":"Temporary goals error"}"#.utf8))
            }
            if noGoalsSet {
                return try toolJSON("No goals were set on 2026-12-30.")
            }
            return try toolJSON("Goals on 2026-12-30 (in force since 2026-01-01): Calories 2,400–2,800 kcal, Fat ≤ 75 g, Net carbs ≤ 350 g, Protein ≥ 180 g.")

        case "search_foods":
            let query = (args["query"] as? String ?? "").lowercased()
            if query.contains("oats") {
                let text = """
                Held here:
                Test oats (Test Brand) — id \(oatsFoodId.uuidString.lowercased()) — the user's own — per 100g: 380 kcal, 7g fat, 60g carbs (net 50g), 13g protein; Fiber 10 g — portions: 1 bowl 80g, 1 cup 90g

                From the food databases, best first (FatSecret, then USDA, then Open Food Facts):
                Rolled Oats (Generic) — id fatsecret:99999 — Per 100g - Calories: 375kcal | Fat: 6.50g | Carbs: 67.00g | Protein: 13.00g (get_food gives full nutrients and portions)

                Powered by fatsecret Platform API (https://platform.fatsecret.com).
                """
                return try toolJSON(text)
            }
            return try toolJSON("No food matching \"\(query)\".")

        case "log_food":
            guard let foodId = args["foodId"] as? String,
                  let grams = args["grams"] as? Double,
                  let meal = args["meal"] as? String,
                  let slot = resolveSlotSlug(meal) else {
                return try toolJSON("Invalid arguments", isError: true)
            }
            let status = (args["status"] as? String) ?? "eaten"
            let scale = grams / 100.0
            let entry = Entry(
                id: UUID(),
                foodId: foodId,
                name: "Test oats",
                slot: slot,
                grams: grams,
                kcal: (380 * scale).rounded(),
                fatG: ((7 * scale) * 10).rounded() / 10,
                carbsG: ((60 * scale) * 10).rounded() / 10,
                netCarbsG: ((50 * scale) * 10).rounded() / 10,
                proteinG: ((13 * scale) * 10).rounded() / 10,
                status: status
            )
            entries.append(entry)
            return try toolJSON("Logged \(Int(grams))g of \(entry.name) to \(slot) on 2026-12-30: \(Int(entry.kcal)) kcal, \(entry.fatG)g fat, \(entry.carbsG)g carbs (net \(entry.netCarbsG)g), \(entry.proteinG)g protein.")

        case "log_meal":
            logMealRequests += 1
            if logMealDelayNs > 0 {
                try await Task.sleep(nanoseconds: logMealDelayNs)
            }
            guard let meal = args["meal"] as? String,
                  let slot = resolveSlotSlug(meal),
                  let items = args["items"] as? [[String: Any]], !items.isEmpty else {
                return try toolJSON("Invalid arguments", isError: true)
            }
            let status = (args["status"] as? String) ?? "eaten"
            let key = args["idempotencyKey"] as? String
            if let key, let cached = idempotentReplies[key] {
                return try toolJSON(cached)
            }
            var summaries: [String] = []
            for item in items {
                guard let foodId = item["foodId"] as? String,
                      let grams = item["grams"] as? Double else {
                    return try toolJSON("Invalid meal item", isError: true)
                }
                let scale = grams / 100.0
                let entry = Entry(
                    id: UUID(),
                    foodId: foodId,
                    name: "Test oats",
                    slot: slot,
                    grams: grams,
                    kcal: (380 * scale).rounded(),
                    fatG: ((7 * scale) * 10).rounded() / 10,
                    carbsG: ((60 * scale) * 10).rounded() / 10,
                    netCarbsG: ((50 * scale) * 10).rounded() / 10,
                    proteinG: ((13 * scale) * 10).rounded() / 10,
                    status: status
                )
                entries.append(entry)
                summaries.append("  \(entry.name) — \(Int(grams))g, \(Int(entry.kcal)) kcal")
            }
            let reply = "Logged \(items.count) item(s) to \(slot) on 2026-12-30:\n\(summaries.joined(separator: "\n"))"
            if let key { idempotentReplies[key] = reply }
            if dropNextLogMealAnswer {
                dropNextLogMealAnswer = false
                throw URLError(.timedOut)
            }
            return try toolJSON(reply)

        case "move_entry":
            guard let idStr = args["entryId"] as? String,
                  let uuid = UUID(uuidString: idStr),
                  let idx = entries.firstIndex(where: { $0.id == uuid }) else {
                return try toolJSON("No entry with id \(args["entryId"] ?? ""). Try get_day.", isError: true)
            }
            if let status = args["status"] as? String {
                entries[idx].status = status
            }
            let moved = entries[idx]
            return try toolJSON("\(moved.name) is now \(Int(moved.grams))g in \(moved.slot) on 2026-12-30.")

        case "delete_entry":
            guard let idStr = args["entryId"] as? String,
                  let uuid = UUID(uuidString: idStr),
                  let idx = entries.firstIndex(where: { $0.id == uuid }) else {
                return try toolJSON("No entry with id \(args["entryId"] ?? ""). Try get_day.", isError: true)
            }
            let removed = entries.remove(at: idx)
            return try toolJSON("Removed \(Int(removed.grams))g of \(removed.name) from \(removed.slot) on 2026-12-30.")

        case "get_day":
            let date = (args["date"] as? String) ?? "2026-12-30"
            if entries.isEmpty {
                return try toolJSON("Nothing logged yet on \(date).")
            }
            let totalKcal = entries.reduce(0) { $0 + $1.kcal }
            let totalFat = entries.reduce(0) { $0 + $1.fatG }
            let totalCarbs = entries.reduce(0) { $0 + $1.carbsG }
            let totalNet = entries.reduce(0) { $0 + $1.netCarbsG }
            let totalProtein = entries.reduce(0) { $0 + $1.proteinG }
            let eatenEntries = entries.filter { $0.status != "planned" }
            let eatenKcal = eatenEntries.reduce(0) { $0 + $1.kcal }
            let eatenFat = eatenEntries.reduce(0) { $0 + $1.fatG }
            let eatenCarbs = eatenEntries.reduce(0) { $0 + $1.carbsG }
            let eatenNet = eatenEntries.reduce(0) { $0 + $1.netCarbsG }
            let eatenProtein = eatenEntries.reduce(0) { $0 + $1.proteinG }
            let hasPlanned = entries.contains { $0.status == "planned" }

            var lines = [
                "\(date): \(Int(totalKcal)) kcal, \(totalFat)g fat, \(totalCarbs)g carbs (net \(totalNet)g), \(totalProtein)g protein"
            ]
            if hasPlanned {
                lines.append("Eaten so far: \(Int(eatenKcal)) kcal, \(eatenFat)g fat, \(eatenCarbs)g carbs (net \(eatenNet)g), \(eatenProtein)g protein")
            }
            lines.append("Goals: Calories 2,400–2,800 kcal, Protein ≥ 180 g")
            lines.append("")
            let grouped = Dictionary(grouping: entries, by: \.slot)
            for slot in grouped.keys.sorted() {
                lines.append("\(slot):")
                for e in grouped[slot] ?? [] {
                    let plannedTag = e.status == "planned" ? " [planned]" : ""
                    lines.append("  \(e.name)\(plannedTag) — \(Int(e.grams))g, \(Int(e.kcal)) kcal, \(e.fatG)g fat, \(e.carbsG)g carbs (net \(e.netCarbsG)g), \(e.proteinG)g protein, eaten \(date)T11:00:00.000Z [id \(e.id.uuidString.lowercased())]")
                }
            }
            return try toolJSON(lines.joined(separator: "\n"))

        case "get_days":
            if rejectGetDays {
                return try toolJSON("2026-12-27 cannot be read from here. Only today and yesterday can.", isError: true)
            }
            return try toolJSON("""
            2026-12-28: 2500 kcal, 65g fat, 290g carbs (net 260g), 185g protein
            2026-12-29: 2600 kcal, 70g fat, 300g carbs (net 270g), 190g protein
            """)

        case "log_weight":
            guard let lb = args["weightLb"] as? Double else { return try toolJSON("Invalid weight", isError: true) }
            let date = (args["date"] as? String) ?? "2026-12-30"
            latestWeightLb = lb
            latestWeightDate = date
            return try toolJSON("Saved \(lb) lb (79.2 kg) for \(date). 7-day average \(lb) lb.")

        case "get_weight_trend":
            guard let lb = latestWeightLb, let date = latestWeightDate else {
                return try toolJSON("No weigh-ins recorded yet.")
            }
            return try toolJSON("""
            Latest: \(lb) lb (79.2 kg) on \(date) via api
            7-day avg: \(lb) lb (79.2 kg, 1 weigh-ins)
            14-day avg: \(lb) lb (79.2 kg, 1 weigh-ins)
            Rate: -0.5 lb/week (-0.2 kg/week)
            """)

        case "list_saved_meals":
            return try toolJSON("""
            Morning Bowl — id \(savedMealId.uuidString.lowercased()): 454 kcal, 6.6g fat, 58g carbs (net 50g), 35.4g protein
              Test oats 80g
            """)

        case "log_saved_meal":
            savedMealRequests += 1
            if dropNextSavedMealAnswer {
                dropNextSavedMealAnswer = false
                throw URLError(.timedOut)
            }
            return try toolJSON("Logged Morning Bowl to breakfast on 2026-12-30: 454 kcal, 6.6g fat, 58g carbs (net 50g), 35.4g protein.")

        default:
            return try toolJSON("Unknown tool: \(tool)", isError: true)
        }
    }
}

@Suite struct FallbackTests {
    @Test func serverAddressValidationRequiresHTTPSExceptLocalTests() {
        #expect(FallbackAddress("") == nil)
        #expect(FallbackAddress("not a url") == nil)
        #expect(FallbackAddress("http://tracker.example") == nil)
        #expect(FallbackAddress("https://user:pass@tracker.example") == nil)
        #expect(FallbackAddress("https://singleword") == nil)
        #expect(FallbackAddress("https://tracker.example/some/path/")?.server.absoluteString == "https://tracker.example")
        #expect(FallbackAddress("tracker.example")?.server.absoluteString == "https://tracker.example")
        #expect(FallbackAddress("http://localhost:8790", allowLocalHTTP: false) == nil)
        #expect(FallbackAddress("http://localhost:8790", allowLocalHTTP: true)?.server.absoluteString == "http://localhost:8790")
    }

    @Test func foodLogRoundTripAndDeleteUsesOnlyExistingToolsSurface() async throws {
        let server = MockToolsServer()
        let client = FallbackClient(server)
        let date = "2026-12-30"

        // Verify connection, slots, and goals
        let slots = try await client.verifyConnection(date: date)
        #expect(slots.count == 2)
        #expect(slots[0].name == "Breakfast")
        #expect(slots[0].slug == "breakfast")
        #expect(slots[0].defaultTime == "11:00")

        let goals = try await client.getGoals(date: date)
        let targets = try #require(goals.targets)
        #expect(targets.kcalMin == 2400)
        #expect(targets.kcalMax == 2800)
        #expect(targets.proteinG == 180)
        #expect(targets.fatMaxG == 75)
        #expect(targets.netCarbsMaxG == 350)
        #expect(goals.items.count == 4)

        // Search food
        let search = try await client.searchFoods(query: "oats")
        #expect(search.local.count == 1)
        #expect(search.external.count == 1)
        #expect(search.hasFatSecret == true)
        let oats = try #require(search.local.first)
        #expect(oats.name == "Test oats")
        #expect(oats.kcalPer100g == 380)
        #expect(oats.portions.first?.label == "1 bowl")
        #expect(oats.portions.first?.grams == 80)

        // Day starts empty
        let before = try await client.getDay(date: date)
        #expect(before.entries.isEmpty)
        #expect(before.totals.kcal == 0)

        // Log food -> day reflects it
        _ = try await client.logFood(foodId: oats.id, grams: 80, meal: "breakfast", date: date)
        let afterLog = try await client.getDay(date: date)
        #expect(afterLog.entries.count == 1)
        let loggedEntry = try #require(afterLog.entries.first)
        #expect(loggedEntry.name == "Test oats")
        #expect(loggedEntry.kcal == 304)
        let entryId = try #require(loggedEntry.entryId)
        #expect(afterLog.totals.kcal == 304)
        #expect(afterLog.eaten.kcal == 304)

        // Delete entry -> day no longer reflects it
        _ = try await client.deleteEntry(id: entryId)
        let afterDelete = try await client.getDay(date: date)
        #expect(afterDelete.entries.isEmpty)
        #expect(afterDelete.totals.kcal == 0)

        // Log weight -> trend reflects it
        _ = try await client.logWeight(weightLb: 174.6, date: date)
        let trend = try await client.getWeightTrend()
        #expect(trend.latestLb == 174.6)
        #expect(trend.latestDate == date)
        #expect(trend.avg7dLb == 174.6)

        // Verify zero native-backend-only routes were touched
        let called = await server.pathsCalled
        #expect(!called.isEmpty)
        #expect(called.allSatisfy { !$0.contains("/v1/native/") })
    }

    @Test func invalidTokenFailsWith401UnpairedError() async throws {
        let server = MockToolsServer(validToken: "expected-secret", presentedToken: "wrong-secret")
        let client = FallbackClient(server)

        await #expect(throws: APIError.unpaired) {
            try await client.verifyConnection(date: "2026-12-30")
        }
        await #expect(throws: APIError.unpaired) {
            try await client.getDay(date: "2026-12-30")
        }
        await #expect(throws: APIError.unpaired) {
            try await client.logFood(foodId: server.oatsFoodId.uuidString.lowercased(), grams: 80, meal: "breakfast", date: "2026-12-30")
        }
        #expect(await server.entries.isEmpty)
    }

    @Test func watchReceivesUpdatedTotalsAfterFallbackFoodLogAndDelete() async throws {
        let server = MockToolsServer()
        let client = FallbackClient(server)
        let date = "2026-12-30"
        let moment = at("2026-12-30T12:00:00.000-06:00")
        var watch = WatchStore()

        // Before logging: phone builds fallback Snapshot -> encodes WatchMessage -> Watch receives
        let beforeBundle = try await client.fetchState(date: date, cursor: 1, now: moment)
        let beforeData = try #require(WatchMessage.encode(fitting: PhoneState(sentAt: moment, paired: true, snapshot: beforeBundle.snapshot)))
        let beforeState = try #require(WatchMessage.decode(PhoneState.self, from: beforeData))
        let receivedBefore = watch.receive(beforeState)
        #expect(receivedBefore)
        let beforeGlance = try #require(watch.shown?.glance(on: date))

        // Log 80g Test oats (304 kcal, 10.4g protein) via fallback /v1/tools/log_food
        _ = try await client.logFood(foodId: server.oatsFoodId.uuidString.lowercased(), grams: 80, meal: "breakfast", date: date)
        let afterMoment = moment.addingTimeInterval(30)
        let afterBundle = try await client.fetchState(date: date, cursor: 2, now: afterMoment)
        let afterData = try #require(WatchMessage.encode(fitting: PhoneState(sentAt: afterMoment, paired: true, snapshot: afterBundle.snapshot)))
        let afterState = try #require(WatchMessage.decode(PhoneState.self, from: afterData))
        let receivedAfter = watch.receive(afterState)
        #expect(receivedAfter)
        let afterGlance = try #require(watch.shown?.glance(on: date))
        #expect(afterGlance.kcalLeft == beforeGlance.kcalLeft - 304)
        #expect(afterGlance.proteinLeft == beforeGlance.proteinLeft - 10)

        // Delete entry -> Watch totals return to baseline
        let entryId = try #require(afterBundle.day.entries.first?.entryId)
        _ = try await client.deleteEntry(id: entryId)
        let finalMoment = moment.addingTimeInterval(60)
        let finalBundle = try await client.fetchState(date: date, cursor: 3, now: finalMoment)
        let finalData = try #require(WatchMessage.encode(fitting: PhoneState(sentAt: finalMoment, paired: true, snapshot: finalBundle.snapshot)))
        let finalState = try #require(WatchMessage.decode(PhoneState.self, from: finalData))
        let receivedFinal = watch.receive(finalState)
        #expect(receivedFinal)
        let finalGlance = try #require(watch.shown?.glance(on: date))
        #expect(finalGlance.kcalLeft == beforeGlance.kcalLeft)
        #expect(finalGlance.proteinLeft == beforeGlance.proteinLeft)
    }

    @Test func watchQueuedEventsDrainViaFallbackToolsAndWeekFallsBackToHealthExport() async throws {
        let server = MockToolsServer()
        await server.setRejectGetDays(true)
        let client = FallbackClient(server)
        let outbox = try Outbox(folder: tempFolder(), owner: true)
        let slots = try await client.listMealSlots()

        let foodEvent = Event(.food(id: server.oatsFoodId, grams: 80, estimated: false), date: "2026-12-30", slot: server.breakfastSlotId)
        let weightEvent = Event(.weight(lb: 175.2, at: at("2026-12-30T07:00:00.000-06:00"), source: .watch), date: "2026-12-30")
        try outbox.add(foodEvent)
        try outbox.add(weightEvent)

        let results = try await client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.status == "applied" })
        #expect(try outbox.waiting().isEmpty)

        // When get_days is blocked by agentHistory=false, fetchState falls back to GET /v1/health/export
        let bundle = try await client.fetchState(date: "2026-12-30", cursor: 1, now: at("2026-12-30T12:00:00.000-06:00"))
        #expect(bundle.snapshot.days.contains { $0.date == "2026-12-28" && $0.eaten.kcal == 2500 })
        #expect(bundle.snapshot.days.contains { $0.date == "2026-12-30" && $0.eaten.kcal == 304 })
        #expect(bundle.snapshot.lastWeighIn?.weightLb == 175.2)

        let called = await server.pathsCalled
        #expect(called.contains { $0.hasPrefix("GET /v1/health/export") })
        #expect(called.allSatisfy { !$0.contains("/v1/native/") })
    }

    @Test func lostAnswerOnQueuedFoodRetriesIdempotentlyWithoutDuplicating() async throws {
        let server = MockToolsServer()
        await server.setDropNextLogMealAnswer(true)
        let client = FallbackClient(server)
        let outbox = try Outbox(folder: tempFolder(), owner: true)
        let slots = try await client.listMealSlots()

        let foodEvent = Event(.food(id: server.oatsFoodId, grams: 80, estimated: false), date: "2026-12-30", slot: server.breakfastSlotId)
        try outbox.add(foodEvent)

        // First drain: server saves the entry, then response is dropped -> event stays waiting.
        await #expect(throws: APIError.self) {
            try await client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        }
        #expect(try outbox.waiting().count == 1)
        #expect(await server.entries.count == 1)

        // Second drain: retries log_meal with the same idempotencyKey -> server replays without duplicating.
        let results = try await client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        #expect(results.count == 1)
        #expect(results[0].status == "applied")
        #expect(try outbox.waiting().isEmpty)
        #expect(await server.entries.count == 1, "Day must still hold exactly one entry after retry")
    }

    @Test func concurrentDrainsSerializeViaLockAndLogOnce() async throws {
        let server = MockToolsServer()
        await server.setLogMealDelayNs(150_000_000)
        let client = FallbackClient(server)
        let outbox = try Outbox(folder: tempFolder(), owner: true)
        let slots = try await client.listMealSlots()

        let foodEvent = Event(.food(id: server.oatsFoodId, grams: 80, estimated: false), date: "2026-12-30", slot: server.breakfastSlotId)
        try outbox.add(foodEvent)

        async let first = client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        try await Task.sleep(nanoseconds: 25_000_000)
        async let second = client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        let (r1, r2) = try await (first, second)

        #expect(r1.count + r2.count == 1)
        #expect(await server.logMealRequests == 1)
        #expect(await server.entries.count == 1)
    }

    @Test func ambiguousTimeoutOnNonIdempotentSavedMealDoesNotBlindlyResend() async throws {
        let server = MockToolsServer()
        await server.setDropNextSavedMealAnswer(true)
        let client = FallbackClient(server)
        let outbox = try Outbox(folder: tempFolder(), owner: true)
        let slots = try await client.listMealSlots()

        let savedEvent = Event(.savedMeal(id: server.savedMealId), date: "2026-12-30", slot: server.breakfastSlotId)
        try outbox.add(savedEvent)

        await #expect(throws: APIError.self) {
            try await client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        }
        #expect(await server.savedMealRequests == 1)
        #expect(try outbox.waiting().isEmpty)
        let row = try #require(try outbox.row(savedEvent.id))
        #expect(row.state == .refused)
        #expect(row.message?.contains("Check Today") == true)

        // Subsequent drain must not resend the ambiguous saved meal.
        let again = try await client.drainOutbox(outbox, slots: slots, defaultDate: "2026-12-30")
        #expect(again.isEmpty)
        #expect(await server.savedMealRequests == 1)
    }

    @Test func queuedDinnerUsesSlotUUIDEvenWhenMealSlotsFailToLoadAndNeverFallsBackToBreakfast() async throws {
        let server = MockToolsServer()
        await server.setFailListMealSlots(true)
        let client = FallbackClient(server)
        let outbox = try Outbox(folder: tempFolder(), owner: true)

        // Event WITH dinner slot UUID: succeeds and lands in dinner even with empty slots list.
        let dinnerEvent = Event(.food(id: server.oatsFoodId, grams: 80, estimated: false), date: "2026-12-30", slot: server.dinnerSlotId)
        try outbox.add(dinnerEvent)

        let results = try await client.drainOutbox(outbox, slots: [], defaultDate: "2026-12-30")
        #expect(results.count == 1)
        #expect(results[0].status == "applied")
        let entries = await server.entries
        #expect(entries.count == 1)
        #expect(entries[0].slot == "dinner", "Queued dinner must land in dinner, never breakfast")

        // Event WITHOUT a slot UUID when slots cannot be fetched: refuses to guess breakfast and waits for retry.
        let slotlessEvent = Event(.food(id: server.oatsFoodId, grams: 50, estimated: false), date: "2026-12-30", slot: nil)
        try outbox.add(slotlessEvent)
        await #expect(throws: APIError.self) {
            try await client.drainOutbox(outbox, slots: [], defaultDate: "2026-12-30")
        }
        #expect(try outbox.waiting().map(\.id) == [slotlessEvent.id])
        #expect(await server.entries.count == 1)
    }

    @Test func confirmSlotWorksViaMoveEntryRepeatMealHiddenAndUndoCancelsUnsent() async throws {
        let server = MockToolsServer()
        let plannedId = UUID()
        await server.addEntry(.init(
            id: plannedId,
            foodId: server.oatsFoodId.uuidString.lowercased(),
            name: "Test oats",
            slot: "dinner",
            grams: 80,
            kcal: 304,
            fatG: 5.6,
            carbsG: 48,
            netCarbsG: 40,
            proteinG: 10.4,
            status: "planned"
        ))
        let client = FallbackClient(server)
        let date = "2026-12-30"
        let slots = try await client.listMealSlots()

        // Snapshot exposes planned dinner for "Eat Dinner" and hides "Repeat last meal" (lastMeal == nil).
        let bundle = try await client.fetchState(date: date, cursor: 1)
        #expect(bundle.snapshot.planned.count == 1)
        #expect(bundle.snapshot.planned[0].slotId == server.dinnerSlotId)
        #expect(bundle.snapshot.lastMeal == nil)

        // Draining .confirmSlot marks the planned dinner entry eaten via move_entry.
        let outbox = try Outbox(folder: tempFolder(), owner: true)
        let confirmEvent = Event(.confirmSlot, date: date, slot: server.dinnerSlotId)
        try outbox.add(confirmEvent)
        let confirmResults = try await client.drainOutbox(outbox, slots: slots, defaultDate: date)
        #expect(confirmResults.count == 1)
        #expect(confirmResults[0].status == "applied")
        let updated = await server.entries
        #expect(updated.first?.status == "eaten")

        // An .undo queued behind an unsent waiting event cancels it cleanly before it is ever sent.
        let unsentFood = Event(.food(id: server.oatsFoodId, grams: 40, estimated: false), date: date, slot: server.breakfastSlotId)
        let undoEvent = Event(.undo(event: unsentFood.id), date: date)
        try outbox.add(unsentFood)
        try outbox.add(undoEvent)
        let undoResults = try await client.drainOutbox(outbox, slots: slots, defaultDate: date)
        #expect(undoResults.count == 1)
        #expect(undoResults[0].status == "applied")
        #expect(try outbox.row(unsentFood.id)?.state == .cancelled)
        #expect(await server.entries.count == 1)

        // PhoneState.canUndo encodes false for fallback and defaults to true when decoding legacy JSON without the field.
        let legacyJSON = Data(#"{"sentAt":"2026-12-30T12:00:00.000Z","paired":true,"handled":[]}"#.utf8)
        let legacyState = try ISO.decoder().decode(PhoneState.self, from: legacyJSON)
        #expect(legacyState.canUndo == true)
        let fallbackState = PhoneState(sentAt: at("2026-12-30T12:00:00Z"), paired: true, snapshot: bundle.snapshot, canUndo: false)
        let roundTripped = try #require(WatchMessage.decode(PhoneState.self, from: WatchMessage.encode(fitting: fallbackState)))
        #expect(roundTripped.canUndo == false)
    }

    @Test func goalsNeverInventHardcodedDefaultsWhenUnsetOrUnavailable() async throws {
        // 1. Server says "No goals were set" -> targets is nil, snapshot.glance is nil (never 2400-2800 / 180).
        let unsetServer = MockToolsServer()
        await unsetServer.setNoGoalsSet(true)
        let unsetClient = FallbackClient(unsetServer)
        let unsetGoals = try await unsetClient.getGoals(date: "2026-12-30")
        #expect(unsetGoals.targets == nil)
        let unsetBundle = try await unsetClient.fetchState(date: "2026-12-30", cursor: 1)
        #expect(unsetBundle.goals?.targets == nil)
        #expect(unsetBundle.goalsUsedCached == false)
        #expect(unsetBundle.snapshot.targets.kcalMax == 0)
        #expect(unsetBundle.snapshot.glance(on: "2026-12-30") == nil)

        // 2. get_goals fails with NO previous known targets -> snapshot.glance is nil (never invented).
        let failServer = MockToolsServer()
        await failServer.setFailGetGoals(true)
        let failClient = FallbackClient(failServer)
        let noPrevBundle = try await failClient.fetchState(date: "2026-12-30", cursor: 1)
        #expect(noPrevBundle.goals == nil)
        #expect(noPrevBundle.goalsUsedCached == false)
        #expect(noPrevBundle.snapshot.glance(on: "2026-12-30") == nil)

        // 3. get_goals fails WITH previous real targets -> preserves last known targets and flags goalsUsedCached.
        let realPrevious = Targets(kcalMin: 2100, kcalMax: 2300, proteinG: 165, fatMaxG: 65, netCarbsMaxG: 250)
        let cachedBundle = try await failClient.fetchState(date: "2026-12-30", cursor: 2, previousTargets: realPrevious)
        #expect(cachedBundle.goals == nil)
        #expect(cachedBundle.goalsUsedCached == true)
        #expect(cachedBundle.snapshot.targets == realPrevious)
        #expect(cachedBundle.snapshot.glance(on: "2026-12-30")?.kcalLeft == 2300)
        #expect(cachedBundle.snapshot.glance(on: "2026-12-30")?.proteinLeft == 165)
    }
}
