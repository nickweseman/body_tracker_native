import BodyCore
import Foundation
import WidgetKit

/// The one way anything native is logged: into the outbox first, then to the server if it answers. Used by the
/// app, the widgets, Shortcuts and the Watch link, in whichever process they run.
enum Hub {
    static let snapshots = SnapshotStore(folder: AppGroup.folder)

    static func outbox() throws -> Outbox { try Outbox(folder: AppGroup.folder, owner: AppGroup.isApp) }

    static func api(timeout: TimeInterval = 20) -> API { API(Server(timeout: timeout)) }
    static func fallbackClient(timeout: TimeInterval = 20) -> FallbackClient { FallbackClient(FallbackTransport(timeout: timeout)) }

    private static let fallbackUsualsFile = AppGroup.folder.appendingPathComponent("fallback-usuals.json")

    static func loadFallbackUsuals() -> [Snapshot.Food] {
        (try? Data(contentsOf: fallbackUsualsFile)).flatMap { try? ISO.decoder().decode([Snapshot.Food].self, from: $0) } ?? []
    }

    static func rememberFallbackFood(_ food: Snapshot.Food) {
        var list = loadFallbackUsuals().filter { $0.id != food.id }
        list.insert(food, at: 0)
        if list.count > 12 { list = Array(list.prefix(12)) }
        try? ISO.encoder().encode(list).write(to: fallbackUsualsFile, options: .atomic)
    }

    static func clearFallbackLocal() {
        try? FileManager.default.removeItem(at: fallbackUsualsFile)
        AppGroup.defaults.removeObject(forKey: "fallbackCursor")
    }

    static func nextFallbackCursor() -> Int {
        let current = max(AppGroup.defaults.integer(forKey: "fallbackCursor"), snapshots.load()?.cursor ?? 0)
        let next = current + 1
        AppGroup.defaults.set(next, forKey: "fallbackCursor")
        return next
    }

    static var today: String { Day.key(.now) }

    /// The last known numbers with everything still waiting already counted in.
    static func shown() -> Snapshot? {
        let waiting = (try? outbox().waiting()) ?? []
        return snapshots.load()?.applying(waiting)
    }

    static func add(_ event: Event) throws {
        try outbox().add(event)
        Log.add("\(event.kind) added")
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Sends what is waiting and fetches the current numbers. An error means they are still waiting.
    @discardableResult
    static func sync(timeout: TimeInterval = 20) async throws -> Sync.Report {
        if Vault.isFallback {
            return try await syncFallback(timeout: timeout).report
        }
        guard Vault.isPaired else { throw APIError.unpaired }
        let api = Self.api(timeout: timeout), day = today
        do {
            var report = try await Sync(outbox: outbox(), api: api).drain(snapshotFor: day)
            if report.snapshot == nil { report.snapshot = try await api.snapshot(for: day) }
            if let snapshot = report.snapshot, try snapshots.save(snapshot) { WidgetCenter.shared.reloadAllTimelines() }
            for result in report.results { Log.add("event \(result.status)\(result.duplicate ? " (again)" : "")") }
            AppGroup.defaults.set(Date.now, forKey: "lastSync")
            return report
        } catch {
            Log.add("sync failed: \(error.localizedDescription)")
            throw error
        }
    }

    /// Syncs in fallback mode using only existing production `/v1/tools/*` (+ `/v1/health/export`) routes.
    @discardableResult
    static func syncFallback(date: String? = nil, timeout: TimeInterval = 20) async throws -> (report: Sync.Report, bundle: FallbackClient.StateBundle) {
        guard Vault.isFallback else { throw APIError.unpaired }
        let client = fallbackClient(timeout: timeout)
        let targetDate = date ?? today
        do {
            let cachedSlots = (snapshots.load()?.slots ?? []).map {
                FallbackSlot(id: $0.id, name: $0.name, slug: nil, defaultTime: $0.defaultTime, sortOrder: $0.sortOrder)
            }
            let slots: [FallbackSlot]
            do {
                let liveSlots = try await client.listMealSlots()
                slots = liveSlots.isEmpty ? cachedSlots : liveSlots
            } catch APIError.unpaired {
                throw APIError.unpaired
            } catch {
                slots = cachedSlots
            }
            let results = try await client.drainOutbox(outbox(), slots: slots, defaultDate: today)
            let prev = snapshots.load()
            let previousTargets = (prev?.targets.kcalMax ?? 0) > 0 ? prev?.targets : nil
            let bundle = try await client.fetchState(
                date: targetDate,
                cursor: nextFallbackCursor(),
                usuals: loadFallbackUsuals(),
                previousTargets: previousTargets,
                knownSlots: slots
            )
            if targetDate == today, try snapshots.save(bundle.snapshot) { WidgetCenter.shared.reloadAllTimelines() }
            for result in results { Log.add("fallback event \(result.status)") }
            AppGroup.defaults.set(Date.now, forKey: "lastSync")
            return (Sync.Report(results: results, snapshot: bundle.snapshot), bundle)
        } catch {
            Log.add("fallback sync failed: \(error.localizedDescription)")
            throw error
        }
    }

    static var lastSync: Date? { AppGroup.defaults.object(forKey: "lastSync") as? Date }

    /// Logs and waits a moment for the server. The answer is what to tell the user; nothing is lost when the
    /// server does not answer.
    static func log(_ event: Event, title: String? = nil) async throws -> String {
        try add(event)
        let name = title ?? event.title(in: snapshots.load())
        guard let report = try? await sync(timeout: 8) else { return "\(name) saved. It will be sent when the server answers." }
        let id = event.id.uuidString.lowercased()
        guard let result = report.results.first(where: { $0.id == id }) else {
            // Another process sent it in the same moment.
            let row = try outbox().row(event.id)
            return row?.message ?? name
        }
        switch result.status {
        case "applied": return result.summary ?? name
        case "retry": return "\(name) saved. \(result.message ?? "It will be tried again.")"
        default: throw LogRefused(message: result.message ?? "The server did not accept this.")
        }
    }

    struct LogRefused: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }

    // MARK: Opening the app at a screen, from a widget, control or shortcut

    static let openNotification = Notification.Name("BodyTrackerOpen")

    static func requestOpen(_ screen: Screen) {
        AppGroup.defaults.set(screen.rawValue, forKey: "open")
        AppGroup.defaults.set(Date.now, forKey: "openAt")
        NotificationCenter.default.post(name: openNotification, object: nil)
    }

    static func takeOpenRequest() -> Screen? {
        defer { AppGroup.defaults.removeObject(forKey: "open") }
        guard let at = AppGroup.defaults.object(forKey: "openAt") as? Date, Date.now.timeIntervalSince(at) < 60 else { return nil }
        return AppGroup.defaults.string(forKey: "open").flatMap(Screen.init(rawValue:))
    }
}

/// Places in the app that can be opened from outside: bodytracker://voice
enum Screen: String, CaseIterable, Identifiable {
    case today, scan, voice, weigh, phone, held, health, measure, backup, diagnostics

    var id: String { rawValue }
    var url: URL { URL(string: "bodytracker://\(rawValue)")! }

    init?(_ url: URL) {
        guard url.scheme == "bodytracker", let screen = url.host.flatMap(Screen.init(rawValue:)) else { return nil }
        self = screen
    }
}

/// What happened lately, for Diagnostics. Never contents: no foods, weights, addresses or tokens.
enum Log {
    private static let file = AppGroup.folder.appendingPathComponent("log.txt")
    private static let queue = DispatchQueue(label: "log")

    static func add(_ text: String) {
        let line = "\(ISO.string(.now)) \(AppGroup.isApp ? "app" : "ext") \(text)"
        queue.async {
            var lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").suffix(299).map(String.init) ?? []
            lines.append(line)
            try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
        }
    }

    static func read() -> String { queue.sync { (try? String(contentsOf: file, encoding: .utf8)) ?? "" } }
}
