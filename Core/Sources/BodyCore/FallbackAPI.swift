import Foundation
#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

/// Validated user-entered server origin for existing-backend API token mode.
/// No hostnames are ever hardcoded; the user supplies the server address.
public struct FallbackAddress: Equatable, Sendable {
    public var server: URL

    /// Accepts `https://host[:port]` or a bare `host[:port]` (defaulting to `https://`).
    /// `allowLocalHTTP` permits `http://localhost` and loopback only for simulator/unit tests.
    public init?(_ raw: String, allowLocalHTTP: Bool = false) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains(where: \.isWhitespace) else { return nil }
        let candidate = trimmed.contains("://") ? trimmed : "https://\(trimmed)"
        guard let parts = URLComponents(string: candidate),
              let scheme = parts.scheme?.lowercased(),
              let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        let isLoopback = host == "localhost" || host.split(separator: ".") == ["127", "0", "0", "1"]
        guard scheme == "https" || (scheme == "http" && isLoopback && allowLocalHTTP) else { return nil }
        if !isLoopback, !host.contains(".") { return nil }
        var origin = URLComponents()
        origin.scheme = scheme
        origin.host = host
        origin.port = parts.port
        guard let server = origin.url else { return nil }
        self.server = server
    }
}

public struct FallbackToolResult: Decodable, Equatable, Sendable {
    public var isError: Bool
    public var text: String

    public init(isError: Bool, text: String) {
        self.isError = isError
        self.text = text
    }
}

public struct FallbackSlot: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    public var slug: String?
    public var defaultTime: String?
    public var sortOrder: Int

    public init(id: UUID, name: String, slug: String? = nil, defaultTime: String? = nil, sortOrder: Int) {
        self.id = id
        self.name = name
        self.slug = slug
        self.defaultTime = defaultTime
        self.sortOrder = sortOrder
    }

    public var snapshotSlot: Snapshot.Slot {
        Snapshot.Slot(id: id, name: name, defaultTime: defaultTime, sortOrder: sortOrder)
    }

    /// Key used by `/v1/tools/get_day` and `/v1/tools/log_food`.
    public var apiKey: String { slug ?? name }
}

public struct FallbackEntry: Codable, Equatable, Sendable, Identifiable {
    public var entryId: UUID?
    public var localKey: String
    public var id: String { localKey }
    public var name: String
    public var slotKey: String
    public var grams: Double
    public var amountText: String
    public var kcal: Double
    public var fatG: Double
    public var carbsG: Double
    public var netCarbsG: Double
    public var proteinG: Double
    public var isPlanned: Bool
    public var isDefault: Bool
    public var eatenAt: String?
    public var note: String?

    public init(entryId: UUID? = nil, localKey: String? = nil, name: String, slotKey: String, grams: Double,
                amountText: String, kcal: Double, fatG: Double, carbsG: Double, netCarbsG: Double,
                proteinG: Double, isPlanned: Bool = false, isDefault: Bool = false,
                eatenAt: String? = nil, note: String? = nil) {
        self.entryId = entryId
        self.localKey = localKey ?? entryId?.uuidString.lowercased() ?? "\(slotKey)|\(name)|\(amountText)|\(Int(kcal.rounded()))"
        self.name = name
        self.slotKey = slotKey
        self.grams = grams
        self.amountText = amountText
        self.kcal = kcal
        self.fatG = fatG
        self.carbsG = carbsG
        self.netCarbsG = netCarbsG
        self.proteinG = proteinG
        self.isPlanned = isPlanned
        self.isDefault = isDefault
        self.eatenAt = eatenAt
        self.note = note
    }
}

public struct FallbackSlotSection: Codable, Equatable, Sendable, Identifiable {
    public var id: String { slotKey }
    public var slotKey: String
    public var entries: [FallbackEntry]

    public init(slotKey: String, entries: [FallbackEntry]) {
        self.slotKey = slotKey
        self.entries = entries
    }
}

public struct FallbackDay: Codable, Equatable, Sendable {
    public var date: String
    public var totals: Nutrients
    public var eaten: Nutrients
    public var planned: Nutrients
    public var goalsSummary: String?
    public var detailsSummary: String?
    public var note: String?
    public var slots: [FallbackSlotSection]
    public var rawText: String

    public init(date: String, totals: Nutrients = .init(), eaten: Nutrients = .init(), planned: Nutrients = .init(),
                goalsSummary: String? = nil, detailsSummary: String? = nil, note: String? = nil,
                slots: [FallbackSlotSection] = [], rawText: String = "") {
        self.date = date
        self.totals = totals
        self.eaten = eaten
        self.planned = planned
        self.goalsSummary = goalsSummary
        self.detailsSummary = detailsSummary
        self.note = note
        self.slots = slots
        self.rawText = rawText
    }

    public var entries: [FallbackEntry] { slots.flatMap(\.entries) }
}

public struct FallbackGoals: Codable, Equatable, Sendable {
    public struct Item: Codable, Equatable, Sendable, Identifiable {
        public var id: String { label }
        public var label: String
        public var value: String

        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public var targets: Targets?
    public var effectiveFrom: String?
    public var items: [Item]
    public var rawText: String

    public init(targets: Targets? = nil, effectiveFrom: String? = nil, items: [Item] = [], rawText: String = "") {
        self.targets = targets
        self.effectiveFrom = effectiveFrom
        self.items = items
        self.rawText = rawText
    }
}

public struct FallbackPortion: Codable, Equatable, Sendable, Identifiable {
    public var id: String { "\(label)-\(grams)" }
    public var label: String
    public var grams: Double

    public init(label: String, grams: Double) {
        self.label = label
        self.grams = grams
    }
}

public struct FallbackFoodHit: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var brand: String?
    public var source: String
    public var summary: String
    public var kcalPer100g: Double?
    public var fatPer100g: Double?
    public var carbsPer100g: Double?
    public var netCarbsPer100g: Double?
    public var proteinPer100g: Double?
    public var byServing: Bool
    public var portions: [FallbackPortion]
    public var isLocal: Bool

    public init(id: String, name: String, brand: String? = nil, source: String, summary: String,
                kcalPer100g: Double? = nil, fatPer100g: Double? = nil, carbsPer100g: Double? = nil,
                netCarbsPer100g: Double? = nil, proteinPer100g: Double? = nil, byServing: Bool = false,
                portions: [FallbackPortion] = [], isLocal: Bool = true) {
        self.id = id
        self.name = name
        self.brand = brand
        self.source = source
        self.summary = summary
        self.kcalPer100g = kcalPer100g
        self.fatPer100g = fatPer100g
        self.carbsPer100g = carbsPer100g
        self.netCarbsPer100g = netCarbsPer100g
        self.proteinPer100g = proteinPer100g
        self.byServing = byServing
        self.portions = portions
        self.isLocal = isLocal
    }

    public var isExternalRef: Bool {
        id.hasPrefix("fatsecret:") || id.hasPrefix("usda:") || id.hasPrefix("off:")
    }

    public var defaultGrams: Double {
        if byServing { return 100 }
        return portions.first?.grams ?? 100
    }

    public func toSnapshotFood(grams: Double? = nil) -> Snapshot.Food? {
        guard let uuid = UUID(uuidString: id) else { return nil }
        let g = grams ?? defaultGrams
        let factor = g / 100.0
        let kcal = (kcalPer100g ?? 0) * factor
        let protein = (proteinPer100g ?? 0) * factor
        return Snapshot.Food(id: uuid, name: name, brand: brand, source: source, grams: g, kcal: kcal, proteinG: protein, byServing: byServing)
    }
}

public struct FallbackSearchResult: Equatable, Sendable {
    public var local: [FallbackFoodHit]
    public var external: [FallbackFoodHit]
    public var hasFatSecret: Bool
    public var rawText: String

    public init(local: [FallbackFoodHit] = [], external: [FallbackFoodHit] = [], hasFatSecret: Bool = false, rawText: String = "") {
        self.local = local
        self.external = external
        self.hasFatSecret = hasFatSecret
        self.rawText = rawText
    }

    public var all: [FallbackFoodHit] { local + external }
}

public struct FallbackWeightSummary: Codable, Equatable, Sendable {
    public var latestLb: Double?
    public var latestDate: String?
    public var latestOrigin: String?
    public var avg7dLb: Double?
    public var avg14dLb: Double?
    public var rateLbPerWeek: Double?
    public var rawText: String

    public init(latestLb: Double? = nil, latestDate: String? = nil, latestOrigin: String? = nil,
                avg7dLb: Double? = nil, avg14dLb: Double? = nil, rateLbPerWeek: Double? = nil, rawText: String = "") {
        self.latestLb = latestLb
        self.latestDate = latestDate
        self.latestOrigin = latestOrigin
        self.avg7dLb = avg7dLb
        self.avg14dLb = avg14dLb
        self.rateLbPerWeek = rateLbPerWeek
        self.rawText = rawText
    }
}

/// Client for the existing production `calorie_tracker` backend surface:
/// bearer-authenticated `POST /v1/tools/<tool>` plus `GET /v1/health/export`
/// (and `POST /v1/voice/log` for Watch dictation when available).
/// Requires zero native-backend-only endpoints.
public struct FallbackClient: Sendable {
    private let transport: any Transport

    public init(_ transport: any Transport) {
        self.transport = transport
    }

    private struct Problem: Decodable { var error: String }

    public func callTool(_ name: String, body: Data? = nil) async throws -> FallbackToolResult {
        let payload = body ?? Data("{}".utf8)
        let response: APIResponse
        do {
            response = try await transport.send("POST", "/v1/tools/\(name)", payload)
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.unreachable("Could not reach the server. Check the address and your connection.")
        }
        if response.status == 401 {
            throw APIError.unpaired
        }
        guard (200..<300).contains(response.status) else {
            let message = (try? JSONDecoder().decode(Problem.self, from: response.body))?.error
                ?? "The server answered \(response.status)."
            throw APIError.server(status: response.status, message: message)
        }
        guard let decoded = try? JSONDecoder().decode(FallbackToolResult.self, from: response.body) else {
            throw APIError.server(status: response.status, message: "The server's answer could not be read.")
        }
        return decoded
    }

    private func callTool<P: Encodable>(_ name: String, args: P) async throws -> FallbackToolResult {
        let data = try JSONEncoder().encode(args)
        return try await callTool(name, body: data)
    }

    // MARK: Operations

    private struct EmptyArgs: Encodable {}
    private struct DateArgs: Encodable { var date: String }
    private struct RangeArgs: Encodable { var from: String; var to: String }
    private struct SearchArgs: Encodable { var query: String }
    private struct GetFoodArgs: Encodable { var id: String }
    private struct LogFoodArgs: Encodable {
        var foodId: String
        var grams: Double
        var meal: String
        var date: String
        var status: String
    }
    private struct LogMealItemArgs: Encodable {
        var foodId: String
        var grams: Double
        var gramsEstimated: Bool?
    }
    private struct LogMealArgs: Encodable {
        var meal: String
        var date: String
        var status: String
        var idempotencyKey: String
        var items: [LogMealItemArgs]
    }
    private struct DeleteEntryArgs: Encodable { var entryId: String }
    private struct LogWeightArgs: Encodable { var weightLb: Double; var date: String }
    private struct WeightTrendArgs: Encodable { var days: Int }
    private struct LogSavedMealArgs: Encodable { var savedMealId: String; var meal: String?; var date: String }
    private struct MoveEntryArgs: Encodable { var entryId: String; var status: String }
    private struct VoiceLogArgs: Encodable { var transcript: String; var date: String?; var slot: String? }

    /// Verifies server address and API token before saving credentials or entering the app.
    @discardableResult
    public func verifyConnection(date: String) async throws -> [FallbackSlot] {
        let slots = try await listMealSlots()
        _ = try await getDay(date: date)
        return slots
    }

    public func listMealSlots() async throws -> [FallbackSlot] {
        let res = try await callTool("list_meal_slots", args: EmptyArgs())
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseMealSlots(res.text)
    }

    public func getDay(date: String) async throws -> FallbackDay {
        let res = try await callTool("get_day", args: DateArgs(date: date))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseDay(res.text, date: date)
    }

    public func getGoals(date: String) async throws -> FallbackGoals {
        let res = try await callTool("get_goals", args: DateArgs(date: date))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseGoals(res.text)
    }

    public func searchFoods(query: String) async throws -> FallbackSearchResult {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return FallbackSearchResult() }
        let res = try await callTool("search_foods", args: SearchArgs(query: trimmed))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseSearchFoods(res.text)
    }

    public func getFood(id: String) async throws -> FallbackFoodHit? {
        let res = try await callTool("get_food", args: GetFoodArgs(id: id))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseFoodDetail(res.text)
    }

    @discardableResult
    public func logFood(foodId: String, grams: Double, meal: String, date: String, status: String = "eaten") async throws -> String {
        let res = try await callTool("log_food", args: LogFoodArgs(foodId: foodId, grams: grams, meal: meal, date: date, status: status))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return res.text
    }

    /// Logs a single database/external food via `POST /v1/tools/log_meal` with an `idempotencyKey`,
    /// so retries after a dropped response or timeout never create duplicate entries.
    @discardableResult
    public func logMealFood(foodId: String, grams: Double, gramsEstimated: Bool = false, meal: String, date: String, status: String = "eaten", idempotencyKey: String) async throws -> String {
        let item = LogMealItemArgs(foodId: foodId, grams: grams, gramsEstimated: gramsEstimated ? true : nil)
        let args = LogMealArgs(meal: meal, date: date, status: status, idempotencyKey: idempotencyKey, items: [item])
        let res = try await callTool("log_meal", args: args)
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return res.text
    }

    @discardableResult
    public func deleteEntry(id: UUID) async throws -> String {
        let res = try await callTool("delete_entry", args: DeleteEntryArgs(entryId: id.uuidString.lowercased()))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return res.text
    }

    @discardableResult
    public func confirmEntry(id: UUID) async throws -> String {
        let res = try await callTool("move_entry", args: MoveEntryArgs(entryId: id.uuidString.lowercased(), status: "eaten"))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return res.text
    }

    @discardableResult
    public func logWeight(weightLb: Double, date: String) async throws -> String {
        let res = try await callTool("log_weight", args: LogWeightArgs(weightLb: weightLb, date: date))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return res.text
    }

    public func getWeightTrend(days: Int = 14) async throws -> FallbackWeightSummary {
        let res = try await callTool("get_weight_trend", args: WeightTrendArgs(days: days))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseWeightTrend(res.text)
    }

    public func listSavedMeals() async throws -> [Snapshot.SavedMeal] {
        let res = try await callTool("list_saved_meals", args: EmptyArgs())
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return FallbackParser.parseSavedMeals(res.text)
    }

    @discardableResult
    public func logSavedMeal(id: UUID, meal: String?, date: String) async throws -> String {
        let res = try await callTool("log_saved_meal", args: LogSavedMealArgs(savedMealId: id.uuidString.lowercased(), meal: meal, date: date))
        if res.isError { throw APIError.server(status: 400, message: res.text) }
        return res.text
    }

    @discardableResult
    public func logVoice(transcript: String, date: String?, slot: String?) async throws -> String {
        struct VoiceResponse: Decodable { var summary: String?; var error: String? }
        let payload = try JSONEncoder().encode(VoiceLogArgs(transcript: transcript, date: date, slot: slot))
        let response: APIResponse
        do {
            response = try await transport.send("POST", "/v1/voice/log", payload)
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.unreachable("Could not reach the server.")
        }
        if response.status == 401 { throw APIError.unpaired }
        let decoded = try? JSONDecoder().decode(VoiceResponse.self, from: response.body)
        guard (200..<300).contains(response.status) else {
            throw APIError.server(status: response.status, message: decoded?.error ?? "The server answered \(response.status).")
        }
        return decoded?.summary ?? "Logged"
    }

    /// Fetches daily totals for the Sun–Sat week containing `date`.
    /// Tries `/v1/tools/get_days`; if `agentHistory` is disabled on the server, falls back to
    /// the existing production `GET /v1/health/export` route (which has no `agentHistory` restriction).
    public func weekTotals(containing date: String) async -> [DayTotals] {
        let start = Day.weekStart(date)
        if let res = try? await callTool("get_days", args: RangeArgs(from: start, to: date)), !res.isError {
            let parsed = FallbackParser.parseDays(res.text)
            if !parsed.isEmpty { return parsed }
        }
        if let exported = await healthExportDays(from: start, to: date), !exported.isEmpty {
            return exported
        }
        return []
    }

    private struct ExportEnvelope: Decodable {
        struct ExportDay: Decodable {
            struct ExportNutrition: Decodable {
                var kcal: Double
                var fatG: Double
                var netCarbsG: Double
                var proteinG: Double
            }
            var date: String
            var hasNutrition: Bool
            var nutrition: ExportNutrition?
        }
        var days: [ExportDay]
    }

    private func healthExportDays(from: String, to: String) async -> [DayTotals]? {
        guard let response = try? await transport.send("GET", "/v1/health/export?from=\(from)&to=\(to)", nil),
              (200..<300).contains(response.status),
              let envelope = try? JSONDecoder().decode(ExportEnvelope.self, from: response.body) else { return nil }
        return envelope.days.map { d in
            let n = (d.hasNutrition ? d.nutrition : nil)
            let eaten = Nutrients(kcal: n?.kcal ?? 0, proteinG: n?.proteinG ?? 0, fatG: n?.fatG ?? 0, netCarbsG: n?.netCarbsG ?? 0)
            return DayTotals(date: d.date, eaten: eaten, planned: Nutrients())
        }
    }

    // MARK: Snapshot + Outbox Drain for Watch / Widgets

    public struct StateBundle: Equatable, Sendable {
        public var snapshot: Snapshot
        public var day: FallbackDay
        /// nil when `get_goals` failed; non-nil with `targets == nil` when the server reports no goals set.
        public var goals: FallbackGoals?
        /// True when `get_goals` failed and `snapshot.targets` kept the last known real goals.
        public var goalsUsedCached: Bool
        public var slots: [FallbackSlot]
        public var weight: FallbackWeightSummary?

        public init(snapshot: Snapshot, day: FallbackDay, goals: FallbackGoals?, goalsUsedCached: Bool = false,
                    slots: [FallbackSlot], weight: FallbackWeightSummary?) {
            self.snapshot = snapshot
            self.day = day
            self.goals = goals
            self.goalsUsedCached = goalsUsedCached
            self.slots = slots
            self.weight = weight
        }
    }

    /// Fetches all current data via existing production routes and constructs a `Snapshot`
    /// compatible with the Apple Watch app, complications, and widgets.
    public func fetchState(
        date: String,
        cursor: Int,
        usuals: [Snapshot.Food] = [],
        previousTargets: Targets? = nil,
        knownSlots: [FallbackSlot] = [],
        now: Date = .now
    ) async throws -> StateBundle {
        let day = try await getDay(date: date)

        let fetchedGoals: FallbackGoals?
        do {
            fetchedGoals = try await getGoals(date: date)
        } catch APIError.unpaired {
            throw APIError.unpaired
        } catch {
            fetchedGoals = nil
        }

        let slots: [FallbackSlot]
        do {
            let liveSlots = try await listMealSlots()
            slots = liveSlots.isEmpty ? knownSlots : liveSlots
        } catch APIError.unpaired {
            throw APIError.unpaired
        } catch {
            slots = knownSlots
        }

        let resolvedTargets: Targets
        let goalsUsedCached: Bool
        if let fetchedGoals {
            // Server answered: use parsed targets, or zero-targets (no goals set) — never invent defaults.
            resolvedTargets = fetchedGoals.targets ?? Targets(kcalMin: 0, kcalMax: 0, proteinG: 0)
            goalsUsedCached = false
        } else if let previousTargets, previousTargets.kcalMax > 0 {
            // get_goals failed transiently: preserve last known real goals.
            resolvedTargets = previousTargets
            goalsUsedCached = true
        } else {
            // No goals known: zero-targets causes Snapshot.glance(on:) to return nil so UI shows "Goals unavailable".
            resolvedTargets = Targets(kcalMin: 0, kcalMax: 0, proteinG: 0)
            goalsUsedCached = false
        }

        let weight = try? await getWeightTrend(days: 14)
        let savedMeals = (try? await listSavedMeals()) ?? []
        let priorDays = await weekTotals(containing: date)

        let slotByKey: [String: FallbackSlot] = Dictionary(
            slots.flatMap { slot -> [(String, FallbackSlot)] in
                var pairs = [(slot.name.lowercased(), slot)]
                if let slug = slot.slug { pairs.append((slug.lowercased(), slot)) }
                pairs.append((slot.id.uuidString.lowercased(), slot))
                return pairs
            },
            uniquingKeysWith: { first, _ in first }
        )

        var daysByDate = Dictionary(uniqueKeysWithValues: priorDays.map { ($0.date, $0) })
        daysByDate[date] = DayTotals(date: date, eaten: day.eaten, planned: day.planned)
        let sortedDays = daysByDate.values.sorted { $0.date < $1.date }

        var plannedMeals: [Snapshot.Meal] = []
        for section in day.slots {
            // Only offer "Eat <planned>" when we know the real slot UUID and the planned entries have IDs for move_entry.
            guard let matchedSlot = slotByKey[section.slotKey.lowercased()] else { continue }
            let plannedItems = section.entries.filter { $0.isPlanned && $0.entryId != nil }
            if !plannedItems.isEmpty {
                plannedMeals.append(Snapshot.Meal(
                    date: date,
                    slotId: matchedSlot.id,
                    slotName: matchedSlot.name,
                    items: plannedItems.map(\.name),
                    kcal: plannedItems.reduce(0) { $0 + $1.kcal },
                    proteinG: plannedItems.reduce(0) { $0 + $1.proteinG }
                ))
            }
        }

        let lastWeighIn: Snapshot.WeighIn? = weight.flatMap { w in
            guard let lb = w.latestLb, let on = w.latestDate else { return nil }
            let measuredAt = Day.date(on, hour: 7) ?? now
            return Snapshot.WeighIn(weightLb: lb, measuredAt: measuredAt, measuredOn: on, source: w.latestOrigin ?? "manual", readingsThatDay: 1)
        }

        let snapshot = Snapshot(
            version: 1,
            cursor: max(1, cursor),
            generatedAt: ISO.whole(now),
            date: date,
            targets: resolvedTargets,
            days: sortedDays,
            slots: slots.map(\.snapshotSlot),
            planned: plannedMeals,
            // Hide "Repeat last meal" in fallback mode: get_day does not expose foodIds to safely re-log.
            lastMeal: nil,
            yesterday: [],
            usuals: Snapshot.Usuals(version: "fallback-\(max(1, cursor))", foods: usuals),
            savedMeals: savedMeals,
            lastWeighIn: lastWeighIn,
            lastCapture: lastWeighIn.map { Snapshot.Capture(measuredAt: $0.measuredAt, source: $0.source) },
            quarantine: Snapshot.Quarantine(count: 0),
            pendingApprovals: 0,
            health: Snapshot.Health(writesOn: false, pending: 0)
        )

        return StateBundle(snapshot: snapshot, day: day, goals: fetchedGoals, goalsUsedCached: goalsUsedCached, slots: slots, weight: weight)
    }

    /// Drains queued native/Watch events through existing production `/v1/tools/*` routes.
    /// Uses a non-blocking cross-process file lock to prevent concurrent drains across app/widget/intents,
    /// sends `.food` via idempotent `log_meal` keyed by event ID, passes slot UUIDs directly so logs never
    /// misroute to breakfast when slots cannot be fetched, supports `.confirmSlot` via `move_entry`, and
    /// refuses to blindly resend non-idempotent events (`.savedMeal`, `.voice`) after an ambiguous timeout.
    @discardableResult
    public func drainOutbox(_ outbox: Outbox, slots: [FallbackSlot], defaultDate: String) async throws -> [EventResult] {
        guard let lock = try FallbackDrainLock.tryAcquire(folder: outbox.file.deletingLastPathComponent()) else {
            return []
        }
        defer { lock.release() }

        let waitingRows = try outbox.rows(.waiting)
        guard !waitingRows.isEmpty else { return [] }
        var availableSlots = slots
        var results: [EventResult] = []

        // Cancel any still-unsent waiting events that already have an .undo queued behind them.
        for row in waitingRows {
            if case let .undo(targetId) = row.event.body, try outbox.cancelIfUnsent(targetId) {
                let idStr = row.id.uuidString.lowercased()
                let summary = "Undone before sending"
                try outbox.settle(row.id, .done, message: summary)
                results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))
            }
        }

        func mealArg(for slotId: UUID?, capturedAt: Date) -> String? {
            if let slotId {
                if let found = availableSlots.first(where: { $0.id == slotId }) {
                    return found.apiKey
                }
                // Existing production resolveSlot accepts a lowercase slot UUID directly.
                return slotId.uuidString.lowercased()
            }
            guard !availableSlots.isEmpty else { return nil }
            let assigned = MealTime.assign(at: capturedAt, slots: availableSlots.map(\.snapshotSlot))
            if let assignedId = assigned.slot, let found = availableSlots.first(where: { $0.id == assignedId }) {
                return found.apiKey
            }
            return availableSlots.first?.apiKey
        }

        func ensureSlotsLoaded() async throws {
            if availableSlots.isEmpty {
                let fetched = try await listMealSlots()
                if !fetched.isEmpty { availableSlots = fetched }
            }
        }

        for row in waitingRows {
            let idStr = row.id.uuidString.lowercased()
            let isNonIdempotent: Bool
            switch row.event.body {
            case .savedMeal, .voice: isNonIdempotent = true
            default: isNonIdempotent = false
            }

            if isNonIdempotent, row.attempts > 0 {
                let msg = "Previous send did not finish cleanly. Check Today before logging again to avoid a duplicate."
                try outbox.settle(row.id, .refused, message: msg)
                results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: msg, summary: nil, quarantineId: nil, pendingApprovals: nil))
                continue
            }

            // Mark sending one event at a time so later events keep attempts == 0 if an earlier one fails.
            guard let event = try outbox.markSending([row.id]).first else { continue }
            let day = event.date ?? defaultDate
            do {
                switch event.body {
                case let .food(foodId, grams, estimated):
                    var meal = mealArg(for: event.slot, capturedAt: event.capturedAt)
                    if meal == nil {
                        try await ensureSlotsLoaded()
                        meal = mealArg(for: event.slot, capturedAt: event.capturedAt)
                    }
                    guard let resolvedMeal = meal else {
                        let msg = "Could not read meal slots from the server; waiting to retry."
                        try outbox.revertAttempt(event.id)
                        try outbox.note(event.id, message: msg)
                        throw APIError.unreachable(msg)
                    }
                    let summary = try await logMealFood(
                        foodId: foodId.uuidString.lowercased(),
                        grams: grams,
                        gramsEstimated: estimated,
                        meal: resolvedMeal,
                        date: day,
                        idempotencyKey: idStr
                    )
                    try outbox.settle(event.id, .done, message: summary)
                    results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))

                case .confirmSlot:
                    guard let slotId = event.slot else {
                        let msg = "No meal slot specified for planned meal."
                        try outbox.settle(event.id, .refused, message: msg)
                        results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: msg, summary: nil, quarantineId: nil, pendingApprovals: nil))
                        continue
                    }
                    if availableSlots.first(where: { $0.id == slotId }) == nil {
                        let fetched = try await listMealSlots()
                        if !fetched.isEmpty { availableSlots = fetched }
                    }
                    guard let slot = availableSlots.first(where: { $0.id == slotId }) else {
                        let msg = "Could not read meal slots from the server; waiting to retry."
                        try outbox.revertAttempt(event.id)
                        try outbox.note(event.id, message: msg)
                        throw APIError.unreachable(msg)
                    }
                    let dayData = try await getDay(date: day)
                    let matchingKeys: Set<String> = Set([slot.name.lowercased(), slot.slug?.lowercased(), slot.id.uuidString.lowercased()].compactMap { $0 })
                    let plannedIds = dayData.slots
                        .filter { matchingKeys.contains($0.slotKey.lowercased()) }
                        .flatMap(\.entries)
                        .filter(\.isPlanned)
                        .compactMap(\.entryId)
                    for entryId in plannedIds {
                        _ = try await confirmEntry(id: entryId)
                    }
                    let summary = plannedIds.isEmpty ? "\(slot.name) already eaten" : "Marked \(slot.name) eaten"
                    try outbox.settle(event.id, .done, message: summary)
                    results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))

                case let .savedMeal(savedMealId):
                    let meal = event.slot.map { mealArg(for: $0, capturedAt: event.capturedAt) ?? $0.uuidString.lowercased() }
                    let summary = try await logSavedMeal(id: savedMealId, meal: meal, date: day)
                    try outbox.settle(event.id, .done, message: summary)
                    results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))

                case let .weight(lb, _, _):
                    let summary = try await logWeight(weightLb: lb, date: day)
                    try outbox.settle(event.id, .done, message: summary)
                    results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))

                case let .voice(text):
                    let slot = event.slot.map { mealArg(for: $0, capturedAt: event.capturedAt) ?? $0.uuidString.lowercased() }
                    let summary = try await logVoice(transcript: text, date: day, slot: slot)
                    try outbox.settle(event.id, .done, message: summary)
                    results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))

                case let .undo(targetId):
                    if try outbox.cancelIfUnsent(targetId) {
                        let summary = "Undone before sending"
                        try outbox.settle(event.id, .done, message: summary)
                        results.append(EventResult(id: idStr, status: "applied", duplicate: false, message: nil, summary: summary, quarantineId: nil, pendingApprovals: nil))
                    } else {
                        let msg = "Undo is not supported in API token mode. Swipe to delete the entry in Today."
                        try outbox.settle(event.id, .refused, message: msg)
                        results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: msg, summary: nil, quarantineId: nil, pendingApprovals: nil))
                    }

                case .repeatMeal, .scale, .biometric, .claim, .discard:
                    let msg = "Not supported in API token mode."
                    try outbox.settle(event.id, .refused, message: msg)
                    results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: msg, summary: nil, quarantineId: nil, pendingApprovals: nil))
                }
            } catch APIError.unpaired {
                try outbox.revertAttempt(event.id)
                try outbox.note(event.id, message: APIError.unpaired.localizedDescription)
                throw APIError.unpaired
            } catch let APIError.server(status, msg) where status == 429 {
                try outbox.revertAttempt(event.id)
                try outbox.note(event.id, message: msg)
                throw APIError.server(status: status, message: msg)
            } catch let APIError.server(status, msg) where status == 503 && msg.localizedCaseInsensitiveContains("not configured") {
                try outbox.settle(event.id, .refused, message: msg)
                results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: msg, summary: nil, quarantineId: nil, pendingApprovals: nil))
            } catch let APIError.unreachable(msg) {
                if isNonIdempotent {
                    let refuseMsg = "Connection lost while sending. Check Today before trying again so it isn't logged twice."
                    try outbox.settle(event.id, .refused, message: refuseMsg)
                    results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: refuseMsg, summary: nil, quarantineId: nil, pendingApprovals: nil))
                    throw APIError.unreachable(msg)
                }
                try outbox.note(event.id, message: msg)
                throw APIError.unreachable(msg)
            } catch let APIError.server(status, msg) where status >= 500 {
                if isNonIdempotent {
                    let refuseMsg = "Server error (\(status)) while sending. Check Today before trying again so it isn't logged twice."
                    try outbox.settle(event.id, .refused, message: refuseMsg)
                    results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: refuseMsg, summary: nil, quarantineId: nil, pendingApprovals: nil))
                    throw APIError.server(status: status, message: msg)
                }
                try outbox.note(event.id, message: msg)
                throw APIError.server(status: status, message: msg)
            } catch {
                let msg = error.localizedDescription
                try outbox.settle(event.id, .refused, message: msg)
                results.append(EventResult(id: idStr, status: "rejected", duplicate: false, message: msg, summary: nil, quarantineId: nil, pendingApprovals: nil))
            }
        }
        return results
    }
}

/// Cross-process and in-process non-blocking file lock (`flock`) preventing concurrent fallback drains
/// across the app, widgets, and App Intents.
private final class FallbackDrainLock: @unchecked Sendable {
    private let handle: FileHandle
    private var released = false

    private init(handle: FileHandle) {
        self.handle = handle
    }

    static func tryAcquire(folder: URL) throws -> FallbackDrainLock? {
        let lockURL = folder.appendingPathComponent("fallback-drain.lock")
        let handle: FileHandle
        do {
            handle = try FileHandle(forUpdating: lockURL)
        } catch {
            _ = FileManager.default.createFile(atPath: lockURL.path, contents: nil)
            handle = try FileHandle(forUpdating: lockURL)
        }
        if flock(handle.fileDescriptor, LOCK_EX | LOCK_NB) == 0 {
            return FallbackDrainLock(handle: handle)
        }
        let code = errno
        try? handle.close()
        if code == EWOULDBLOCK || code == EAGAIN {
            return nil
        }
        throw StoreError(description: "Could not lock fallback drain (\(code)).")
    }

    func release() {
        guard !released else { return }
        released = true
        _ = flock(handle.fileDescriptor, LOCK_UN)
        try? handle.close()
    }

    deinit {
        release()
    }
}

// MARK: - Parsers for `/v1/tools/*` text responses

public enum FallbackParser {
    private static func regex(_ pattern: String) -> NSRegularExpression? {
        try? NSRegularExpression(pattern: pattern, options: [])
    }

    private static func firstCaptures(_ pattern: String, in text: String) -> [String]? {
        guard let re = regex(pattern),
              let match = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<match.numberOfRanges).map { idx in
            let range = match.range(at: idx)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return "" }
            return String(text[swiftRange])
        }
    }

    private static func number(_ text: String) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: "").trimmingCharacters(in: .whitespaces))
    }

    /// Parses `"310 kcal, 12g fat, 42g carbs (net 31g), 20g protein"` (net carbs optional).
    public static func parseMacros(_ text: String) -> (kcal: Double, fatG: Double, carbsG: Double, netCarbsG: Double, proteinG: Double)? {
        let pattern = #"([\d,]+(?:\.\d+)?)\s*kcal,\s*([\d,]+(?:\.\d+)?)g\s*fat,\s*([\d,]+(?:\.\d+)?)g\s*carbs(?:\s*\(net\s*([\d,]+(?:\.\d+)?)g\))?,\s*([\d,]+(?:\.\d+)?)g\s*protein"#
        guard let c = firstCaptures(pattern, in: text),
              let kcal = number(c[0]),
              let fat = number(c[1]),
              let carbs = number(c[2]),
              let protein = number(c[4]) else { return nil }
        let net = c[3].isEmpty ? carbs : (number(c[3]) ?? carbs)
        return (kcal, fat, carbs, net, protein)
    }

    public static func parseMealSlots(_ text: String) -> [FallbackSlot] {
        var result: [FallbackSlot] = []
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        for (idx, line) in lines.enumerated() {
            // "Breakfast (slug breakfast) around 11:00 — id <uuid>"
            guard let idCap = firstCaptures(#"—\s*id\s+([0-9a-fA-F-]{36})"#, in: line),
                  let uuid = UUID(uuidString: idCap[0]) else { continue }
            let prefix = line.components(separatedBy: " — id ").first ?? line
            let slug = firstCaptures(#"\(slug\s+([^)]+)\)"#, in: prefix)?.first
            let defaultTime = firstCaptures(#"around\s+(\d{1,2}:\d{2})"#, in: prefix)?.first
            var name = prefix
            if let r = name.range(of: " (slug ") { name = String(name[..<r.lowerBound]) }
            if let r = name.range(of: " around ") { name = String(name[..<r.lowerBound]) }
            name = name.trimmingCharacters(in: .whitespaces)
            result.append(FallbackSlot(id: uuid, name: name.isEmpty ? "Meal \(idx + 1)" : name, slug: slug, defaultTime: defaultTime, sortOrder: idx))
        }
        return result
    }

    public static func parseDay(_ text: String, date: String) -> FallbackDay {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("Nothing logged yet on ") {
            let note = firstCaptures(#"Day note:\s*(.+)"#, in: trimmed)?.first
            return FallbackDay(date: date, note: note, rawText: text)
        }

        let lines = text.components(separatedBy: .newlines)
        var totals = Nutrients()
        var eaten = Nutrients()
        var hasExplicitEaten = false
        var goalsSummary: String?
        var detailsSummary: String?
        var note: String?
        var sections: [FallbackSlotSection] = []
        var currentSlot: String?
        var currentEntries: [FallbackEntry] = []

        func flushSlot() {
            if let slot = currentSlot, !currentEntries.isEmpty {
                sections.append(FallbackSlotSection(slotKey: slot, entries: currentEntries))
            }
            currentSlot = nil
            currentEntries = []
        }

        for line in lines {
            if line.isEmpty { continue }
            if line.hasPrefix("\(date):") {
                if let m = parseMacros(line) {
                    totals = Nutrients(kcal: m.kcal, proteinG: m.proteinG, fatG: m.fatG, netCarbsG: m.netCarbsG)
                }
            } else if line.hasPrefix("Eaten so far:") {
                if let m = parseMacros(line) {
                    eaten = Nutrients(kcal: m.kcal, proteinG: m.proteinG, fatG: m.fatG, netCarbsG: m.netCarbsG)
                    hasExplicitEaten = true
                }
            } else if line.hasPrefix("Goals:") {
                goalsSummary = String(line.dropFirst("Goals:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Also:") {
                detailsSummary = String(line.dropFirst("Also:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("Day note:") {
                note = String(line.dropFirst("Day note:".count)).trimmingCharacters(in: .whitespaces)
            } else if line.hasPrefix("  ") {
                if let slot = currentSlot, let entry = parseDayEntry(line, slotKey: slot) {
                    currentEntries.append(entry)
                }
            } else if line.hasSuffix(":") {
                flushSlot()
                currentSlot = String(line.dropLast()).trimmingCharacters(in: .whitespaces)
            }
        }
        flushSlot()

        if !hasExplicitEaten {
            // If every entry is planned or none are planned, compute from entries when possible.
            let allEntries = sections.flatMap(\.entries)
            if allEntries.contains(where: \.isPlanned) {
                let eatenEntries = allEntries.filter { !$0.isPlanned }
                eaten = Nutrients(
                    kcal: eatenEntries.reduce(0) { $0 + $1.kcal },
                    proteinG: eatenEntries.reduce(0) { $0 + $1.proteinG },
                    fatG: eatenEntries.reduce(0) { $0 + $1.fatG },
                    netCarbsG: eatenEntries.reduce(0) { $0 + $1.netCarbsG }
                )
            } else {
                eaten = totals
            }
        }

        let planned = Nutrients(
            kcal: max(0, totals.kcal - eaten.kcal),
            proteinG: max(0, totals.proteinG - eaten.proteinG),
            fatG: max(0, totals.fatG - eaten.fatG),
            netCarbsG: max(0, totals.netCarbsG - eaten.netCarbsG)
        )

        return FallbackDay(
            date: date,
            totals: totals,
            eaten: eaten,
            planned: planned,
            goalsSummary: goalsSummary,
            detailsSummary: detailsSummary,
            note: note,
            slots: sections,
            rawText: text
        )
    }

    private static func parseDayEntry(_ rawLine: String, slotKey: String) -> FallbackEntry? {
        let line = rawLine.trimmingCharacters(in: .whitespaces)
        guard let sepRange = line.range(of: " — ") else { return nil }
        var head = String(line[..<sepRange.lowerBound])
        let rest = String(line[sepRange.upperBound...])

        let isPlanned = head.contains("[planned]")
        let isDefault = head.contains("[default]")
        for marker in [" [planned]", " [default]", " (one-off)", " (values estimated)"] {
            head = head.replacingOccurrences(of: marker, with: "")
        }
        let name = head.trimmingCharacters(in: .whitespaces)

        let id = firstCaptures(#"\[id\s+([0-9a-fA-F-]{36})\]"#, in: rest)?.first.flatMap(UUID.init(uuidString:))
        let eatenAt = firstCaptures(#"eaten\s+([^\s\[]+)"#, in: rest)?.first
        let note = firstCaptures(#"—\s*note:\s*(.+?)(?:\s*\[id\s+[0-9a-fA-F-]{36}\]|$)"#, in: rest)?.first

        let amountText = rest.components(separatedBy: ",").first?.trimmingCharacters(in: .whitespaces) ?? ""
        let grams: Double
        if let gCap = firstCaptures(#"~?([\d,]+(?:\.\d+)?)g\b"#, in: amountText), let g = number(gCap[0]) {
            grams = g
        } else if let sCap = firstCaptures(#"([\d,]+(?:\.\d+)?)\s*serving"#, in: amountText), let s = number(sCap[0]) {
            grams = s * 100
        } else {
            grams = 0
        }

        let m = parseMacros(rest)
        return FallbackEntry(
            entryId: id,
            name: name,
            slotKey: slotKey,
            grams: grams,
            amountText: amountText,
            kcal: m?.kcal ?? 0,
            fatG: m?.fatG ?? 0,
            carbsG: m?.carbsG ?? 0,
            netCarbsG: m?.netCarbsG ?? 0,
            proteinG: m?.proteinG ?? 0,
            isPlanned: isPlanned,
            isDefault: isDefault,
            eatenAt: eatenAt,
            note: note
        )
    }

    public static func parseGoals(_ text: String) -> FallbackGoals {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("No goals were set") {
            return FallbackGoals(targets: nil, items: [], rawText: text)
        }
        let effectiveFrom = firstCaptures(#"in force since\s+(\d{4}-\d{2}-\d{2})"#, in: trimmed)?.first
        let body: String
        if let colon = trimmed.range(of: "):") {
            body = String(trimmed[colon.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        } else {
            body = trimmed
        }

        var kcalMin: Double? = nil
        var kcalMax: Double? = nil
        var proteinG: Double? = nil
        var fatMaxG: Double? = nil
        var netCarbsMaxG: Double? = nil
        var carbsFallbackMaxG: Double? = nil
        var items: [FallbackGoals.Item] = []

        // Split on ", " followed by a capitalized nutrient label (numbers can contain commas like "2,400").
        let segments = splitGoalSegments(body)
        for seg in segments {
            // Range: "Calories 2,400–2,800 kcal" or "Fat 45–75 g"
            if let cap = firstCaptures(#"^([A-Za-z ]+?)\s+([\d,]+(?:\.\d+)?)[–-]([\d,]+(?:\.\d+)?)\s*(kcal|g|mg|mcg)"#, in: seg),
               let lo = number(cap[1]), let hi = number(cap[2]) {
                let label = cap[0].trimmingCharacters(in: .whitespaces)
                let unit = cap[3]
                items.append(.init(label: label, value: "\(cap[1])–\(cap[2]) \(unit)"))
                switch label.lowercased() {
                case "calories": (kcalMin, kcalMax) = (lo, hi)
                case "protein": proteinG = lo
                case "fat": fatMaxG = hi
                case "net carbs": netCarbsMaxG = hi
                case "carbs": carbsFallbackMaxG = hi
                default: break
                }
            } else if let cap = firstCaptures(#"^([A-Za-z ]+?)\s*([≤≥])\s*([\d,]+(?:\.\d+)?)\s*(kcal|g|mg|mcg)"#, in: seg),
                      let val = number(cap[2]) {
                let label = cap[0].trimmingCharacters(in: .whitespaces)
                let op = cap[1]
                let unit = cap[3]
                items.append(.init(label: label, value: "\(op) \(cap[2]) \(unit)"))
                switch label.lowercased() {
                case "calories": (kcalMin, kcalMax) = (val, val)
                case "protein": proteinG = val
                case "fat": fatMaxG = val
                case "net carbs": netCarbsMaxG = val
                case "carbs": carbsFallbackMaxG = val
                default: break
                }
            }
        }

        let targets: Targets?
        if let kcalMin, let kcalMax, kcalMax > 0, let proteinG {
            targets = Targets(
                kcalMin: kcalMin,
                kcalMax: kcalMax,
                proteinG: proteinG,
                fatMaxG: fatMaxG,
                netCarbsMaxG: netCarbsMaxG ?? carbsFallbackMaxG
            )
        } else {
            targets = nil
        }
        return FallbackGoals(targets: targets, effectiveFrom: effectiveFrom, items: items, rawText: text)
    }

    private static func splitGoalSegments(_ body: String) -> [String] {
        guard let re = regex(#",\s+(?=[A-Z])"#) else { return [body] }
        let ns = body as NSString
        let matches = re.matches(in: body, range: NSRange(location: 0, length: ns.length))
        var result: [String] = []
        var last = 0
        for m in matches {
            result.append(ns.substring(with: NSRange(location: last, length: m.range.location - last)).trimmingCharacters(in: .whitespaces))
            last = m.range.location + m.range.length
        }
        result.append(ns.substring(from: last).trimmingCharacters(in: .whitespaces))
        return result.filter { !$0.isEmpty }
    }

    public static func parseSearchFoods(_ text: String) -> FallbackSearchResult {
        let hasFatSecret = text.localizedCaseInsensitiveContains("fatsecret")
        if text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("No food matching ") {
            return FallbackSearchResult(local: [], external: [], hasFatSecret: hasFatSecret, rawText: text)
        }
        var local: [FallbackFoodHit] = []
        var external: [FallbackFoodHit] = []
        var inExternal = false

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line == "Held here:" { inExternal = false; continue }
            if line.hasPrefix("From the food databases") { inExternal = true; continue }
            if line.hasPrefix("Powered by fatsecret") || line.hasSuffix("did not answer; try again later for more.") { continue }

            if let hit = parseFoodLine(line, isLocal: !inExternal) {
                if inExternal { external.append(hit) } else { local.append(hit) }
            }
        }
        return FallbackSearchResult(local: local, external: external, hasFatSecret: hasFatSecret, rawText: text)
    }

    public static func parseFoodDetail(_ text: String) -> FallbackFoodHit? {
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("Powered by fatsecret") || line.hasPrefix("Data: ") { continue }
            if let hit = parseFoodLine(line, isLocal: true) { return hit }
        }
        return nil
    }

    private static func parseFoodLine(_ line: String, isLocal: Bool) -> FallbackFoodHit? {
        // Format: "<Name> [(<Brand>)] — id <id> — <rest>"
        let parts = line.components(separatedBy: " — ")
        guard parts.count >= 2 else { return nil }
        let idPart = parts[1].trimmingCharacters(in: .whitespaces)
        guard idPart.hasPrefix("id ") else { return nil }
        let id = String(idPart.dropFirst(3)).trimmingCharacters(in: .whitespaces)
        guard !id.isEmpty else { return nil }

        let (name, brand) = splitNameAndBrand(parts[0].trimmingCharacters(in: .whitespaces))
        let tail = parts.dropFirst(2).joined(separator: " — ")

        let source: String
        if id.hasPrefix("fatsecret:") || tail.contains("FatSecret") { source = "fatsecret" }
        else if id.hasPrefix("usda:") || tail.contains("USDA") { source = "usda" }
        else if id.hasPrefix("off:") || tail.contains("Open Food Facts") { source = "off" }
        else { source = "custom" }

        let byServing = tail.contains("weight unknown, values are per 1 serving")
        let macros = parseMacros(tail)
        let portions = parsePortions(tail)

        // Compact display summary for the search list
        let summary: String
        if let m = macros {
            let unit = byServing ? "serving" : "100g"
            summary = "\(Int(m.kcal.rounded())) kcal / \(unit) · \(formatOne(m.proteinG))g P · \(formatOne(m.fatG))g F · \(formatOne(m.netCarbsG))g net C"
        } else {
            summary = tail
                .replacingOccurrences(of: " (get_food gives full nutrients and portions)", with: "")
                .trimmingCharacters(in: .whitespaces)
        }

        return FallbackFoodHit(
            id: id,
            name: name,
            brand: brand,
            source: source,
            summary: summary,
            kcalPer100g: macros?.kcal,
            fatPer100g: macros?.fatG,
            carbsPer100g: macros?.carbsG,
            netCarbsPer100g: macros?.netCarbsG,
            proteinPer100g: macros?.proteinG,
            byServing: byServing,
            portions: portions,
            isLocal: isLocal
        )
    }

    private static func splitNameAndBrand(_ raw: String) -> (String, String?) {
        guard raw.hasSuffix(")"), let open = raw.lastIndex(of: "(") else { return (raw, nil) }
        let name = raw[..<open].trimmingCharacters(in: .whitespaces)
        let brand = raw[raw.index(after: open)..<raw.index(before: raw.endIndex)].trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, !brand.isEmpty else { return (raw, nil) }
        return (name, brand)
    }

    private static func parsePortions(_ text: String) -> [FallbackPortion] {
        guard let range = text.range(of: "portions: ") else { return [] }
        let after = String(text[range.upperBound...]).components(separatedBy: " — ").first ?? ""
        var portions: [FallbackPortion] = []
        for item in after.components(separatedBy: ", ") {
            if let cap = firstCaptures(#"^(.+?)\s+([\d,]+(?:\.\d+)?)g$"#, in: item.trimmingCharacters(in: .whitespaces)),
               let grams = number(cap[1]), grams > 0 {
                portions.append(FallbackPortion(label: cap[0], grams: grams))
            }
        }
        return portions
    }

    public static func parseWeightTrend(_ text: String) -> FallbackWeightSummary {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("No weigh-ins") { return FallbackWeightSummary(rawText: text) }
        var summary = FallbackWeightSummary(rawText: text)
        if let cap = firstCaptures(#"Latest:\s*([\d,]+(?:\.\d+)?)\s*lb\s*\([^)]+\)\s*on\s*(\d{4}-\d{2}-\d{2})\s*via\s*(\S+)"#, in: trimmed) {
            summary.latestLb = number(cap[0])
            summary.latestDate = cap[1]
            summary.latestOrigin = cap[2]
        }
        if let cap = firstCaptures(#"7-day avg:\s*([\d,]+(?:\.\d+)?)\s*lb"#, in: trimmed) {
            summary.avg7dLb = number(cap[0])
        }
        if let cap = firstCaptures(#"14-day avg:\s*([\d,]+(?:\.\d+)?)\s*lb"#, in: trimmed) {
            summary.avg14dLb = number(cap[0])
        }
        if let cap = firstCaptures(#"Rate:\s*(-?[\d,]+(?:\.\d+)?)\s*lb/week"#, in: trimmed) {
            summary.rateLbPerWeek = number(cap[0])
        }
        return summary
    }

    public static func parseSavedMeals(_ text: String) -> [Snapshot.SavedMeal] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("No saved") { return [] }
        var meals: [Snapshot.SavedMeal] = []
        for rawLine in text.components(separatedBy: .newlines) {
            if rawLine.hasPrefix("  ") || rawLine.trimmingCharacters(in: .whitespaces).isEmpty { continue }
            guard let cap = firstCaptures(#"^(.+?)\s+—\s+id\s+([0-9a-fA-F-]{36}):\s*(.+)$"#, in: rawLine),
                  let uuid = UUID(uuidString: cap[1]) else { continue }
            let m = parseMacros(cap[2])
            meals.append(Snapshot.SavedMeal(id: uuid, name: cap[0].trimmingCharacters(in: .whitespaces), slotId: nil, kcal: m?.kcal ?? 0, proteinG: m?.proteinG ?? 0))
        }
        return meals
    }

    public static func parseDays(_ text: String) -> [DayTotals] {
        var result: [DayTotals] = []
        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            guard let cap = firstCaptures(#"^(\d{4}-\d{2}-\d{2}):\s*(.+)$"#, in: line) else { continue }
            let date = cap[0]
            let rest = cap[1]
            if rest.hasPrefix("nothing logged") {
                result.append(DayTotals(date: date))
            } else if let m = parseMacros(rest) {
                result.append(DayTotals(date: date, eaten: Nutrients(kcal: m.kcal, proteinG: m.proteinG, fatG: m.fatG, netCarbsG: m.netCarbsG), planned: Nutrients()))
            }
        }
        return result
    }

    private static func formatOne(_ v: Double) -> String {
        v.formatted(.number.precision(.fractionLength(0...1)))
    }
}
