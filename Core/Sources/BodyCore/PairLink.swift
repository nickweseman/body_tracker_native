import Foundation

/// What Settings in the web app gives out: "https://<server>/#pair=ABCD-EFGH-JKLM".
public struct PairLink: Equatable, Sendable {
    public var server: URL
    public var code: String

    /// `allowLocalHTTP` is for the test server in the simulator only.
    public init?(_ text: String, allowLocalHTTP: Bool = false) {
        guard let found = text.split(whereSeparator: \.isWhitespace).first(where: { $0.contains("#pair=") }),
              let parts = URLComponents(string: String(found)), let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil,
              let fragment = parts.fragment, fragment.hasPrefix("pair=") else { return nil }
        let isLocal = host == "127.0.0.1" || host == "localhost"
        guard parts.scheme == "https" || (parts.scheme == "http" && isLocal && allowLocalHTTP) else { return nil }
        let code = fragment.dropFirst(5).uppercased().filter { $0.isLetter || $0.isNumber || $0 == "-" }
        guard code.filter({ $0 != "-" }).count >= 6 else { return nil }
        var origin = URLComponents()
        origin.scheme = parts.scheme
        origin.host = host
        origin.port = parts.port
        guard let server = origin.url else { return nil }
        self.server = server
        self.code = code
    }
}
