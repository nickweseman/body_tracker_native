import Foundation

/// The Etekcity ESN00 nutrition scale. A port of packages/shared/src/foodScale.ts in calorie_tracker, with the
/// same tests.
///
///     FE EF C0 A2 | type | length | payload | checksum = (type + length + payload) & 0xFF
public enum FoodScale {
    public static let serviceUUID = "1910", notifyUUID = "2C12", namePrefix = "Etekcity"
    static let header: [UInt8] = [0xFE, 0xEF, 0xC0, 0xA2]
    static let measurementType: UInt8 = 0xD0
    static let units: [UInt8: String] = [0: "g", 1: "lb:oz", 2: "mL", 3: "fl oz", 4: "mL milk", 5: "fl oz milk", 6: "oz"]

    public static func isName(_ name: String?) -> Bool {
        name?.hasPrefix(namePrefix) == true && !BodyScale.isName(name)
    }

    public struct Packet: Equatable, Sendable {
        public var type: UInt8
        public var payload: [UInt8]
        public var checksumOK: Bool
    }

    public struct Measurement: Codable, Equatable, Sendable {
        /// Signed tenths of the scale's own unit.
        public var raw: Int
        public var value: Double
        public var unitCode: Int
        public var unit: String
        /// nil for units with no plain conversion (lb:oz, fl oz). Negative after a tare; never clamped.
        public var grams: Double?
        public var settled: Bool
    }

    public static func packet(type: UInt8, payload: [UInt8]) -> Data {
        let sum = payload.reduce(Int(type) + payload.count) { $0 + Int($1) }
        return Data(header + [type, UInt8(payload.count)] + payload + [UInt8(sum & 0xFF)])
    }

    public static func split(_ data: Data) -> [Packet] {
        let b = [UInt8](data)
        var packets: [Packet] = []
        var i = 0
        while i + 6 <= b.count {
            guard Array(b[i..<i + 4]) == header else { i += 1; continue }
            let end = i + 6 + Int(b[i + 5])
            guard end < b.count else { break }
            let payload = Array(b[(i + 6)..<end])
            let sum = payload.reduce(Int(b[i + 4]) + payload.count) { $0 + Int($1) }
            packets.append(Packet(type: b[i + 4], payload: payload, checksumOK: UInt8(sum & 0xFF) == b[end]))
            i = end + 1
        }
        return packets
    }

    public static func grams(_ value: Double, unitCode: UInt8) -> Double? {
        func tenth(_ n: Double) -> Double { (n * 10).rounded() / 10 }
        return switch unitCode {
        case 0, 2: tenth(value)
        case 4: tenth(value * 1.03)
        case 6: tenth(value * 28.349523125)
        default: nil
        }
    }

    static func measurement(_ payload: [UInt8]) -> Measurement? {
        guard payload.count >= 5 else { return nil }
        let size = Int(payload[1]) << 8 | Int(payload[2])
        let raw = payload[0] == 1 ? -size : size
        let value = Double(raw) / 10 // Int first, so there is no negative zero
        return Measurement(raw: raw, value: value, unitCode: Int(payload[3]), unit: units[payload[3]] ?? "unit \(payload[3])",
                           grams: grams(value, unitCode: payload[3]), settled: payload[4] == 1)
    }

    /// Weights in one notification. Packets with a bad checksum are dropped.
    public static func decode(_ data: Data) -> [Measurement] {
        split(data).filter { $0.checksumOK && $0.type == measurementType }.compactMap { measurement($0.payload) }
    }
}
