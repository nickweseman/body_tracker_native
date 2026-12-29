import Foundation

/// The Etekcity ESF-551 body scale. Frame layout from etekcity_esf551_ble (MIT, Copyright (c) 2024 Ron Ben
/// Yosef), the library the PC listener uses. Offsets are UNVERIFIED on this phone until frames are recorded
/// from the real scale (Diagnostics keeps them).
public enum BodyScale {
    public static let notifyUUID = "FFF1"
    public static let companyID: UInt16 = 1744
    /// Advertised names look like "Etekcity Fitness Scale" (letter case varies).
    public static func isName(_ name: String?) -> Bool {
        guard let name = name?.lowercased() else { return false }
        return name.hasPrefix("etekcity") && name.contains("fitness")
    }

    public struct Frame: Equatable, Sendable {
        public var grams: Int
        /// The last frame of a weigh-in, after the display stops moving.
        public var isFinal: Bool
        /// Only with bare feet. Passed on for the backend's existing storage, never shown.
        public var impedance: Int?
    }

    public static func decode(_ data: Data) -> Frame? {
        let b = [UInt8](data)
        guard b.count == 22, b[0] == 0xA5, b[1] == 0x02, b[3] == 0x10, b[4] == 0x00,
              b[6] == 0x01, b[7] == 0x61, b[8] == 0xA1, b[9] == 0x00 else { return nil }
        let grams = Int(b[10]) | Int(b[11]) << 8 | Int(b[12]) << 16
        let ohms = Int(b[13]) | Int(b[14]) << 8
        return Frame(grams: grams, isFinal: b[19] == 1, impedance: b[20] == 1 && ohms > 0 ? ohms : nil)
    }

    /// Manufacturer data, with the company ID as iOS gives it (first two bytes, little-endian).
    /// Models 1 and 2 are the ESF-551.
    public static func isAdvertisement(_ manufacturer: Data?) -> Bool {
        guard let b = manufacturer.map([UInt8].init), b.count >= 11,
              UInt16(b[0]) | UInt16(b[1]) << 8 == companyID else { return false }
        let model = Int(b[9]) << 8 | Int(b[10])
        return model == 1 || model == 2
    }

    public enum Output: Equatable, Sendable {
        case settling(grams: Int)
        case reading(grams: Int, impedance: Int?)
        /// The scale repeats its last frame until it sleeps.
        case repeated
    }

    /// One connection's frames. The same final weight counts once until the display moves again.
    public struct Session: Sendable {
        /// The scale goes quiet long before this. Whatever comes later is another weigh-in, also at the same weight.
        static let gap: TimeInterval = 180
        private var last: Frame?
        private var lastAt = Date.distantPast
        public init() {}

        public mutating func feed(_ data: Data, at now: Date = .now) -> Output? {
            guard let frame = BodyScale.decode(data) else { return nil }
            if now.timeIntervalSince(lastAt) > Self.gap { last = nil }
            lastAt = now
            guard frame.isFinal else {
                last = nil
                return .settling(grams: frame.grams)
            }
            // Under 20 kg nobody is standing on it.
            guard frame.grams >= 20_000, frame.grams <= 400_000 else { return nil }
            defer { last = frame }
            return last?.grams == frame.grams ? .repeated : .reading(grams: frame.grams, impedance: frame.impedance)
        }
    }
}
