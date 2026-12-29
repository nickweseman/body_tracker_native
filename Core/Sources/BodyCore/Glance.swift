import Foundation

/// The "what is left today" rules, the same as packages/shared/src/native.ts in calorie_tracker. Both are
/// tested against Fixtures/glance.json.
public struct Nutrients: Codable, Equatable, Sendable {
    public var kcal, proteinG, fatG, netCarbsG: Double

    public init(kcal: Double = 0, proteinG: Double = 0, fatG: Double = 0, netCarbsG: Double = 0) {
        self.kcal = kcal
        self.proteinG = proteinG
        self.fatG = fatG
        self.netCarbsG = netCarbsG
    }
}

public struct DayTotals: Codable, Equatable, Sendable {
    public var date: String
    public var eaten, planned: Nutrients

    public init(date: String, eaten: Nutrients = .init(), planned: Nutrients = .init()) {
        self.date = date
        self.eaten = eaten
        self.planned = planned
    }
}

public struct Targets: Codable, Equatable, Sendable {
    public var kcalMin, kcalMax, proteinG: Double
    public var fatMaxG, netCarbsMaxG: Double?

    public init(kcalMin: Double, kcalMax: Double, proteinG: Double, fatMaxG: Double? = nil, netCarbsMaxG: Double? = nil) {
        self.kcalMin = kcalMin
        self.kcalMax = kcalMax
        self.proteinG = proteinG
        self.fatMaxG = fatMaxG
        self.netCarbsMaxG = netCarbsMaxG
    }
}

public struct Glance: Codable, Equatable, Sendable {
    public var date: String
    public var guideKcal: Int
    /// The week's calories are already spent; the guide shows its floor.
    public var weekSpent: Bool
    /// Guide minus eaten and planned. Negative is over.
    public var kcalLeft: Int
    public var kcalLeftBeforePlanned: Int
    public var hasPlanned: Bool
    public var proteinLeft: Int
    public var proteinLeftBeforePlanned: Int
    public var fatLeft, netCarbsLeft: Int?
    public var weekTargetKcal, weekSpentKcal: Int

    public init(on date: String, days: [DayTotals], targets: Targets) {
        let start = Day.weekStart(date)
        let weekTarget = targets.kcalMax * 7
        var before = 0.0
        for day in days where day.date >= start && day.date < date { before += day.eaten.kcal + day.planned.kcal }
        let daysLeft = Double(7 - Day.distance(from: start, to: date))
        let weekLeft = weekTarget - before
        let guide = roundHalfUp(min(targets.kcalMax, max(targets.kcalMin, weekLeft / daysLeft)))
        let today = days.first { $0.date == date } ?? DayTotals(date: date)
        let eaten = today.eaten, planned = today.planned

        self.date = date
        guideKcal = guide
        weekSpent = weekLeft <= 0
        kcalLeft = roundHalfUp(Double(guide) - eaten.kcal - planned.kcal)
        kcalLeftBeforePlanned = roundHalfUp(Double(guide) - eaten.kcal)
        hasPlanned = planned.kcal > 0 || planned.proteinG > 0
        proteinLeft = max(0, roundHalfUp(targets.proteinG - eaten.proteinG - planned.proteinG))
        proteinLeftBeforePlanned = max(0, roundHalfUp(targets.proteinG - eaten.proteinG))
        fatLeft = targets.fatMaxG.map { roundHalfUp($0 - eaten.fatG - planned.fatG) }
        netCarbsLeft = targets.netCarbsMaxG.map { roundHalfUp($0 - eaten.netCarbsG - planned.netCarbsG) }
        weekTargetKcal = roundHalfUp(weekTarget)
        weekSpentKcal = roundHalfUp(before + eaten.kcal + planned.kcal)
    }

    // MARK: Wording, the same on every surface

    public var kcalText: String { kcalLeft < 0 ? "\((-kcalLeft).formatted()) over" : "\(kcalLeft.formatted()) left" }
    public var proteinText: String { proteinLeft == 0 ? "Protein done" : "\(proteinLeft) g protein" }
    /// Only when something is planned: the number without it.
    public var beforePlannedText: String? { hasPlanned ? "\(kcalLeftBeforePlanned.formatted()) before planned" : nil }
    public var weekText: String {
        weekSpent ? "Week's calories spent. Details in the app." : "Week \(weekSpentKcal.formatted()) of \(weekTargetKcal.formatted())"
    }
    public var weekFraction: Double {
        weekTargetKcal > 0 ? min(1, max(0, Double(weekSpentKcal) / Double(weekTargetKcal))) : 0
    }
}
