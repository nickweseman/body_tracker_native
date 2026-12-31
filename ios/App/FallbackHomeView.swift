import BodyCore
import SwiftUI
import UIKit

/// Native phone interface for existing-backend API token mode.
/// Uses only existing production `/v1/tools/*` (and `/v1/health/export` for weekly context)
/// and pushes updated `Snapshot` totals to the Apple Watch and widgets after every change.
struct FallbackHomeView: View {
    @EnvironmentObject private var app: AppModel
    @State private var tab: Tab = .today

    enum Tab: Hashable { case today, add, goals }

    var body: some View {
        TabView(selection: $tab) {
            FallbackTodayTab(onTapAdd: { tab = .add })
                .tabItem { Label("Today", systemImage: "fork.knife") }
                .tag(Tab.today)

            FallbackAddTab(onLogged: { tab = .today })
                .tabItem { Label("Add Food", systemImage: "magnifyingglass") }
                .tag(Tab.add)

            FallbackGoalsWeightTab()
                .tabItem { Label("Goals & Weight", systemImage: "target") }
                .tag(Tab.goals)
        }
    }
}

// MARK: - Today tab

private struct FallbackTodayTab: View {
    @EnvironmentObject private var app: AppModel
    var onTapAdd: () -> Void

    @State private var selectedDate = Hub.today
    @State private var otherDay: FallbackDay?
    @State private var isLoadingOther = false
    @State private var problem: String?
    @State private var deletingID: UUID?

    private var isToday: Bool { selectedDate == Hub.today }
    private var displayedDay: FallbackDay? { isToday ? app.fallbackDay : otherDay }

    var body: some View {
        NavigationStack {
            List {
                if let errorText = problem ?? app.syncProblem {
                    Section { Problem(text: errorText) }
                }

                Section {
                    Picker("Day", selection: $selectedDate) {
                        Text("Yesterday").tag(Day.adding(-1, to: Hub.today))
                        Text("Today").tag(Hub.today)
                    }
                    .pickerStyle(.segmented)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 4, trailing: 0))
                }

                if isToday, let snapshot = app.snapshot, let glance = snapshot.glance(on: Hub.today) {
                    Section {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(glance.proteinText).font(.title2.bold()).foregroundStyle(Theme.accent)
                                Spacer()
                                Text(glance.kcalText + (glance.kcalLeft < 0 ? "" : " kcal"))
                                    .font(.headline)
                                    .foregroundStyle(glance.kcalLeft < 0 ? .orange : .primary)
                            }
                            if let before = glance.beforePlannedText {
                                Text(before).font(.footnote).foregroundStyle(.secondary)
                            }
                            if let day = displayedDay {
                                HStack(spacing: 12) {
                                    Text("Eaten \(Int(day.eaten.kcal.rounded())) kcal")
                                    Text("P \(Int(day.eaten.proteinG.rounded()))g")
                                    Text("F \(Int(day.eaten.fatG.rounded()))g")
                                    Text("Net C \(Int(day.eaten.netCarbsG.rounded()))g")
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            ProgressView(value: glance.weekFraction)
                                .tint(glance.weekSpent ? .orange : Theme.accent)
                            Text(glance.weekText).font(.caption).foregroundStyle(.secondary)
                            if app.fallbackGoalsUsingCached {
                                Text("Using last known goals (refresh failed)").font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 4)
                    }
                } else if let day = displayedDay {
                    Section("Summary") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(Int(day.totals.kcal.rounded())) kcal · \(Int(day.totals.proteinG.rounded()))g P · \(Int(day.totals.fatG.rounded()))g F · \(Int(day.totals.netCarbsG.rounded()))g net C")
                                .font(.subheadline)
                            if isToday {
                                let noGoalsSet = app.fallbackGoals?.rawText.hasPrefix("No goals were set") == true
                                Text(noGoalsSet ? "No daily goals set." : "Goals unavailable right now.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                if isLoadingOther || (displayedDay == nil && app.isSyncing) {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                } else if let day = displayedDay {
                    if day.slots.isEmpty {
                        Section {
                            VStack(alignment: .leading, spacing: 8) {
                                Text("Nothing logged yet on \(selectedDate).").foregroundStyle(.secondary)
                                Button("Log Food", systemImage: "plus.circle.fill", action: onTapAdd)
                                    .buttonStyle(.borderedProminent)
                            }
                            .padding(.vertical, 6)
                        }
                    } else {
                        ForEach(day.slots) { section in
                            Section(slotTitle(section.slotKey)) {
                                ForEach(section.entries) { entry in
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack {
                                            Text(entry.name).font(.body.weight(.medium))
                                            if entry.isPlanned {
                                                Text("Planned")
                                                    .font(.caption2.bold())
                                                    .padding(.horizontal, 6).padding(.vertical, 2)
                                                    .background(.orange.opacity(0.2), in: .capsule)
                                                    .foregroundStyle(.orange)
                                            }
                                            Spacer()
                                            Text("\(Int(entry.kcal.rounded())) kcal").font(.subheadline.bold())
                                        }
                                        HStack(spacing: 10) {
                                            Text(entry.amountText)
                                            Text("P \(entry.proteinG.formatted(.number.precision(.fractionLength(0...1))))g")
                                            Text("F \(entry.fatG.formatted(.number.precision(.fractionLength(0...1))))g")
                                            Text("Net C \(entry.netCarbsG.formatted(.number.precision(.fractionLength(0...1))))g")
                                        }
                                        .font(.caption).foregroundStyle(.secondary)
                                        if let note = entry.note, !note.isEmpty {
                                            Text(note).font(.caption2).foregroundStyle(.secondary)
                                        }
                                    }
                                    .padding(.vertical, 2)
                                    .opacity(deletingID != nil && deletingID == entry.entryId ? 0.4 : 1)
                                    .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                        if let entryId = entry.entryId {
                                            Button("Delete", role: .destructive) {
                                                deleteEntry(entryId)
                                            }
                                        }
                                    }
                                    .swipeActions(edge: .leading) {
                                        if entry.isPlanned, let entryId = entry.entryId {
                                            Button("Mark Eaten") {
                                                confirmPlanned(entryId)
                                            }
                                            .tint(Theme.accent)
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle(isToday ? "Today" : selectedDate)
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button("Add", systemImage: "plus", action: onTapAdd)
                }
            }
            .refreshable { await reloadSelected() }
            .task(id: selectedDate) { await reloadSelected() }
        }
    }

    private func slotTitle(_ key: String) -> String {
        app.fallbackSlots.first {
            $0.slug?.lowercased() == key.lowercased() || $0.name.lowercased() == key.lowercased()
        }?.name ?? key.capitalized
    }

    private func reloadSelected() async {
        problem = nil
        if isToday {
            await app.syncNow()
        } else {
            isLoadingOther = true
            defer { isLoadingOther = false }
            do {
                otherDay = try await Hub.fallbackClient().getDay(date: selectedDate)
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func deleteEntry(_ id: UUID) {
        deletingID = id
        problem = nil
        Task {
            defer { deletingID = nil }
            do {
                _ = try await Hub.fallbackClient().deleteEntry(id: id)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await reloadSelected()
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func confirmPlanned(_ id: UUID) {
        problem = nil
        Task {
            do {
                _ = try await Hub.fallbackClient().confirmEntry(id: id)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await reloadSelected()
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

// MARK: - Search & Log Food tab

private struct FallbackAddTab: View {
    @EnvironmentObject private var app: AppModel
    var onLogged: () -> Void

    @State private var query = ""
    @State private var results = FallbackSearchResult()
    @State private var isSearching = false
    @State private var problem: String?
    @State private var selectedFood: FallbackFoodHit?
    @State private var loggingMealID: UUID?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack {
                        TextField("Search foods…", text: $query)
                            .textInputAutocapitalization(.never)
                            .submitLabel(.search)
                            .onSubmit { runSearch() }
                            .accessibilityIdentifier("fallback-search")
                        Button("Search") { runSearch() }
                            .buttonStyle(.borderedProminent)
                            .disabled(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearching)
                    }
                }

                if let problem { Section { Problem(text: problem) } }

                if isSearching {
                    Section { HStack { Spacer(); ProgressView(); Spacer() } }
                } else {
                    if !results.local.isEmpty {
                        Section("Your Foods") {
                            ForEach(results.local) { hit in
                                foodRow(hit)
                            }
                        }
                    }
                    if !results.external.isEmpty {
                        Section {
                            ForEach(results.external) { hit in
                                foodRow(hit)
                            }
                        } header: {
                            Text("Food Databases")
                        } footer: {
                            if results.hasFatSecret {
                                Text("Powered by fatsecret Platform API (https://platform.fatsecret.com).")
                            }
                        }
                    } else if results.hasFatSecret {
                        Section {
                            Text("Powered by fatsecret Platform API (https://platform.fatsecret.com).")
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }

                if let saved = app.snapshot?.savedMeals, !saved.isEmpty {
                    Section("Saved Meals") {
                        ForEach(saved) { meal in
                            Button {
                                logSavedMeal(meal)
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(meal.name).foregroundStyle(.primary)
                                        Text("\(Int(meal.kcal.rounded())) kcal · \(Int(meal.proteinG.rounded()))g protein")
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if loggingMealID == meal.id { ProgressView() } else { Image(systemName: "plus.circle").foregroundStyle(Theme.accent) }
                                }
                            }
                            .disabled(loggingMealID != nil)
                        }
                    }
                }
            }
            .navigationTitle("Add Food")
            .sheet(item: $selectedFood) { food in
                FallbackLogFoodSheet(food: food, slots: app.fallbackSlots) {
                    selectedFood = nil
                    onLogged()
                }
                .environmentObject(app)
                .preferredColorScheme(.dark)
                .tint(Theme.accent)
            }
        }
    }

    private func foodRow(_ hit: FallbackFoodHit) -> some View {
        Button {
            selectedFood = hit
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack {
                    Text(hit.name).foregroundStyle(.primary).font(.body.weight(.medium))
                    if let brand = hit.brand {
                        Text(brand).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                Text(hit.summary).font(.caption).foregroundStyle(.secondary).lineLimit(2)
            }
            .padding(.vertical, 2)
        }
    }

    private func runSearch() {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return }
        isSearching = true
        problem = nil
        Task {
            defer { isSearching = false }
            do {
                results = try await Hub.fallbackClient().searchFoods(query: q)
                if results.all.isEmpty {
                    problem = "No foods found matching “\(q)”."
                }
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func logSavedMeal(_ meal: Snapshot.SavedMeal) {
        loggingMealID = meal.id
        problem = nil
        Task {
            defer { loggingMealID = nil }
            do {
                let assigned = MealTime.assign(at: .now, slots: app.fallbackSlots.map(\.snapshotSlot))
                let slotKey = app.fallbackSlots.first(where: { $0.id == assigned.slot })?.apiKey
                _ = try await Hub.fallbackClient().logSavedMeal(id: meal.id, meal: slotKey, date: Hub.today)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await app.syncNow()
                onLogged()
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

private struct FallbackLogFoodSheet: View {
    @EnvironmentObject private var app: AppModel
    @Environment(\.dismiss) private var dismiss

    @State private var food: FallbackFoodHit
    let slots: [FallbackSlot]
    var onDone: () -> Void

    @State private var gramsText: String
    @State private var selectedSlotKey: String
    @State private var date = Hub.today
    @State private var status = "eaten"
    @State private var isLoadingDetails = false
    @State private var isSaving = false
    @State private var problem: String?
    @State private var idempotencyKey = UUID().uuidString.lowercased()

    init(food: FallbackFoodHit, slots: [FallbackSlot], onDone: @escaping () -> Void) {
        _food = State(initialValue: food)
        self.slots = slots
        self.onDone = onDone
        let initialGrams = food.defaultGrams
        _gramsText = State(initialValue: initialGrams.rounded() == initialGrams ? "\(Int(initialGrams))" : "\(initialGrams)")
        let assigned = MealTime.assign(at: .now, slots: slots.map(\.snapshotSlot))
        let defaultSlot = slots.first(where: { $0.id == assigned.slot })?.apiKey ?? slots.first?.apiKey ?? "breakfast"
        _selectedSlotKey = State(initialValue: defaultSlot)
    }

    private var gramsValue: Double? {
        guard let v = Double(gramsText.replacingOccurrences(of: ",", with: ".")), v > 0, v <= 5000 else { return nil }
        return v
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(food.name).font(.headline)
                        if let brand = food.brand { Text(brand).font(.subheadline).foregroundStyle(.secondary) }
                        if isLoadingDetails {
                            HStack(spacing: 8) { ProgressView(); Text("Loading nutrition details…").font(.caption).foregroundStyle(.secondary) }
                        } else {
                            Text(food.summary).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }

                Section(food.byServing ? "Amount (100 = 1 serving)" : "Amount (grams)") {
                    TextField("Grams", text: $gramsText)
                        .keyboardType(.decimalPad)
                        .accessibilityIdentifier("fallback-grams")
                    if !food.portions.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(food.portions) { portion in
                                    Button("\(portion.label) (\(Int(portion.grams.rounded()))g)") {
                                        gramsText = portion.grams.rounded() == portion.grams ? "\(Int(portion.grams))" : "\(portion.grams)"
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                }
                            }
                        }
                    }
                    if let g = gramsValue, let kcal100 = food.kcalPer100g {
                        let scale = g / 100.0
                        let kcal = Int((kcal100 * scale).rounded())
                        let protein = Int(((food.proteinPer100g ?? 0) * scale).rounded())
                        let fat = Int(((food.fatPer100g ?? 0) * scale).rounded())
                        let netC = Int(((food.netCarbsPer100g ?? 0) * scale).rounded())
                        Text("\(kcal) kcal · \(protein)g P · \(fat)g F · \(netC)g net C")
                            .font(.subheadline.bold())
                            .foregroundStyle(Theme.accent)
                    }
                }

                Section("Meal") {
                    if !slots.isEmpty {
                        Picker("Slot", selection: $selectedSlotKey) {
                            ForEach(slots) { slot in
                                Text(slot.name).tag(slot.apiKey)
                            }
                        }
                    } else {
                        TextField("Meal", text: $selectedSlotKey)
                    }
                    Picker("Day", selection: $date) {
                        Text("Yesterday").tag(Day.adding(-1, to: Hub.today))
                        Text("Today").tag(Hub.today)
                    }
                    .pickerStyle(.segmented)
                    Picker("Status", selection: $status) {
                        Text("Eaten").tag("eaten")
                        Text("Planned").tag("planned")
                    }
                    .pickerStyle(.segmented)
                }

                if let problem { Section { Problem(text: problem) } }

                if food.source == "fatsecret" {
                    Section {
                        Text("Powered by fatsecret Platform API (https://platform.fatsecret.com).")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Log Food")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isSaving ? "Logging…" : "Log") { log() }
                        .disabled(gramsValue == nil || isSaving || isLoadingDetails)
                        .accessibilityIdentifier("fallback-log-confirm")
                }
            }
            .task {
                if food.isExternalRef || food.kcalPer100g == nil {
                    isLoadingDetails = true
                    defer { isLoadingDetails = false }
                    if let resolved = try? await Hub.fallbackClient().getFood(id: food.id) {
                        food = resolved
                        let g = resolved.defaultGrams
                        gramsText = g.rounded() == g ? "\(Int(g))" : "\(g)"
                    }
                }
            }
        }
    }

    private func log() {
        guard let g = gramsValue else { return }
        isSaving = true
        problem = nil
        Task {
            defer { isSaving = false }
            do {
                _ = try await Hub.fallbackClient().logMealFood(
                    foodId: food.id,
                    grams: g,
                    meal: selectedSlotKey,
                    date: date,
                    status: status,
                    idempotencyKey: idempotencyKey
                )
                if let snapFood = food.toSnapshotFood(grams: g) {
                    Hub.rememberFallbackFood(snapFood)
                }
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await app.syncNow()
                onDone()
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

// MARK: - Goals, Weight & Connection tab

private struct FallbackGoalsWeightTab: View {
    @EnvironmentObject private var app: AppModel
    @State private var weightText = ""
    @State private var weightSaved: String?
    @State private var problem: String?
    @State private var isSavingWeight = false
    @State private var confirmsDisconnect = false

    private var weightValue: Double? {
        guard let lb = Double(weightText.replacingOccurrences(of: ",", with: ".")), (44...880).contains(lb) else { return nil }
        return lb
    }

    var body: some View {
        NavigationStack {
            List {
                if let problem { Section { Problem(text: problem) } }

                Section {
                    if let goals = app.fallbackGoals, !goals.items.isEmpty {
                        ForEach(goals.items) { item in
                            LabeledContent(item.label, value: item.value)
                        }
                        if let since = goals.effectiveFrom {
                            Text("In force since \(since)").font(.footnote).foregroundStyle(.secondary)
                        }
                        if app.fallbackGoalsUsingCached {
                            Text("Showing last known goals (refresh failed).").font(.footnote).foregroundStyle(.secondary)
                        }
                    } else if let raw = app.fallbackGoals?.rawText, !raw.isEmpty {
                        Text(raw).font(.subheadline).foregroundStyle(.secondary)
                    } else {
                        Text("Goals unavailable right now. Pull to refresh.").foregroundStyle(.secondary)
                    }
                } header: { Text("Goals") }

                Section("Weight") {
                    if let w = app.fallbackWeight, let lb = w.latestLb {
                        LabeledContent("Latest", value: "\(pounds(lb))\(w.latestDate.map { " · \($0)" } ?? "")")
                        if let avg7 = w.avg7dLb { LabeledContent("7-day average", value: pounds(avg7)) }
                        if let avg14 = w.avg14dLb { LabeledContent("14-day average", value: pounds(avg14)) }
                        if let rate = w.rateLbPerWeek {
                            LabeledContent("Trend", value: "\(rate.formatted(.number.precision(.fractionLength(1)))) lb/week")
                        }
                    } else {
                        Text("No weigh-ins recorded yet.").foregroundStyle(.secondary)
                    }
                    HStack {
                        TextField("Weight (lb)", text: $weightText)
                            .keyboardType(.decimalPad)
                            .accessibilityIdentifier("fallback-weight")
                        Button(isSavingWeight ? "Saving…" : "Log Weight") { logWeight() }
                            .buttonStyle(.borderedProminent)
                            .disabled(weightValue == nil || isSavingWeight)
                            .accessibilityIdentifier("fallback-log-weight")
                    }
                    if let weightSaved {
                        Label(weightSaved, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                    }
                }

                Section {
                    LabeledContent("Mode", value: "API token (existing backend)")
                    LabeledContent("Watch", value: WatchLink.shared.summary)
                    if let at = Hub.lastSync { LabeledContent("Last sync", value: when(at)) }
                    Button {
                        Task { await app.syncNow() }
                    } label: {
                        HStack { Text("Sync & update Watch now"); if app.isSyncing { Spacer(); ProgressView() } }
                    }
                    Button("Diagnostics") { app.open(.diagnostics) }
                    Button("Disconnect", role: .destructive) { confirmsDisconnect = true }
                } header: { Text("Connection") } footer: {
                    Text("Using your existing server’s /v1/tools API. Disconnect any time to pair with a pairing link once the native backend is deployed.")
                }
            }
            .navigationTitle("Goals & Weight")
            .refreshable { await app.syncNow() }
            .confirmationDialog("Disconnect this iPhone?", isPresented: $confirmsDisconnect, titleVisibility: .visible) {
                Button("Disconnect", role: .destructive) { Task { await app.signOut() } }
            } message: {
                Text("Your API token will be removed from Keychain. You can reconnect with a token or pairing link.")
            }
        }
    }

    private func logWeight() {
        guard let lb = weightValue else { return }
        isSavingWeight = true
        problem = nil
        weightSaved = nil
        Task {
            defer { isSavingWeight = false }
            do {
                _ = try await Hub.fallbackClient().logWeight(weightLb: lb, date: Hub.today)
                weightText = ""
                weightSaved = "\(pounds(lb)) logged"
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                await app.syncNow()
            } catch APIError.unpaired {
                app.unpaired()
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}
