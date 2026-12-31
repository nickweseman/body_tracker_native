import AppIntents
import BodyCore
import CoreSpotlight
import Foundation
import UniformTypeIdentifiers
import WidgetKit

/// Compiled into the app and the widgets: buttons run in the widget's process, Shortcuts and Siri in the app's.
/// Each saves first and then tries the server for a few seconds.

/// One of the usual foods, for Shortcuts, Siri and Spotlight.
struct FoodEntity: IndexedEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Food"
    static let defaultQuery = FoodQuery()

    var id: String
    var name: String
    var amount: String
    var kcal: Int

    init(_ food: Snapshot.Food) {
        id = food.id.uuidString
        name = food.name
        amount = food.amountText
        kcal = Int(food.kcal.rounded())
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: "\(amount) · \(kcal) kcal", image: .init(systemName: "fork.knife"))
    }

    var attributeSet: CSSearchableItemAttributeSet {
        let set = CSSearchableItemAttributeSet(contentType: .content)
        set.displayName = name
        set.contentDescription = "Log \(amount), \(kcal) kcal"
        set.keywords = ["food", "log", "eat"]
        return set
    }
}

struct FoodQuery: EntityStringQuery {
    private var foods: [FoodEntity] { Hub.snapshots.load()?.usuals.foods.map(FoodEntity.init) ?? [] }

    func entities(for identifiers: [String]) async throws -> [FoodEntity] { foods.filter { identifiers.contains($0.id) } }
    func suggestedEntities() async throws -> [FoodEntity] { foods }
    func entities(matching string: String) async throws -> [FoodEntity] {
        foods.filter { $0.name.localizedCaseInsensitiveContains(string) }
    }
}

enum IntentError: Error, CustomLocalizedStringResourceConvertible {
    case message(String)
    var localizedStringResource: LocalizedStringResource { switch self { case let .message(text): "\(text)" } }

    static let notReady = IntentError.message("Open Body Tracker once first, so it can fetch your foods.")
}

struct LogFoodIntent: AppIntent {
    static let title: LocalizedStringResource = "Log a Food"
    static let description = IntentDescription("Logs one of your usual foods with its usual amount.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Food") var food: FoodEntity
    @Parameter(title: "Grams", inclusiveRange: (1, 5000)) var grams: Double?

    init() {}
    init(_ food: FoodEntity) { self.food = food }

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$food)") { \.$grams } }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = Hub.snapshots.load(), var usual = snapshot.usuals.foods.first(where: { $0.id.uuidString == food.id })
        else { throw IntentError.notReady }
        if let grams { usual.grams = grams }
        let answer = try await Hub.log(QuickMeals.log(usual, slots: snapshot.slots, at: .now))
        return .result(dialog: "\(answer)")
    }
}

struct LogTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Food in Words"
    static let description = IntentDescription("Logs what you say or type, like “two eggs and a banana”. New foods wait for your approval in the app.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "What you ate", requestValueDialog: "What did you eat?") var text: String

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$text)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let when = MealTime.assign(at: .now, slots: Hub.snapshots.load()?.slots ?? [])
        let answer = try await Hub.log(Event(.voice(text), date: when.date, slot: when.slot))
        return .result(dialog: "\(answer)")
    }
}

struct LogWeightIntent: AppIntent {
    static let title: LocalizedStringResource = "Log Weight"
    static let description = IntentDescription("Logs a weigh-in in pounds.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    @Parameter(title: "Pounds", inclusiveRange: (50, 700), requestValueDialog: "How many pounds?") var pounds: Double

    static var parameterSummary: some ParameterSummary { Summary("Log \(\.$pounds) lb") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let answer = try await Hub.log(Event(.weight(lb: pounds, at: .now, source: .intent), date: Hub.today))
        return .result(dialog: "\(answer)")
    }
}

struct TodayIntent: AppIntent {
    static let title: LocalizedStringResource = "What’s Left Today"
    static let description = IntentDescription("Calories and protein left today, with planned meals counted.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    func perform() async throws -> some IntentResult & ReturnsValue<Int> & ProvidesDialog {
        _ = try? await Hub.sync(timeout: 6)
        guard let snapshot = Hub.shown(), let glance = snapshot.glance(on: Hub.today) else { throw IntentError.notReady }
        let age = snapshot.isStale(at: .now) ? " As of \(snapshot.generatedAt.formatted(date: .abbreviated, time: .shortened))." : ""
        return .result(value: glance.kcalLeft, dialog: "\(glance.kcalText) of calories, \(glance.proteinText).\(age)")
    }
}

struct EatPlannedIntent: AppIntent {
    static let title: LocalizedStringResource = "Eat the Planned Meal"
    static let description = IntentDescription("Marks today’s next planned meal as eaten.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    /// Set by the widget, so a tap means the meal that was shown. Empty: the next planned one.
    @Parameter(title: "Meal") var slot: String?
    @Parameter(title: "Date") var date: String?

    init() {}
    init(_ meal: Snapshot.Meal) {
        slot = meal.slotId.uuidString
        date = meal.date
    }

    static var parameterSummary: some ParameterSummary { Summary("Eat the planned meal") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = Hub.shown() else { throw IntentError.notReady }
        let meals = snapshot.plannedMeals(on: date ?? Hub.today)
        guard let meal = slot == nil ? meals.first : meals.first(where: { $0.slotId.uuidString == slot }) else {
            return .result(dialog: "Nothing is planned.")
        }
        let answer = try await Hub.log(QuickMeals.eat(meal))
        return .result(dialog: "\(answer)")
    }
}

struct RepeatMealIntent: AppIntent {
    static let title: LocalizedStringResource = "Repeat the Last Meal"
    static let description = IntentDescription("Logs the last meal you ate again.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    /// Set by the widget, which may be showing an older meal than the last one. Empty: the last one.
    @Parameter(title: "Meal") var slot: String?
    @Parameter(title: "Date") var date: String?

    init() {}
    init(_ meal: Snapshot.Meal) {
        slot = meal.slotId.uuidString
        date = meal.date
    }

    static var parameterSummary: some ParameterSummary { Summary("Repeat the last meal") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let snapshot = Hub.snapshots.load() else { throw IntentError.notReady }
        guard let meal = snapshot.lastMeal else { return .result(dialog: "There is no meal to repeat yet.") }
        guard slot == nil || (meal.slotId.uuidString == slot && meal.date == date) else {
            WidgetCenter.shared.reloadAllTimelines()
            throw IntentError.message("That is not the last meal any more. Look again.")
        }
        let answer = try await Hub.log(QuickMeals.again(meal, slots: snapshot.slots, at: .now))
        return .result(dialog: "\(answer)")
    }
}

struct UndoIntent: AppIntent {
    static let title: LocalizedStringResource = "Undo the Last Log"
    static let description = IntentDescription("Takes back the last thing logged from this iPhone or Apple Watch.")
    static let authenticationPolicy = IntentAuthenticationPolicy.alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let row = try Hub.outbox().lastUndoable() else { return .result(dialog: "There is nothing to undo.") }
        if Vault.isFallback, row.state != .waiting || row.attempts > 0 {
            return .result(dialog: "Already sent. Swipe to delete it on Today in the app.")
        }
        try Hub.outbox().undo(row.id)
        _ = try? await Hub.sync(timeout: 8)
        let title = row.event.title(in: Hub.snapshots.load())
        return .result(dialog: "\(title) undone.")
    }
}

enum ScreenChoice: String, AppEnum {
    case voice, scan, weigh, today
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [ScreenChoice: DisplayRepresentation] = [
        .voice: "Voice log", .scan: "Barcode scanner", .weigh: "Weigh now", .today: "Today",
    ]
}

/// Opens the app at a screen: for the Action Button and Control Center.
struct OpenScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Body Tracker"
    static let description = IntentDescription("Opens the voice log, the barcode scanner or the scale.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", default: .voice) var screen: ScreenChoice

    init() {}
    init(_ screen: ScreenChoice) { self.screen = screen }

    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

    @MainActor func perform() async throws -> some IntentResult {
        Hub.requestOpen(Screen(rawValue: screen.rawValue) ?? .today)
        return .result()
    }
}
