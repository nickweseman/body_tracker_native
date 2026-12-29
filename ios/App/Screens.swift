import BodyCore
import SwiftUI
import UniformTypeIdentifiers

/// The screens the web app does not have, over it as a sheet.
struct NativeScreen: View {
    let screen: Screen
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch screen {
                case .weigh: WeighView()
                case .held: HeldView()
                case .health: HealthView()
                case .measure: MeasureView()
                case .voice: VoiceView()
                case .backup: BackupView()
                case .diagnostics: DiagnosticsView()
                case .phone, .today, .scan: PhoneView()
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close", systemImage: "xmark") { dismiss() } } }
        }
    }
}

func pounds(_ lb: Double) -> String { "\(lb.formatted(.number.precision(.fractionLength(1)))) lb" }

func when(_ date: Date) -> String {
    Calendar.current.isDateInToday(date) ? date.formatted(date: .omitted, time: .shortened) : date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
}

struct Problem: View {
    let text: String?
    var body: some View {
        if let text { Label(text, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).font(.subheadline) }
    }
}

// MARK: - Body scale and sync

struct ArmedRow: View {
    @ObservedObject private var scale = ScaleCentral.shared
    @EnvironmentObject private var app: AppModel

    var body: some View {
        let status = scale.armed.status(at: .now, inApp: true)
        VStack(alignment: .leading, spacing: 6) {
            Label(status.title, systemImage: status.ok ? "checkmark.circle.fill" : "exclamationmark.circle")
                .font(.headline).foregroundStyle(status.ok ? Theme.accent : .orange)
            Text(status.detail).font(.subheadline).foregroundStyle(.secondary)
            switch status.fix {
            case .pair: NavigationLink("Set up the scale") { WeighView() }
            case .allowBluetooth: Button("Open Settings") { openSettings() }
            case .turnOnBluetooth: Text("Turn on Bluetooth in Control Center or Settings.").font(.footnote)
            case .openApp, nil: EmptyView()
            }
        }
        .buttonStyle(.bordered)
    }
}

@MainActor func openSettings() { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }

struct PhoneView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var scale = ScaleCentral.shared
    @State private var confirmsSignOut = false
    @State private var confirmsForget = false

    var body: some View {
        List {
            Section {
                ArmedRow()
                if let last = app.snapshot?.lastCapture {
                    LabeledContent("Last capture", value: "\(when(last.measuredAt)) · \(CaptureSource.text(last.source))")
                }
                if let weigh = app.snapshot?.lastWeighIn {
                    LabeledContent("Last weigh-in", value: "\(pounds(weigh.weightLb)) · \(weigh.measuredOn)")
                    if weigh.readingsThatDay > 1 { Text("Lowest of \(weigh.readingsThatDay) readings that day").font(.footnote).foregroundStyle(.secondary) }
                }
                NavigationLink("Weigh now") { WeighView() }
                NavigationLink {
                    HeldView()
                } label: { LabeledContent("Held weigh-ins", value: "\(app.snapshot?.quarantine.count ?? 0)") }
                if AccessorySetup.isEnabled { Button("Set up with iOS (also works after a force-quit)") { AccessorySetup.shared.showPicker() } }
            } header: { Text("Body scale") } footer: {
                Text("iOS stops the capture when you swipe the app away or turn Bluetooth off in Control Center, and does not tell the app. Opening the app arms it again.")
            }

            Section("Sending") {
                if app.waiting > 0 {
                    LabeledContent("Waiting", value: "\(app.waiting)")
                } else {
                    Label("Everything is sent", systemImage: "checkmark").foregroundStyle(.secondary)
                }
                Problem(text: app.syncProblem)
                if let at = Hub.lastSync { LabeledContent("Last sync", value: when(at)) }
                Button { app.refresh("button", outside: true) } label: {
                    HStack { Text("Sync now"); if app.isSyncing { Spacer(); ProgressView() } }
                }
            }

            if !app.refused.isEmpty {
                Section {
                    ForEach(app.refused) { row in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(row.event.title(in: app.snapshot))
                            Text(row.message ?? "").font(.footnote).foregroundStyle(.orange)
                        }
                        .swipeActions { Button("Remove", role: .destructive) { app.dismiss(row.id) } }
                    }
                } header: { Text("Not accepted") } footer: { Text("These were not logged. Swipe to remove one after you have seen it.") }
            }

            if !app.recent.isEmpty {
                Section("Logged from this iPhone and Watch") {
                    ForEach(app.recent) { row in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(row.message ?? row.event.title(in: app.snapshot)).lineLimit(2)
                                Text(when(row.event.capturedAt) + (row.state == .waiting ? " · waiting" : "")).font(.footnote).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if row.event.canUndo { Button("Undo") { app.undo(row.id) }.buttonStyle(.bordered) }
                        }
                    }
                }
            }

            Section {
                if scale.armed.paired { Button("Forget the body scale", role: .destructive) { confirmsForget = true } }
                Button("Disconnect this iPhone", role: .destructive) { confirmsSignOut = true }
            }
        }
        .navigationTitle("This iPhone")
        .confirmationDialog("Disconnect this iPhone from the server?", isPresented: $confirmsSignOut, titleVisibility: .visible) {
            Button("Disconnect", role: .destructive) { Task { await app.signOut() } }
        } message: { Text("You need a new pairing link to connect again. Logs that are still waiting stay on this iPhone.") }
        .confirmationDialog("Forget the body scale?", isPresented: $confirmsForget, titleVisibility: .visible) {
            Button("Forget", role: .destructive) { scale.forgetBodyScale() }
        }
    }
}

extension Event {
    /// The server takes back foods, meals and typed weights. A scale reading is deleted in Trends instead.
    var canUndo: Bool {
        switch body {
        case .food, .savedMeal, .repeatMeal, .confirmSlot, .voice, .weight: true
        default: false
        }
    }
}

// MARK: - Weigh now

struct WeighView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var scale = ScaleCentral.shared
    @State private var typed = ""
    @State private var saved: String?

    var body: some View {
        List {
            Section {
                VStack(spacing: 10) {
                    Text(scale.live.map { Pounds.text(grams: $0.grams) } ?? "– – –")
                        .font(.system(size: 60, weight: .bold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                        .foregroundStyle(liveColor)
                    Text(caption).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
                .accessibilityElement(children: .combine)
            }
            if scale.armed.bluetooth == .denied || scale.armed.bluetooth == .off { Section { ArmedRow() } }
            Section {
                HStack {
                    TextField("Pounds", text: $typed).keyboardType(.decimalPad).accessibilityIdentifier("typed-weight")
                    Button("Log") { log() }.buttonStyle(.borderedProminent).disabled(value == nil)
                }
                if let saved { Label(saved, systemImage: "checkmark").foregroundStyle(Theme.accent) }
            } header: { Text("Type it instead") }
        }
        .navigationTitle("Weigh now")
        .onAppear { scale.beginWeighing() }
        .onDisappear { scale.endWeighing() }
    }

    private var liveColor: Color {
        guard let live = scale.live else { return .secondary }
        return live.isFinal ? Theme.accent : .primary
    }

    private var caption: String {
        if let live = scale.live { return live.isFinal ? "Logged" : "Hold still…" }
        if scale.isBodyConnected { return "Connected. Step on." }
        return scale.armed.paired ? "Step on the scale." : "Step on the scale with the VeSync app closed. It is found the first time you weigh."
    }

    private var value: Double? {
        guard let lb = Double(typed.replacingOccurrences(of: ",", with: ".")), (50...700).contains(lb) else { return nil }
        return lb
    }

    private func log() {
        guard let value else { return }
        app.log(Event(.weight(lb: value, at: .now, source: .manual), date: Hub.today))
        saved = "\(pounds(value)) logged"
        typed = ""
    }
}

// MARK: - Held weigh-ins

struct HeldView: View {
    struct Held: Decodable {
        struct Item: Decodable, Identifiable {
            var id: UUID
            var reason: String
            var weightLb: Double
            var measuredAt: Date
            var source: String
            var expiresAt: Date?
        }
        struct Cluster: Decodable { var count: Int; var weightLb: Double; var suggestedBandLb: Double }
        var items: [Item]
        var cluster: Cluster?
    }

    @EnvironmentObject private var app: AppModel
    @State private var held: Held?
    @State private var problem: String?

    var body: some View {
        List {
            Problem(text: problem)
            if let cluster = held?.cluster {
                Section {
                    Text("\(cluster.count) readings near \(pounds(cluster.weightLb)). If your weight moved, widen what counts as yours.")
                    Button("Accept within \(cluster.suggestedBandLb.formatted()) lb of my usual weight") {
                        Task {
                            await HealthSync.shared.change(.init(bandLb: cluster.suggestedBandLb))
                            await load()
                        }
                    }
                }
            }
            if let held {
                Section {
                    if held.items.isEmpty { Text("Nothing is held.").foregroundStyle(.secondary) }
                    ForEach(held.items) { item in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Text(pounds(item.weightLb)).font(.title3.bold())
                                Spacer()
                                Text("\(when(item.measuredAt)) · \(CaptureSource.text(item.source))").font(.footnote).foregroundStyle(.secondary)
                            }
                            Text(item.reason == "low_guard" ? "Much lower than your week. Was it a good reading?" : "Not near your usual weight.").font(.subheadline)
                            HStack {
                                Button("It was me") { answer(.claim(reading: item.id)) }.buttonStyle(.borderedProminent)
                                Button("Discard") { answer(.discard(reading: item.id)) }.buttonStyle(.bordered)
                            }
                            if let expires = item.expiresAt { Text("Deleted by itself on \(expires.formatted(date: .abbreviated, time: .omitted))").font(.footnote).foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 4)
                    }
                } footer: { Text("Held weigh-ins count nowhere: not in your weight, trends or Apple Health.") }
            } else if problem == nil { ProgressView() }
        }
        .navigationTitle("Held weigh-ins")
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        do {
            held = try await Hub.api().get("/v1/native/quarantine")
            problem = nil
        } catch { problem = error.localizedDescription }
    }

    private func answer(_ body: Event.Body) {
        Task {
            let row = await app.logNow(Event(body))
            if row?.state == .refused { problem = row?.message }
            await load()
        }
    }
}

// MARK: - Waist and calipers

struct MeasureView: View {
    @EnvironmentObject private var app: AppModel
    @AppStorage("caliperMethod") private var method = "jp3_men"
    @State private var waist = ""
    @State private var chest = ""
    @State private var abdomen = ""
    @State private var thigh = ""
    @State private var suprailiac = ""
    @State private var saved: String?
    @State private var problem: String?

    var body: some View {
        Form {
            Section("Waist") { field("Inches", $waist) }
            Section("Calipers") {
                Picker("Method", selection: $method) {
                    Text("3 sites").tag("jp3_men")
                    Text("Suprailiac only").tag("suprailiac_1")
                }
                if method == "jp3_men" {
                    field("Chest, mm", $chest)
                    field("Abdomen, mm", $abdomen)
                    field("Thigh, mm", $thigh)
                } else {
                    field("Suprailiac, mm", $suprailiac)
                }
            }
            Section {
                Button("Save") { save() }.disabled(event == nil)
                if let saved { Label(saved, systemImage: "checkmark").foregroundStyle(Theme.accent) }
                Problem(text: problem)
            } footer: { Text("Kept in Body Tracker only. The waist goes to Apple Health if you switch that on there; caliper numbers never do.") }
        }
        .navigationTitle("Waist and calipers")
    }

    private func field(_ title: String, _ text: Binding<String>) -> some View {
        LabeledContent(title) { TextField("–", text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).accessibilityLabel(title) }
    }

    private func number(_ text: String, _ range: ClosedRange<Double>) -> Double? {
        Double(text.replacingOccurrences(of: ",", with: ".")).flatMap { range.contains($0) ? $0 : nil }
    }

    private var event: Event? {
        var b = Event.Biometrics()
        if !waist.isEmpty {
            guard let inches = number(waist, 16...80) else { return nil }
            b.waistCm = (inches * 25.4).rounded() / 10
        }
        let skin = 1.0...100.0
        if method == "jp3_men", !(chest + abdomen + thigh).isEmpty {
            guard let c = number(chest, skin), let a = number(abdomen, skin), let t = number(thigh, skin) else { return nil }
            (b.method, b.chestMm, b.abdomenMm, b.thighMm) = (method, c, a, t)
        } else if method == "suprailiac_1", !suprailiac.isEmpty {
            guard let s = number(suprailiac, skin) else { return nil }
            (b.method, b.suprailiacMm) = (method, s)
        }
        return b == Event.Biometrics() ? nil : Event(.biometric(b), date: Hub.today)
    }

    private func save() {
        guard let event else { return }
        Task {
            let row = await app.logNow(event)
            problem = row?.state == .refused ? row?.message : row == nil ? app.syncProblem : nil
            guard problem == nil else { return }
            saved = row?.state == .waiting ? "Saved. It will be sent when the server answers." : "Saved"
            (waist, chest, abdomen, thigh, suprailiac) = ("", "", "", "", "")
        }
    }
}

// MARK: - Backup

/// What only this phone knows, in a readable file. No tokens, no server address.
struct Backup: Codable {
    var app = "body-tracker-native"
    var version = 1
    var madeAt = Date.now
    var build = Build.text
    var waiting: [Event]
    var ledger: [Reconcile.Ledger.Entry]?
    var snapshot: Snapshot?

    @MainActor static func make() async throws -> URL {
        let ledger = try? await Hub.api().get("/v1/native/health/ledger?since=2020-01-01", as: Reconcile.Ledger.self)
        let backup = Backup(waiting: try Hub.outbox().export(), ledger: ledger?.entries, snapshot: Hub.snapshots.load())
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("body-tracker-iphone-\(Hub.today).json")
        try ISO.encoder().encode(backup).write(to: file, options: .atomic)
        return file
    }

    /// Adding an event twice does nothing, here and on the server.
    static func restore(_ file: URL) throws -> Int {
        let open = file.startAccessingSecurityScopedResource()
        defer { if open { file.stopAccessingSecurityScopedResource() } }
        let backup = try ISO.decoder().decode(Backup.self, from: Data(contentsOf: file))
        for event in backup.waiting { try Hub.add(event) }
        return backup.waiting.count
    }
}

struct BackupView: View {
    @EnvironmentObject private var app: AppModel
    @State private var file: URL?
    @State private var isImporting = false
    @State private var note: String?
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                if let file { ShareLink("Save the backup file", item: file) } else { ProgressView() }
            } footer: {
                Text("Holds the logs still waiting on this iPhone, what was written to Apple Health, and the last totals. Your food and weight history is on the server; Settings, Export saves that.")
            }
            Section {
                Button("Restore from a file") { isImporting = true }
                if let note { Label(note, systemImage: "checkmark").foregroundStyle(Theme.accent) }
                Problem(text: problem)
            } footer: { Text("Restoring sends waiting logs once, however often you do it.") }
        }
        .navigationTitle("Backup")
        .task { do { file = try await Backup.make() } catch { problem = error.localizedDescription } }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            do {
                let count = try Backup.restore(result.get())
                note = count == 0 ? "Nothing was waiting in that file" : "\(count) logs restored"
                app.reload()
                app.refresh("restore", outside: true)
            } catch { problem = "That file could not be read." }
        }
    }
}

// MARK: - Diagnostics

struct DiagnosticsView: View {
    @EnvironmentObject private var app: AppModel
    @ObservedObject private var scale = ScaleCentral.shared
    @ObservedObject private var health = HealthSync.shared
    @State private var test: [String]?
    @State private var isTesting = false

    private var facts: [(String, String)] {
        var list: [(String, String)] = []
        func add(_ name: String, _ value: String) { list.append((name, value)) }
        let version = Bundle.main.url(forResource: "version", withExtension: "txt", subdirectory: "public")
        let web = version.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? "?"
        add("App", Build.text)
        add("Web screens", String(web.prefix(7)))
        add("Bundle ID", Bundle.main.bundleIdentifier ?? "?")
        add("Signed until", Signing.profile?.expires?.formatted(date: .abbreviated, time: .shortened) ?? "no profile")
        add("App Group", AppGroup.id ?? "missing: widgets cannot show anything")
        add("Apple Health", HealthSync.unavailableReason ?? "allowed by the signature")
        add("Health in background", Signing.has("com.apple.developer.healthkit.background-delivery") ? "allowed by the signature" : "missing from the signature")
        add("Health readable since", HealthSync.isAvailable ? health.earliestReadable.formatted(date: .abbreviated, time: .omitted) : "–")
        add("Bluetooth", scale.summary)
        add("Accessory setup", AccessorySetup.isEnabled ? AccessorySetup.shared.status : "off in this build")
        add("Watch", WatchLink.shared.summary)
        add("Background refresh", UIApplication.shared.backgroundRefreshStatus == .available ? "on" : "off")
        if let status = health.status {
            add("Readings outside the household range", "\(status.outOfBandCount)")
            let oldest = status.oldestPendingAt.map { ", oldest \(when($0))" } ?? ""
            add("Health changes waiting", "\(status.pending)\(oldest)")
        } else {
            add("Readings outside the household range", "?")
            add("Health changes waiting", "?")
        }
        add("Totals from", app.snapshot.map { "\(when($0.generatedAt)), number \($0.cursor)" } ?? "none")
        return list
    }

    private var report: String {
        var lines = facts.map { "\($0.0): \($0.1)" }
        lines += ["", "Health test:"]
        lines += test ?? ["not run"]
        lines += ["", "Log:", Log.read()]
        return lines.joined(separator: "\n")
    }

    var body: some View {
        List {
            Section { ForEach(facts, id: \.0) { fact in LabeledContent(fact.0, value: fact.1).textSelection(.enabled) } }
            Section {
                Button("Test Apple Health") {
                    isTesting = true
                    Task { test = await health.selfTest(); isTesting = false }
                }
                .disabled(isTesting)
                ForEach(test ?? [], id: \.self) { Text($0).font(.footnote.monospaced()) }
            } footer: { Text("Writes, replaces and deletes one 1 kcal sample. Nothing stays behind.") }
            Section {
                ShareLink("Share this report", item: report)
                ShareLink("Share recorded scale frames", item: Frames.read().isEmpty ? "No frames yet" : Frames.read())
            } footer: { Text("The report has no foods, weights, address or tokens. The scale frames contain weights: look before you send them.") }
            Section("Log") { Text(Log.read().split(separator: "\n").suffix(60).reversed().joined(separator: "\n")).font(.caption2.monospaced()).textSelection(.enabled) }
        }
        .navigationTitle("Diagnostics")
        .task { await health.refreshStatus() }
    }
}
