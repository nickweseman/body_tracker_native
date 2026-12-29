import Foundation

public enum Barcode {
    /// UPC-A is EAN-13 with a leading zero, which is how iOS reports it. The food databases use the 12 digits.
    /// nil when it is not a product code or its check digit is wrong (a misread).
    public static func normalize(_ raw: String) -> String? {
        let digits = raw.filter { !$0.isWhitespace && $0 != "-" }
        guard digits.allSatisfy(\.isASCII), digits.allSatisfy(\.isNumber) else { return nil }
        let code = digits.count == 13 && digits.first == "0" ? String(digits.dropFirst()) : digits
        if code.count == 8 { return checks(code) || upcE(code) != nil ? code : nil }
        return [12, 13, 14].contains(code.count) && checks(code) ? code : nil
    }

    static func checks(_ code: String) -> Bool {
        let digits = code.compactMap(\.wholeNumberValue)
        let sum = digits.dropLast().reversed().enumerated().reduce(0) { $0 + $1.element * ($1.offset % 2 == 0 ? 3 : 1) }
        return (10 - sum % 10) % 10 == digits.last
    }

    /// The 12 digits a short UPC-E code stands for.
    public static func upcE(_ code: String) -> String? {
        let d = Array(code)
        guard d.count == 8, d[0] == "0" || d[0] == "1" else { return nil }
        let middle: String = switch d[6] {
        case "0", "1", "2": "\(d[1])\(d[2])\(d[6])0000\(d[3])\(d[4])\(d[5])"
        case "3": "\(d[1])\(d[2])\(d[3])00000\(d[4])\(d[5])"
        case "4": "\(d[1])\(d[2])\(d[3])\(d[4])00000\(d[5])"
        default: "\(d[1])\(d[2])\(d[3])\(d[4])\(d[5])0000\(d[6])"
        }
        let full = "\(d[0])\(middle)\(d[7])"
        return checks(full) ? full : nil
    }

    /// The camera sees the same package many times a second. It counts again only after being out of sight.
    public struct Suppressor: Sendable {
        public var quiet: TimeInterval
        private var lastSeen: [String: Date] = [:]

        public init(quiet: TimeInterval = 2) { self.quiet = quiet }

        public mutating func isNew(_ code: String, at now: Date) -> Bool {
            defer { lastSeen[code] = now }
            return lastSeen[code].map { now.timeIntervalSince($0) > quiet } ?? true
        }
    }
}
