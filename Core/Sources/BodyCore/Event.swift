import Foundation

/// One thing that happened on the phone or watch, sent to `POST /v1/native/events`. The ID is made at the tap
/// and never changes, so however often an event is delivered it counts once.
public struct Event: Codable, Equatable, Sendable, Identifiable {
    public struct Biometrics: Equatable, Sendable {
        public var waistCm: Double?
        public var suprailiacMm, chestMm, abdomenMm, thighMm: Double?
        /// "suprailiac_1" or "jp3_men", as the server names them.
        public var method: String?

        public init(waistCm: Double? = nil, method: String? = nil, suprailiacMm: Double? = nil,
                    chestMm: Double? = nil, abdomenMm: Double? = nil, thighMm: Double? = nil) {
            self.waistCm = waistCm
            self.method = method
            self.suprailiacMm = suprailiacMm
            self.chestMm = chestMm
            self.abdomenMm = abdomenMm
            self.thighMm = thighMm
        }
    }

    public enum Body: Equatable, Sendable {
        case food(id: UUID, grams: Double, estimated: Bool)
        case savedMeal(id: UUID)
        case repeatMeal(fromDate: String, fromSlot: UUID)
        case confirmSlot
        case voice(String)
        case weight(lb: Double, at: Date, source: Source)
        case scale(grams: Int, impedance: Int?, at: Date, model: String?)
        case biometric(Biometrics)
        case claim(reading: UUID)
        case discard(reading: UUID)
        case undo(event: UUID)
    }

    public enum Source: String, Codable, Sendable { case phone, watch, widget, intent, manual }

    public var id: UUID
    public var capturedAt: Date
    public var date: String?
    public var slot: UUID?
    public var body: Body

    public init(_ body: Body, date: String? = nil, slot: UUID? = nil, id: UUID = UUID(), at now: Date = .now) {
        self.id = id
        // Whole milliseconds, so an event is equal to itself after a trip through JSON.
        capturedAt = Date(timeIntervalSince1970: (now.timeIntervalSince1970 * 1000).rounded() / 1000)
        self.date = date
        self.slot = slot
        self.body = body
    }

    private enum Key: String, CodingKey {
        case id, kind, capturedAt, date, slotId, foodId, grams, gramsEstimated, savedMealId, fromDate, fromSlotId
        case transcript, weightLb, measuredAt, source, weightGrams, impedanceOhm, scaleModel, readingId, eventId
        case waistCm, caliperMethod, caliperSuprailiacMm, caliperChestMm, caliperAbdomenMm, caliperThighMm
    }

    public var kind: String {
        switch body {
        case .food: "food.log"
        case .savedMeal: "saved_meal.log"
        case .repeatMeal: "meal.repeat"
        case .confirmSlot: "slot.confirm"
        case .voice: "voice.text"
        case .weight: "weight.manual"
        case .scale: "scale.reading"
        case .biometric: "biometric.log"
        case .claim: "quarantine.claim"
        case .discard: "quarantine.discard"
        case .undo: "undo"
        }
    }

    /// UUIDs in lower case, as the server's database returns them.
    private static func text(_ id: UUID) -> String { id.uuidString.lowercased() }

    public func encode(to encoder: any Encoder) throws {
        var c = encoder.container(keyedBy: Key.self)
        try c.encode(Self.text(id), forKey: .id)
        try c.encode(kind, forKey: .kind)
        try c.encode(ISO.string(capturedAt), forKey: .capturedAt)
        try c.encodeIfPresent(date, forKey: .date)
        try c.encodeIfPresent(slot.map(Self.text), forKey: .slotId)
        switch body {
        case let .food(id, grams, estimated):
            try c.encode(Self.text(id), forKey: .foodId)
            try c.encode(grams, forKey: .grams)
            if estimated { try c.encode(true, forKey: .gramsEstimated) }
        case let .savedMeal(id): try c.encode(Self.text(id), forKey: .savedMealId)
        case let .repeatMeal(fromDate, fromSlot):
            try c.encode(fromDate, forKey: .fromDate)
            try c.encode(Self.text(fromSlot), forKey: .fromSlotId)
        case .confirmSlot: break
        case let .voice(text): try c.encode(text, forKey: .transcript)
        case let .weight(lb, at, source):
            try c.encode(lb, forKey: .weightLb)
            try c.encode(ISO.string(at), forKey: .measuredAt)
            try c.encode(source, forKey: .source)
        case let .scale(grams, impedance, at, model):
            try c.encode(grams, forKey: .weightGrams)
            try c.encodeIfPresent(impedance, forKey: .impedanceOhm)
            try c.encode(ISO.string(at), forKey: .measuredAt)
            try c.encodeIfPresent(model, forKey: .scaleModel)
        case let .biometric(b):
            try c.encodeIfPresent(b.waistCm, forKey: .waistCm)
            try c.encodeIfPresent(b.method, forKey: .caliperMethod)
            try c.encodeIfPresent(b.suprailiacMm, forKey: .caliperSuprailiacMm)
            try c.encodeIfPresent(b.chestMm, forKey: .caliperChestMm)
            try c.encodeIfPresent(b.abdomenMm, forKey: .caliperAbdomenMm)
            try c.encodeIfPresent(b.thighMm, forKey: .caliperThighMm)
        case let .claim(id), let .discard(id): try c.encode(Self.text(id), forKey: .readingId)
        case let .undo(id): try c.encode(Self.text(id), forKey: .eventId)
        }
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        func moment(_ key: Key) throws -> Date {
            let text = try c.decode(String.self, forKey: key)
            guard let date = ISO.date(text) else {
                throw DecodingError.dataCorruptedError(forKey: key, in: c, debugDescription: "Not a date: \(text)")
            }
            return date
        }
        id = try c.decode(UUID.self, forKey: .id)
        capturedAt = try moment(.capturedAt)
        date = try c.decodeIfPresent(String.self, forKey: .date)
        slot = try c.decodeIfPresent(UUID.self, forKey: .slotId)
        let kind = try c.decode(String.self, forKey: .kind)
        switch kind {
        case "food.log":
            body = .food(id: try c.decode(UUID.self, forKey: .foodId), grams: try c.decode(Double.self, forKey: .grams),
                         estimated: try c.decodeIfPresent(Bool.self, forKey: .gramsEstimated) ?? false)
        case "saved_meal.log": body = .savedMeal(id: try c.decode(UUID.self, forKey: .savedMealId))
        case "meal.repeat":
            body = .repeatMeal(fromDate: try c.decode(String.self, forKey: .fromDate),
                               fromSlot: try c.decode(UUID.self, forKey: .fromSlotId))
        case "slot.confirm": body = .confirmSlot
        case "voice.text": body = .voice(try c.decode(String.self, forKey: .transcript))
        case "weight.manual":
            body = .weight(lb: try c.decode(Double.self, forKey: .weightLb), at: try moment(.measuredAt),
                           source: try c.decodeIfPresent(Source.self, forKey: .source) ?? .manual)
        case "scale.reading":
            body = .scale(grams: try c.decode(Int.self, forKey: .weightGrams),
                          impedance: try c.decodeIfPresent(Int.self, forKey: .impedanceOhm), at: try moment(.measuredAt),
                          model: try c.decodeIfPresent(String.self, forKey: .scaleModel))
        case "biometric.log":
            body = .biometric(Biometrics(
                waistCm: try c.decodeIfPresent(Double.self, forKey: .waistCm),
                method: try c.decodeIfPresent(String.self, forKey: .caliperMethod),
                suprailiacMm: try c.decodeIfPresent(Double.self, forKey: .caliperSuprailiacMm),
                chestMm: try c.decodeIfPresent(Double.self, forKey: .caliperChestMm),
                abdomenMm: try c.decodeIfPresent(Double.self, forKey: .caliperAbdomenMm),
                thighMm: try c.decodeIfPresent(Double.self, forKey: .caliperThighMm)))
        case "quarantine.claim": body = .claim(reading: try c.decode(UUID.self, forKey: .readingId))
        case "quarantine.discard": body = .discard(reading: try c.decode(UUID.self, forKey: .readingId))
        case "undo": body = .undo(event: try c.decode(UUID.self, forKey: .eventId))
        default:
            throw DecodingError.dataCorruptedError(forKey: .kind, in: c, debugDescription: "Unknown kind \(kind)")
        }
    }

    /// A short name for lists of waiting events.
    public func title(in snapshot: Snapshot?) -> String {
        func slotName(_ id: UUID?) -> String { snapshot?.slots.first { $0.id == id }?.name ?? "Meal" }
        switch body {
        case let .food(id, grams, _):
            guard var food = snapshot?.usuals.foods.first(where: { $0.id == id }) else { return "Food, \(Int(grams)) g" }
            food.grams = grams
            return "\(food.name), \(food.amountText)"
        case let .savedMeal(id): return snapshot?.savedMeals.first { $0.id == id }?.name ?? "Saved meal"
        case let .repeatMeal(_, from): return "Repeat \(slotName(from))"
        case .confirmSlot: return "\(slotName(slot)) eaten"
        case let .voice(text): return "“\(text)”"
        case let .weight(lb, _, _): return "Weight \(lb.formatted(.number.precision(.fractionLength(1)))) lb"
        case let .scale(grams, _, _, _): return "Weigh-in \(Pounds.text(grams: grams))"
        case .biometric: return "Measurement"
        case .claim: return "Claim a held weigh-in"
        case .discard: return "Discard a held weigh-in"
        case .undo: return "Undo"
        }
    }
}

public enum Pounds {
    public static func of(grams: Int) -> Double { Double(grams) / 453.59237 }
    public static func text(grams: Int) -> String {
        "\(of(grams: grams).formatted(.number.precision(.fractionLength(1)))) lb"
    }
}
