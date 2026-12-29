import AppIntents

/// Phrases for Siri. Apple requires the app's name in each.
struct BodyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: TodayIntent(), phrases: ["What's left in \(.applicationName)", "\(.applicationName) today"],
                    shortTitle: "What’s Left", systemImageName: "chart.pie")
        AppShortcut(intent: LogTextIntent(), phrases: ["Log food in \(.applicationName)", "Log a meal in \(.applicationName)"],
                    shortTitle: "Log in Words", systemImageName: "text.bubble")
        AppShortcut(intent: LogFoodIntent(), phrases: ["Log \(\.$food) in \(.applicationName)"],
                    shortTitle: "Log a Food", systemImageName: "fork.knife")
        AppShortcut(intent: LogWeightIntent(), phrases: ["Log my weight in \(.applicationName)"],
                    shortTitle: "Log Weight", systemImageName: "scalemass")
        AppShortcut(intent: EatPlannedIntent(), phrases: ["Eat the planned meal in \(.applicationName)"],
                    shortTitle: "Eat Planned", systemImageName: "checkmark.circle")
        AppShortcut(intent: RepeatMealIntent(), phrases: ["Repeat my last meal in \(.applicationName)"],
                    shortTitle: "Repeat Meal", systemImageName: "arrow.counterclockwise")
        AppShortcut(intent: UndoIntent(), phrases: ["Undo in \(.applicationName)"],
                    shortTitle: "Undo", systemImageName: "arrow.uturn.backward")
        AppShortcut(intent: OpenScreenIntent(), phrases: ["Open the voice log in \(.applicationName)"],
                    shortTitle: "Voice Log", systemImageName: "mic")
    }
}
