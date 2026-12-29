import Foundation
@testable import BodyCore

let chicago = TimeZone(identifier: "America/Chicago")!

func at(_ text: String) -> Date { ISO.date(text)! }

func fixture(_ name: String) throws -> Data {
    try Data(contentsOf: Bundle.module.resourceURL!.appendingPathComponent("Fixtures/\(name)"))
}

func testSnapshot() throws -> Snapshot { try ISO.decoder().decode(Snapshot.self, from: fixture("snapshot.json")) }

func tempFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A stand-in for the server: counts each event ID once, like the real one.
actor FakeServer: Transport {
    enum Mode { case normal, down, dropsAnswers, unpaired }
    var mode = Mode.normal
    var applied: [String] = []
    var requests = 0
    var verdicts: [String: String] = [:]

    func set(_ mode: Mode) { self.mode = mode }
    func judge(_ id: UUID, _ status: String) { verdicts[id.uuidString.lowercased()] = status }

    func send(_ method: String, _ path: String, _ body: Data?) async throws -> APIResponse {
        requests += 1
        if mode == .down { throw URLError(.cannotConnectToHost) }
        if mode == .unpaired { return APIResponse(status: 401, body: Data(#"{"error":"no"}"#.utf8)) }
        let json = try JSONSerialization.jsonObject(with: body ?? Data("{}".utf8)) as! [String: Any]
        let results = (json["events"] as! [[String: Any]]).map { event -> [String: Any] in
            let id = event["id"] as! String
            let status = verdicts[id] ?? "applied"
            let duplicate = applied.contains(id)
            if status == "applied", !duplicate { applied.append(id) }
            return ["id": id, "status": status, "duplicate": duplicate, "summary": "ok", "message": "because"]
        }
        if mode == .dropsAnswers { throw URLError(.networkConnectionLost) }
        return APIResponse(status: 200, body: try JSONSerialization.data(withJSONObject: ["results": results]))
    }
}
