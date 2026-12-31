import BodyCore
import Foundation

/// Requests to the server. Redirects are never followed: the only one the server's host makes is to a sign-in
/// page, and no token may travel to another address.
struct Server: Transport {
    var timeout: TimeInterval = 20

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.httpAdditionalHeaders = ["User-Agent": "BodyTracker-iOS/\(Build.version)"]
        config.waitsForConnectivity = false
        return URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
    }()

    private final class NoRedirects: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    static func request(_ server: URL, _ method: String, _ path: String, token: String?, body: Data?, timeout: TimeInterval) async throws -> (Data, HTTPURLResponse) {
        // Joined as text: `path` is already encoded and may hold a query.
        guard path.hasPrefix("/"), let url = URL(string: server.absoluteString + path), url.host == server.host, url.port == server.port else { throw URLError(.badURL) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        guard !(300..<400).contains(response.statusCode) else {
            throw APIError.server(status: response.statusCode, message: "The server asked for a sign-in. Its /v1 address must not be behind the PIN.")
        }
        return (data, response)
    }

    func send(_ method: String, _ path: String, _ body: Data?) async throws -> APIResponse {
        guard let server = Vault.read(.server).flatMap(URL.init(string:)), let token = Vault.read(.deviceToken) else { throw APIError.unpaired }
        let (data, response) = try await Self.request(server, method, path, token: token, body: body, timeout: timeout)
        return APIResponse(status: response.statusCode, body: data)
    }

    /// For the web screens: /api/... with their own token.
    static func ui(_ method: String, _ path: String, body: Data? = nil, timeout: TimeInterval = 90) async throws -> (Data, HTTPURLResponse) {
        guard let server = Vault.read(.server).flatMap(URL.init(string:)), let token = Vault.read(.uiToken) else { throw APIError.unpaired }
        guard path.hasPrefix("/api/") else { throw URLError(.badURL) }
        return try await request(server, method, "/v1/native" + path, token: token, body: body, timeout: timeout)
    }

    // MARK: Pairing

    private struct PairRequest: Encodable { var code, deviceName, appVersion: String }
    private struct Paired: Decodable { var deviceId, deviceToken, uiToken: String }
    private struct Problem: Decodable { var error: String }

    static func pair(_ link: PairLink, deviceName: String) async throws {
        let body = try JSONEncoder().encode(PairRequest(code: link.code, deviceName: deviceName, appVersion: Build.text))
        let (data, response) = try await request(link.server, "POST", "/v1/native/pair", token: nil, body: body, timeout: 20)
        guard response.statusCode == 200, let paired = try? JSONDecoder().decode(Paired.self, from: data) else {
            let message = (try? JSONDecoder().decode(Problem.self, from: data))?.error
            throw APIError.server(status: response.statusCode, message: message ?? (response.statusCode == 404
                ? "This server does not have the iPhone part switched on." : "The server answered \(response.statusCode)."))
        }
        Vault.clear()
        try Vault.write(.server, link.server.absoluteString)
        try Vault.write(.deviceID, paired.deviceId)
        try Vault.write(.deviceToken, paired.deviceToken)
        try Vault.write(.uiToken, paired.uiToken)
    }

    // MARK: Existing-backend fallback mode

    /// Verifies server address + existing API token against `/v1/tools/*` before saving to Keychain.
    /// Never logs the token or server address.
    @discardableResult
    static func connectFallback(_ address: FallbackAddress, token: String, date: String) async throws -> [FallbackSlot] {
        let cleaned = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw APIError.server(status: 400, message: "Paste your API token from Settings → Agent access.")
        }
        let client = FallbackClient(FallbackTransport(server: address.server, token: cleaned, timeout: 20))
        let slots: [FallbackSlot]
        do {
            slots = try await client.verifyConnection(date: date)
        } catch APIError.unpaired {
            throw APIError.server(status: 401, message: "Invalid API token. Check your token in Settings → Agent access.")
        }
        Vault.clear()
        try Vault.write(.server, address.server.absoluteString)
        try Vault.write(.apiToken, cleaned)
        return slots
    }
}

/// Bearer-authenticated transport for existing production `/v1/*` routes using the Keychain API token
/// (or an explicit candidate server/token pair during connection verification).
struct FallbackTransport: Transport {
    var server: URL?
    var token: String?
    var timeout: TimeInterval = 20

    init(server: URL? = nil, token: String? = nil, timeout: TimeInterval = 20) {
        self.server = server
        self.token = token
        self.timeout = timeout
    }

    func send(_ method: String, _ path: String, _ body: Data?) async throws -> APIResponse {
        guard let target = server ?? Vault.read(.server).flatMap(URL.init(string:)),
              let secret = token ?? Vault.read(.apiToken) else { throw APIError.unpaired }
        let (data, response) = try await Server.request(target, method, path, token: secret, body: body, timeout: timeout)
        return APIResponse(status: response.statusCode, body: data)
    }
}
