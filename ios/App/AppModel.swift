import AppIntents
import BackgroundTasks
import BodyCore
import Combine
import CoreSpotlight
import Network
import UIKit
import WidgetKit

/// Ties the parts together: what waits, what the scale does, what is shown, and when to talk to the server.
@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    nonisolated static let refreshTask = "com.nickweseman.bodytracker.refresh"

    @Published private(set) var sessionMode = Vault.sessionMode
    @Published private(set) var isPaired = Vault.isPaired
    @Published var sheet: Screen?
    @Published private(set) var snapshot: Snapshot?
    @Published private(set) var fallbackDay: FallbackDay?
    @Published private(set) var fallbackGoals: FallbackGoals?
    @Published private(set) var fallbackGoalsUsingCached = false
    @Published private(set) var fallbackSlots: [FallbackSlot] = []
    @Published private(set) var fallbackWeight: FallbackWeightSummary?
    @Published private(set) var waiting = 0
    @Published private(set) var refused: [Outbox.Row] = []
    @Published private(set) var recent: [Outbox.Row] = []
    @Published private(set) var syncProblem: String?
    @Published private(set) var isSyncing = false
    /// Where the web screens should go next.
    @Published var webPath: String?

    var isFallback: Bool { sessionMode == .fallback }
    var isConnected: Bool { sessionMode != .none }

    /// Told to the web screens.
    var onStatus: ([String: Any]) -> Void = { _ in }
    var onChanged: () -> Void = {}

    private var pending: Task<Void, Never>?
    private var isDirty = false
    private var retry: Task<Void, Never>?
    private var path: NWPathMonitor?
    private var watching: Set<AnyCancellable> = []
    private let isTesting = ProcessInfo.processInfo.environment["BT_UNIT_TEST"] == "1"

    // MARK: Life

    func launch() {
        #if DEBUG
        TestHooks.launch()
        sessionMode = Vault.sessionMode
        isPaired = Vault.isPaired
        #endif
        guard !isTesting else { return }
        Log.add("started \(UIApplication.shared.applicationState == .background ? "in background" : "by hand")")
        reload()
        let scale = ScaleCentral.shared
        scale.onReading = { [weak self] event in self?.captured(event) }
        scale.$armed.dropFirst().receive(on: DispatchQueue.main).sink { [weak self] _ in self?.tellStatus() }.store(in: &watching)
        if AccessorySetup.isEnabled { AccessorySetup.shared.launch { scale.launch() } } else { scale.launch() }
        HealthSync.shared.launch()
        WatchLink.shared.launch()
        NotificationCenter.default.addObserver(forName: Hub.openNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in AppModel.shared.takeOpenRequest() }
        }
        let path = NWPathMonitor()
        path.pathUpdateHandler = { path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in if AppModel.shared.waiting > 0 { AppModel.shared.refresh("network") } }
        }
        path.start(queue: .global(qos: .utility))
        self.path = path
        try? Hub.outbox().prune()
    }

    func becameActive() {
        guard !isTesting else { return }
        sessionMode = Vault.sessionMode
        isPaired = Vault.isPaired
        ScaleCentral.shared.becameActive()
        takeOpenRequest()
        if ShareQueue.count > 0, sheet == nil, isPaired { webPath = "/add?photo=1" }
        refresh("opened", outside: true)
        BodyShortcuts.updateAppShortcutParameters()
        // While something waits and the app is open, keep trying.
        retry?.cancel()
        retry = Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                if !Task.isCancelled, waiting > 0 { refresh("retry") }
            }
        }
    }

    func enteredBackground() {
        retry?.cancel()
        ScaleCentral.shared.enteredBackground()
        WidgetCenter.shared.reloadAllTimelines()
        scheduleRefresh()
    }

    /// iOS decides if and when. It only makes sooner what the next opening does anyway.
    private func scheduleRefresh() {
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTask)
        request.earliestBeginDate = Date.now.addingTimeInterval(30 * 60)
        try? BGTaskScheduler.shared.submit(request)
    }

    func backgroundRefresh() async {
        Log.add("background refresh")
        scheduleRefresh()
        ScaleCentral.shared.arm()
        await syncNow()
        await HealthSync.shared.run()
    }

    // MARK: Logging

    /// Everything native goes through here: safe on this phone first, then sent.
    func log(_ event: Event) {
        do { try Hub.add(event) } catch { syncProblem = "Could not be saved: \(error.localizedDescription)"; return }
        reload()
        refresh("logged", outside: true)
    }

    /// The same, waiting for the server's answer. nil: it could not even be saved.
    func logNow(_ event: Event) async -> Outbox.Row? {
        do { try Hub.add(event) } catch { syncProblem = error.localizedDescription; return nil }
        isDirty = true
        reload()
        await syncNow()
        return try? Hub.outbox().row(event.id)
    }

    private func captured(_ event: Event) {
        log(event)
        if UIApplication.shared.applicationState == .active { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    func undo(_ id: UUID) {
        do { try Hub.outbox().undo(id) } catch { syncProblem = error.localizedDescription }
        reload()
        refresh("undo", outside: true)
    }

    func dismiss(_ id: UUID) {
        try? Hub.outbox().dismiss(id)
        reload()
    }

    /// Reads what is on this phone. No network.
    func reload() {
        let outbox = try? Hub.outbox()
        waiting = (try? outbox?.count(.waiting)) ?? 0
        refused = (try? outbox?.rows(.refused)) ?? []
        recent = (try? outbox?.undoable(limit: 8)) ?? []
        let shown = Hub.shown()
        if shown != snapshot {
            if shown?.usuals != snapshot?.usuals { indexFoods(shown) }
            snapshot = shown
        }
        tellStatus()
    }

    // MARK: Server

    /// Sends and fetches soon; several reasons at once become one trip. `outside`: something changed that the
    /// web screens do not know about.
    func refresh(_ reason: String, outside: Bool = false) {
        isDirty = isDirty || outside
        guard pending == nil else { return }
        let time = Background("sync")
        pending = Task {
            try? await Task.sleep(for: .milliseconds(150))
            pending = nil
            await syncNow()
            await HealthSync.shared.run()
            time.end()
        }
    }

    func syncNow() async {
        guard Vault.isConnected else { return }
        isSyncing = true
        defer { isSyncing = false }
        do {
            if Vault.isFallback {
                let (_, bundle) = try await Hub.syncFallback(timeout: 20)
                fallbackDay = bundle.day
                if let goals = bundle.goals {
                    fallbackGoals = goals
                }
                fallbackGoalsUsingCached = bundle.goalsUsedCached
                if !bundle.slots.isEmpty { fallbackSlots = bundle.slots }
                fallbackWeight = bundle.weight
            } else {
                try await Hub.sync()
            }
            syncProblem = nil
        } catch APIError.unpaired {
            unpaired()
        } catch {
            syncProblem = error.localizedDescription
        }
        reload()
        WatchLink.shared.send()
        if isDirty {
            isDirty = false
            onChanged()
        }
    }

    // MARK: Pairing & Fallback Connect

    func pair(_ text: String) async throws {
        guard let link = PairLink(text, allowLocalHTTP: Build.allowsLocalServer) else {
            throw APIError.unreachable("That is not a pairing link. In the web app, open Settings, then “Pair iPhone”, and copy the whole link.")
        }
        try await Server.pair(link, deviceName: UIDevice.current.name)
        Log.add("paired")
        // Another server's numbers must not stay; what waits is kept and sent.
        Hub.snapshots.clear()
        Hub.clearFallbackLocal()
        fallbackDay = nil
        fallbackGoals = nil
        fallbackGoalsUsingCached = false
        fallbackSlots = []
        fallbackWeight = nil
        sessionMode = .paired
        isPaired = true
        refresh("paired", outside: true)
    }

    func connectFallback(server: String, token: String) async throws {
        guard let address = FallbackAddress(server, allowLocalHTTP: Build.allowsLocalServer) else {
            throw APIError.unreachable("Enter a valid https:// server address.")
        }
        let slots = try await Server.connectFallback(address, token: token, date: Hub.today)
        Log.add("connected via api token")
        Hub.snapshots.clear()
        Hub.clearFallbackLocal()
        fallbackGoals = nil
        fallbackGoalsUsingCached = false
        fallbackSlots = slots
        sessionMode = .fallback
        isPaired = false
        await syncNow()
    }

    /// The server does not know this phone any more. Everything waiting stays.
    func unpaired() {
        guard isConnected else { return }
        Log.add("disconnected")
        for key in [Vault.Key.deviceToken, .uiToken, .apiToken] { try? Vault.write(key, nil) }
        sessionMode = .none
        isPaired = false
        fallbackDay = nil
        fallbackGoals = nil
        fallbackGoalsUsingCached = false
        fallbackSlots = []
        fallbackWeight = nil
        sheet = nil
        WidgetCenter.shared.reloadAllTimelines()
        WatchLink.shared.send()
    }

    func signOut() async {
        if Vault.isPaired {
            struct Empty: Codable {}
            struct Answer: Decodable { var ok: Bool }
            _ = try? await Hub.api().send("POST", "/v1/native/unpair", Empty(), as: Answer.self)
        }
        Vault.clear()
        sessionMode = .none
        isPaired = false
        fallbackDay = nil
        fallbackGoals = nil
        fallbackGoalsUsingCached = false
        fallbackSlots = []
        fallbackWeight = nil
        sheet = nil
        Hub.snapshots.clear()
        Hub.clearFallbackLocal()
        reload()
        WidgetCenter.shared.reloadAllTimelines()
        WatchLink.shared.send()
    }

    // MARK: Opening

    func open(_ url: URL) { if let screen = Screen(url) { open(screen) } }

    func open(_ screen: Screen) {
        guard isConnected else { return }
        switch screen {
        case .today:
            sheet = nil
            webPath = "/"
        case .scan:
            sheet = nil
            if isPaired { webPath = "/add?scan=1" }
        default: sheet = screen
        }
    }

    private func takeOpenRequest() { if let screen = Hub.takeOpenRequest() { open(screen) } }

    // MARK: Status for the web screens

    var webStatus: [String: Any] {
        let armed = ScaleCentral.shared.armed.status(at: .now, inApp: true)
        return ["scale": armed.ok ? armed.detail : "\(armed.title). \(armed.detail)", "scaleOk": armed.ok || !ScaleCentral.shared.armed.paired,
                "held": snapshot?.quarantine.count ?? 0, "waiting": waiting, "failed": refused.count]
    }

    private func tellStatus() {
        if let data = try? ISO.encoder().encode(ScaleCentral.shared.armed) { AppGroup.defaults.set(data, forKey: "armed") }
        onStatus(webStatus)
    }

    /// The usual foods in Spotlight, each with a Log action.
    private func indexFoods(_ snapshot: Snapshot?) {
        let foods = (snapshot?.usuals.foods ?? []).map(FoodEntity.init)
        Task.detached(priority: .utility) {
            let index = CSSearchableIndex.default()
            try? await index.deleteAppEntities(ofType: FoodEntity.self)
            try? await index.indexAppEntities(foods)
        }
    }
}

extension Build {
    /// The test server in the simulator has no certificate. Never in the app on a phone.
    static var allowsLocalServer: Bool {
        #if DEBUG && targetEnvironment(simulator)
        true
        #else
        false
        #endif
    }
}

/// Time to finish after the app is closed or while iOS has woken it up.
@MainActor
final class Background {
    private var id = UIBackgroundTaskIdentifier.invalid

    init(_ name: String) {
        id = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in MainActor.assumeIsolated { self?.end() } }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
