import Foundation

public struct APIResponse: Sendable {
    public var status: Int
    public var body: Data

    public init(status: Int, body: Data) {
        self.status = status
        self.body = body
    }
}

/// Sends one request with the device token. Throws only when no answer came.
public protocol Transport: Sendable {
    func send(_ method: String, _ path: String, _ body: Data?) async throws -> APIResponse
}

public enum APIError: Error, Equatable, LocalizedError {
    /// The phone was disconnected in Settings, or never paired.
    case unpaired
    case server(status: Int, message: String)
    case unreachable(String)

    public var errorDescription: String? {
        switch self {
        case .unpaired: "This iPhone is not paired any more. Pair it again; nothing waiting is lost."
        case let .server(_, message): message
        case let .unreachable(message): message
        }
    }
}

/// The server's native API, typed.
public struct API: Sendable {
    let transport: any Transport
    public init(_ transport: any Transport) { self.transport = transport }

    private struct Problem: Decodable { var error: String }
    private struct Nothing: Codable {}

    private func call<T: Decodable>(_ method: String, _ path: String, _ body: (some Encodable)?, as type: T.Type) async throws -> T {
        let response: APIResponse
        do {
            response = try await transport.send(method, path, body.map { try ISO.encoder().encode($0) })
        } catch let error as APIError {
            throw error
        } catch {
            throw APIError.unreachable("The server did not answer. It will be tried again.")
        }
        if response.status == 401 { throw APIError.unpaired }
        guard (200..<300).contains(response.status) else {
            let message = (try? JSONDecoder().decode(Problem.self, from: response.body))?.error ?? "The server answered \(response.status)."
            throw APIError.server(status: response.status, message: message)
        }
        do { return try ISO.decoder().decode(T.self, from: response.body) } catch {
            throw APIError.server(status: response.status, message: "The server's answer could not be read.")
        }
    }

    public func get<T: Decodable>(_ path: String, as type: T.Type = T.self) async throws -> T {
        try await call("GET", path, Nothing?.none, as: type)
    }

    public func send<T: Decodable>(_ method: String, _ path: String, _ body: some Encodable, as type: T.Type = T.self) async throws -> T {
        try await call(method, path, body, as: type)
    }

    public func snapshot(for day: String) async throws -> Snapshot { try await get("/v1/native/snapshot?date=\(day)") }
}

public struct EventResult: Decodable, Equatable, Sendable {
    public var id: String
    public var status: String
    public var duplicate: Bool
    public var message: String?
    public var summary: String?
    public var quarantineId: String?
    public var pendingApprovals: Int?
}

/// Empties the outbox. Safe to run in the app, the widget and an intent at once: the server counts each ID once.
public struct Sync: Sendable {
    public struct Report: Equatable, Sendable {
        public var results: [EventResult] = []
        /// The state after these events, if the server sent one.
        public var snapshot: Snapshot?

        public init(results: [EventResult] = [], snapshot: Snapshot? = nil) {
            self.results = results
            self.snapshot = snapshot
        }
    }

    private struct Batch: Encodable {
        var events: [Event]
        var snapshotDate: String?
    }

    private struct Answer: Decodable {
        var results: [EventResult]
        var snapshot: Snapshot?
    }

    let outbox: Outbox
    let api: API
    static let batchSize = 50

    public init(outbox: Outbox, api: API) {
        self.outbox = outbox
        self.api = api
    }

    /// Everything waiting, oldest first. An error leaves what is unsent waiting; nothing is ever dropped.
    @discardableResult
    public func drain(snapshotFor day: String?) async throws -> Report {
        var report = Report()
        var tried: Set<UUID> = []
        while true {
            let next = try outbox.waiting().map(\.id).filter { !tried.contains($0) }.prefix(Self.batchSize)
            guard !next.isEmpty else { return report }
            tried.formUnion(next)
            let batch = try outbox.markSending(Array(next))
            guard !batch.isEmpty else { continue }
            let answer: Answer
            do {
                answer = try await api.send("POST", "/v1/native/events", Batch(events: batch, snapshotDate: day))
            } catch {
                for event in batch { try outbox.note(event.id, message: error.localizedDescription) }
                throw error
            }
            for result in answer.results {
                guard let id = UUID(uuidString: result.id) else { continue }
                switch result.status {
                case "applied": try outbox.settle(id, .done, message: result.summary)
                case "cancelled": try outbox.settle(id, .cancelled, message: "Undone")
                case "conflict", "rejected": try outbox.settle(id, .refused, message: result.message ?? "The server did not accept this.")
                default: try outbox.note(id, message: result.message) // "retry": stays waiting for the next drain
                }
            }
            report.results += answer.results
            report.snapshot = answer.snapshot ?? report.snapshot
        }
    }
}

/// The last snapshot, as a file the widget and intents can read.
public struct SnapshotStore: Sendable {
    let file: URL
    public init(folder: URL) { file = folder.appendingPathComponent("snapshot.json") }

    public func load() -> Snapshot? {
        (try? Data(contentsOf: file)).flatMap { try? ISO.decoder().decode(Snapshot.self, from: $0) }
    }

    /// False when what is saved is already as new.
    @discardableResult
    public func save(_ snapshot: Snapshot) throws -> Bool {
        if let current = load(), current.cursor >= snapshot.cursor { return false }
        try ISO.encoder().encode(snapshot).write(to: file, options: .atomic)
        return true
    }

    public func clear() { try? FileManager.default.removeItem(at: file) }
}
