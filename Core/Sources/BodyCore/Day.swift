import Foundation

/// Calendar days as "2026-12-29", the same keys the server uses. Arithmetic is done in UTC so that
/// clock changes cannot move a day.
public enum Day {
    private static func calendar(_ zone: TimeZone) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        return calendar
    }

    private static let utc = TimeZone(secondsFromGMT: 0)!

    public static func key(_ date: Date, in zone: TimeZone = .current) -> String {
        let c = calendar(zone).dateComponents([.year, .month, .day], from: date)
        func pad(_ n: Int, _ width: Int) -> String {
            let text = String(n)
            return String(repeating: "0", count: max(0, width - text.count)) + text
        }
        return "\(pad(c.year!, 4))-\(pad(c.month!, 2))-\(pad(c.day!, 2))"
    }

    /// A local time on that day. nil when the key is not a date.
    public static func date(_ key: String, hour: Int = 0, minute: Int = 0, in zone: TimeZone = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3, (1...12).contains(parts[1]), (1...31).contains(parts[2]) else { return nil }
        let day = DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: hour, minute: minute)
        return calendar(zone).date(from: day)
    }

    public static func adding(_ days: Int, to key: String) -> String {
        guard let start = date(key, hour: 12, in: utc) else { return key }
        return self.key(start.addingTimeInterval(Double(days) * 86_400), in: utc)
    }

    /// Whole days from one to the other.
    public static func distance(from: String, to: String) -> Int {
        guard let a = date(from, in: utc), let b = date(to, in: utc) else { return 0 }
        return Int((b.timeIntervalSince(a) / 86_400).rounded())
    }

    /// The Sunday that starts this day's week.
    public static func weekStart(_ key: String) -> String {
        guard let noon = date(key, hour: 12, in: utc) else { return key }
        return adding(1 - calendar(utc).component(.weekday, from: noon), to: key)
    }

    public static func hour(_ date: Date, in zone: TimeZone = .current) -> Int {
        calendar(zone).component(.hour, from: date)
    }

    static func minutes(_ date: Date, in zone: TimeZone) -> Int {
        let c = calendar(zone).dateComponents([.hour, .minute], from: date)
        return c.hour! * 60 + c.minute!
    }

    /// The next local midnight after a moment.
    public static func nextMidnight(after date: Date, in zone: TimeZone = .current) -> Date {
        self.date(adding(1, to: key(date, in: zone)), in: zone) ?? date.addingTimeInterval(86_400)
    }
}

/// Dates as the server writes and reads them.
public enum ISO {
    /// Whole milliseconds, so that a date is equal to itself after a trip through text.
    public static func whole(_ date: Date) -> Date {
        Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000)
    }

    public static func string(_ date: Date) -> String {
        // The formatter cuts off instead of rounding: .25 stored as .2499999 would come out as .249.
        whole(date).addingTimeInterval(0.0003).formatted(Date.ISO8601FormatStyle(includingFractionalSeconds: true))
    }

    public static func date(_ text: String) -> Date? {
        ((try? Date(text, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
            ?? (try? Date(text, strategy: .iso8601))).map(whole)
    }

    public static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            var box = encoder.singleValueContainer()
            try box.encode(string(date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    public static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let box = try decoder.singleValueContainer()
            let text = try box.decode(String.self)
            guard let date = date(text) else {
                throw DecodingError.dataCorruptedError(in: box, debugDescription: "Not a date: \(text)")
            }
            return date
        }
        return decoder
    }
}

/// Rounds halves up, as the server's JavaScript does, so both print the same number.
func roundHalfUp(_ n: Double) -> Int { Int((n + 0.5).rounded(.down)) }
