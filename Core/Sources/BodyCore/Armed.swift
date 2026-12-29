import Foundation

/// Whether a weigh-in would be caught with the app closed. iOS never tells an app that it was force-quit, so
/// this is worked out from what was last known, and says "may" where it is a guess.
public struct Armed: Codable, Equatable, Sendable {
    public enum Bluetooth: String, Codable, Sendable { case on, off, denied, unknown }

    public var paired = false
    public var bluetooth = Bluetooth.unknown
    /// When the waiting connection was last asked for.
    public var armedAt: Date?
    /// When the app last ran, for any reason.
    public var aliveAt: Date?

    public init(paired: Bool = false, bluetooth: Bluetooth = .unknown, armedAt: Date? = nil, aliveAt: Date? = nil) {
        self.paired = paired
        self.bluetooth = bluetooth
        self.armedAt = armedAt
        self.aliveAt = aliveAt
    }

    public enum Fix: String, Codable, Sendable { case pair, turnOnBluetooth, allowBluetooth, openApp }

    public struct Status: Equatable, Sendable {
        public var ok: Bool
        public var title: String
        public var detail: String
        public var fix: Fix?
    }

    /// A day without a sign of life is long enough to doubt it.
    public static let doubtAfter: TimeInterval = 24 * 3600

    /// `inApp`: asked by the running app, which knows its own Bluetooth state for certain.
    public func status(at now: Date, inApp: Bool, zone: TimeZone = .current) -> Status {
        func clock(_ date: Date) -> String {
            var time = Date.FormatStyle(date: .omitted, time: .shortened)
            time.timeZone = zone
            var day = Date.FormatStyle().month(.abbreviated).day()
            day.timeZone = zone
            let text = date.formatted(time)
            return Day.key(date, in: zone) == Day.key(now, in: zone) ? text : "\(date.formatted(day)), \(text)"
        }
        guard paired else {
            return Status(ok: false, title: "Body scale not set up", detail: "Step on the scale with the app open to connect it.", fix: .pair)
        }
        switch bluetooth {
        case .denied:
            return Status(ok: false, title: "Capture is off", detail: "Bluetooth is not allowed for this app.", fix: .allowBluetooth)
        case .off:
            return Status(ok: false, title: "Capture is off", detail: "Bluetooth is off.", fix: .turnOnBluetooth)
        case .on, .unknown: break
        }
        guard let armedAt else {
            return Status(ok: false, title: "Capture may be off", detail: "Open the app to arm it.", fix: .openApp)
        }
        if inApp || now.timeIntervalSince(aliveAt ?? armedAt) < Self.doubtAfter {
            return Status(ok: true, title: "Armed", detail: "Waiting for the scale since \(clock(armedAt)).", fix: nil)
        }
        return Status(ok: false, title: "Capture may be off", detail: "Last armed \(clock(armedAt)). Open the app to re-arm.", fix: .openApp)
    }
}

/// Short names for where a weigh-in came from.
public enum CaptureSource {
    public static func text(_ source: String) -> String {
        switch source {
        case "phone": "iPhone"
        case "pc": "PC"
        case "watch": "Watch"
        case "vesync": "VeSync"
        case "health": "Apple Health"
        case "widget", "intent": "Shortcut"
        default: "Typed in"
        }
    }
}
