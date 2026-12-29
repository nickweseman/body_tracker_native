import Foundation

/// The kinds of samples this app may write to Apple Health. There is no body fat, lean mass or BMI here, and no
/// way to add one from the server: an unknown key is ignored.
public enum HealthType: String, CaseIterable, Codable, Sendable {
    case energy, protein, fat, carbs, fiber, sugar, sodium, weight, waist

    /// HKQuantityTypeIdentifier raw values.
    public var identifier: String {
        let name = switch self {
        case .energy: "DietaryEnergyConsumed"
        case .protein: "DietaryProtein"
        case .fat: "DietaryFatTotal"
        case .carbs: "DietaryCarbohydrates"
        case .fiber: "DietaryFiber"
        case .sugar: "DietarySugar"
        case .sodium: "DietarySodium"
        case .weight: "BodyMass"
        case .waist: "WaistCircumference"
        }
        return "HKQuantityTypeIdentifier" + name
    }

    public var unit: String {
        switch self {
        case .energy: "kcal"
        case .weight: "kg"
        case .waist: "cm"
        case .sodium: "mg"
        default: "g"
        }
    }

    public static let dietary: [HealthType] = [.energy, .protein, .fat, .carbs, .fiber, .sugar, .sodium]
    /// Asked for first, on their own.
    public static let standard: [HealthType] = [.energy, .protein, .fat, .carbs, .fiber, .weight]

    static func all(for kind: String) -> [HealthType] {
        switch kind {
        case "weight": [.weight]
        case "waist": [.waist]
        default: dietary
        }
    }
}

/// `GET /v1/native/health/pending`: what Health should be told.
public struct HealthQueue: Codable, Sendable {
    public struct Values: Codable, Equatable, Sendable {
        public var kcal, proteinG, fatG, carbsG, fiberG, sugarG, sodiumMg, weightKg, waistCm: Double?

        public init(kcal: Double? = nil, proteinG: Double? = nil, fatG: Double? = nil, carbsG: Double? = nil, fiberG: Double? = nil,
                    sugarG: Double? = nil, sodiumMg: Double? = nil, weightKg: Double? = nil, waistCm: Double? = nil) {
            self.kcal = kcal
            self.proteinG = proteinG
            self.fatG = fatG
            self.carbsG = carbsG
            self.fiberG = fiberG
            self.sugarG = sugarG
            self.sodiumMg = sodiumMg
            self.weightKg = weightKg
            self.waistCm = waistCm
        }

        func value(_ type: HealthType) -> Double? {
            switch type {
            case .energy: kcal
            case .protein: proteinG
            case .fat: fatG
            case .carbs: carbsG
            case .fiber: fiberG
            case .sugar: sugarG
            case .sodium: sodiumMg
            case .weight: weightKg
            case .waist: waistCm
            }
        }
    }

    public struct Op: Codable, Equatable, Sendable {
        public var entityKind: String
        public var entityId: String
        public var revision: Int
        public var op: String
        public var at: Date?
        public var measuredOn: String?
        public var values: Values?
        public var partial: [String]?

        public init(entityKind: String, entityId: String, revision: Int, op: String, at: Date? = nil,
                    measuredOn: String? = nil, values: Values? = nil, partial: [String]? = nil) {
            self.entityKind = entityKind
            self.entityId = entityId
            self.revision = revision
            self.op = op
            self.at = at
            self.measuredOn = measuredOn
            self.values = values
            self.partial = partial
        }
    }

    public var enabled: Bool
    public var ops: [Op]
    public var pending: Int
    public var held: Int
}

/// `bodytracker:<entry>:<type>`. Health replaces a sample when one with the same ID and a higher version arrives,
/// so sending twice or editing never leaves two.
public struct SyncID: Hashable, Sendable {
    public var entity: String
    public var type: HealthType

    public init(entity: String, type: HealthType) {
        self.entity = entity.lowercased()
        self.type = type
    }

    public init?(_ text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 3, parts[0] == "bodytracker", UUID(uuidString: String(parts[1])) != nil,
              let type = HealthType(rawValue: String(parts[2])) else { return nil }
        self.init(entity: String(parts[1]), type: type)
    }

    public var text: String { "bodytracker:\(entity):\(type.rawValue)" }
}

/// One queue entry, turned into exactly what to save and what to delete.
public struct HealthPlan: Equatable, Sendable {
    public struct Sample: Equatable, Sendable {
        public var id: SyncID
        public var version: Int
        public var value: Double
        public var at: Date

        public init(id: SyncID, version: Int, value: Double, at: Date) {
            self.id = id
            self.version = version
            self.value = value
            self.at = at
        }
    }

    public var save: [Sample] = []
    /// Kinds this entry no longer has, for example after fiber was cleared.
    public var delete: [SyncID] = []

    /// `writable`: the kinds iOS lets this app write. `refused` names the wanted ones it does not.
    public static func make(_ op: HealthQueue.Op, writable: Set<HealthType>) -> (plan: HealthPlan, refused: [HealthType]) {
        var plan = HealthPlan()
        var refused: [HealthType] = []
        for type in HealthType.all(for: op.entityKind) {
            let id = SyncID(entity: op.entityId, type: type)
            if op.op == "write", let at = op.at, let value = op.values?.value(type), value > 0 {
                if writable.contains(type) {
                    plan.save.append(Sample(id: id, version: op.revision, value: value, at: at))
                } else {
                    refused.append(type)
                }
            } else if writable.contains(type) {
                plan.delete.append(id)
            } else if op.op == "delete", HealthType.standard.contains(type) {
                refused.append(type) // iOS also blocks deleting without permission
            }
        }
        return (plan, refused)
    }
}

/// `POST /v1/native/health/ack`
public struct HealthAck: Codable, Equatable, Sendable {
    public var entityKind: String
    public var entityId: String
    public var revision: Int
    public var op: String
    public var ok: Bool
    public var types: [String]
    public var partial: [String]
    public var measuredOn: String?
    public var error: String?

    public init(_ op: HealthQueue.Op, saved: [HealthType], refused: [HealthType], error: String?) {
        entityKind = op.entityKind
        entityId = op.entityId
        revision = op.revision
        self.op = op.op
        measuredOn = op.measuredOn
        types = saved.map(\.rawValue)
        partial = (op.partial ?? []) + refused.map { "not allowed: \($0.rawValue)" }
        // Some kinds switched off by choice is partial; all of them off is a failure, tried again later.
        let nothingAllowed = !refused.isEmpty && saved.isEmpty
        ok = error == nil && !nothingAllowed
        self.error = error ?? (nothingAllowed ? "Apple Health does not allow writing \(refused.map(\.rawValue).joined(separator: ", "))" : nil)
    }
}

/// Health reports every deleted sample, also the ones this app deleted or replaced itself. Only the rest were
/// deleted by hand in the Health app, and those must not come back.
public struct OwnDeletes: Codable, Equatable, Sendable {
    private var ids: Set<String> = []
    public init() {}

    public mutating func willDelete(_ id: SyncID) { ids.insert(id.text) }
    public mutating func willSave(_ id: SyncID) { ids.remove(id.text) }

    /// `reported`: sync IDs of deleted samples. `existing`: which of them still have a sample (it was replaced).
    public func byHand(reported: [SyncID], existing: Set<SyncID>) -> [SyncID] {
        var seen = Set<SyncID>()
        return reported.filter { !existing.contains($0) && !ids.contains($0.text) && seen.insert($0).inserted }
    }
}

/// Is another app also writing food or weight to Health? iOS does not say when reading is refused, so an empty
/// answer is only "none found" if something else could be read.
public enum WriterCheck {
    public struct Writer: Codable, Equatable, Hashable, Sendable {
        public var name: String
        public var bundleId: String
        public var types: [String]

        public init(name: String, bundleId: String, types: [String]) {
            self.name = name
            self.bundleId = bundleId
            self.types = types
        }
    }

    public enum State: String, Codable, Sendable {
        case unknown
        case found = "writers_found"
        case none = "none_found"
        case cannotSee = "cannot_see"
    }

    /// `foundPerType`: other apps' sources in the whole history. `otherDataVisible`: any sample of another
    /// source could be read at all, of any kind.
    public static func judge(foundPerType: [HealthType: [(name: String, bundleId: String)]], asked: Bool,
                             otherDataVisible: Bool) -> (state: State, writers: [Writer]) {
        var byApp: [String: Writer] = [:]
        for type in HealthType.allCases {
            for source in foundPerType[type] ?? [] {
                byApp[source.bundleId, default: Writer(name: source.name, bundleId: source.bundleId, types: [])].types.append(type.rawValue)
            }
        }
        let writers = byApp.values.sorted { ($0.name, $0.bundleId) < ($1.name, $1.bundleId) }
        if !writers.isEmpty { return (.found, writers) }
        return (asked && otherDataVisible ? .none : .cannotSee, [])
    }
}
