import Foundation
import Testing
@testable import BodyCore

/// Made-up frames in the documented layout; no recording, address or serial number of a real scale.
func bodyFrame(grams: Int, final: Bool, ohms: Int = 0, barefoot: Bool = false, sequence: UInt8 = 0, unit: UInt8 = 1) -> Data {
    var b = [UInt8](repeating: 0, count: 22)
    b[0...9] = [0xA5, 0x02, sequence, 0x10, 0x00, 0x5A, 0x01, 0x61, 0xA1, 0x00]
    b[10] = UInt8(grams & 0xFF); b[11] = UInt8(grams >> 8 & 0xFF); b[12] = UInt8(grams >> 16 & 0xFF)
    b[13] = UInt8(ohms & 0xFF); b[14] = UInt8(ohms >> 8 & 0xFF)
    b[19] = final ? 1 : 0; b[20] = barefoot ? 1 : 0; b[21] = unit
    return Data(b)
}

@Suite struct BodyScaleTests {
    @Test func decodesWeightAndIgnoresOtherFrames() {
        #expect(BodyScale.decode(bodyFrame(grams: 78_150, final: false)) == .init(grams: 78_150, isFinal: false, impedance: nil))
        #expect(BodyScale.decode(bodyFrame(grams: 78_150, final: true, ohms: 512, barefoot: true))?.impedance == 512)
        #expect(BodyScale.decode(bodyFrame(grams: 78_150, final: true, ohms: 512))?.impedance == nil, "Socks")
        #expect(BodyScale.decode(bodyFrame(grams: 78_150, final: true, barefoot: true))?.impedance == nil)
        #expect(BodyScale.decode(bodyFrame(grams: 78_150, final: true).dropLast()) == nil)
        #expect(BodyScale.decode(Data([UInt8](repeating: 0, count: 22))) == nil)
        #expect(BodyScale.decode(Data()) == nil)
        // A slice of a longer buffer does not start at index 0.
        #expect(BodyScale.decode((Data([9, 9]) + bodyFrame(grams: 70_000, final: true)).dropFirst(2))?.grams == 70_000)
    }

    @Test func oneWeighInCountsOnce() {
        var session = BodyScale.Session()
        #expect(session.feed(bodyFrame(grams: 40_000, final: false)) == .settling(grams: 40_000))
        #expect(session.feed(bodyFrame(grams: 78_100, final: false)) == .settling(grams: 78_100))
        #expect(session.feed(bodyFrame(grams: 78_150, final: true, ohms: 500, barefoot: true)) == .reading(grams: 78_150, impedance: 500))
        for _ in 0..<5 { #expect(session.feed(bodyFrame(grams: 78_150, final: true)) == .repeated) }
        #expect(session.feed(bodyFrame(grams: 0, final: false)) == .settling(grams: 0))
        #expect(session.feed(bodyFrame(grams: 78_150, final: true)) == .reading(grams: 78_150, impedance: nil), "Stepped on again")
        #expect(session.feed(Data([1, 2, 3])) == nil)
    }

    @Test func aLateConnectionStillCatchesTheLastFrame() {
        var session = BodyScale.Session()
        #expect(session.feed(bodyFrame(grams: 78_150, final: true)) == .reading(grams: 78_150, impedance: nil))
    }

    @Test func nobodyOnTheScaleIsNoReading() {
        var session = BodyScale.Session()
        #expect(session.feed(bodyFrame(grams: 0, final: true)) == nil)
        #expect(session.feed(bodyFrame(grams: 5_000, final: true)) == nil, "A bag")
    }

    @Test func tellsTheTwoScalesApart() {
        #expect(BodyScale.isName("Etekcity Fitness Scale"))
        #expect(BodyScale.isName("ETEKCITY FITNESS SCALE"))
        #expect(!BodyScale.isName("Etekcity Nutrition Scale"))
        #expect(FoodScale.isName("Etekcity Nutrition Scale"))
        #expect(!FoodScale.isName("Etekcity Fitness Scale"))
        #expect(!BodyScale.isName(nil))
        let ad = { (company: [UInt8], model: UInt8) in Data(company + [1] + [UInt8](repeating: 0, count: 6) + [0, model]) }
        #expect(BodyScale.isAdvertisement(ad([0xD0, 0x06], 1)))
        #expect(BodyScale.isAdvertisement(ad([0xD0, 0x06], 2)))
        #expect(!BodyScale.isAdvertisement(ad([0xD0, 0x06], 12)))
        #expect(!BodyScale.isAdvertisement(ad([0x4C, 0x00], 1)))
        #expect(!BodyScale.isAdvertisement(Data([0xD0, 0x06])))
        #expect(!BodyScale.isAdvertisement(nil))
    }
}

/// The tests of foodScale.test.ts in calorie_tracker, plus the kitchen cases.
@Suite struct FoodScaleTests {
    func payload(_ tenths: Int, unit: UInt8 = 0, settled: Bool = true) -> [UInt8] {
        [tenths < 0 ? 1 : 0, UInt8(abs(tenths) >> 8), UInt8(abs(tenths) & 0xFF), unit, settled ? 1 : 0]
    }

    func packet(_ tenths: Int, unit: UInt8 = 0, settled: Bool = true) -> Data {
        FoodScale.packet(type: 0xD0, payload: payload(tenths, unit: unit, settled: settled))
    }

    @Test func splitsJoinedPackets() {
        let packets = FoodScale.split(Data([0x00, 0xFF]) + packet(1425) + FoodScale.packet(type: 0xD3, payload: [1]))
        #expect(packets.map(\.type) == [0xD0, 0xD3])
        #expect(packets.map(\.checksumOK) == [true, true])
    }

    @Test func dropsBadChecksumsAndCutOffPackets() {
        var bad = packet(500)
        bad[bad.count - 1] &+= 1
        #expect(FoodScale.split(bad).map(\.checksumOK) == [false])
        #expect(FoodScale.decode(bad).isEmpty)
        #expect(FoodScale.split(packet(500).dropLast()).isEmpty)
        #expect(FoodScale.decode(bad + packet(700)).map(\.raw) == [700])
    }

    @Test func readsGramsSettlingNegativeAndZero() {
        #expect(FoodScale.decode(packet(1425)) == [.init(raw: 1425, value: 142.5, unitCode: 0, unit: "g", grams: 142.5, settled: true)])
        #expect(FoodScale.decode(packet(-123, settled: false)) == [.init(raw: -123, value: -12.3, unitCode: 0, unit: "g", grams: -12.3, settled: false)])
        let zero = FoodScale.measurement([1, 0, 0, 0, 1])
        #expect(zero?.value.sign == .plus && zero?.grams?.sign == .plus)
        #expect(FoodScale.measurement([0, 0, 1, 0]) == nil)
    }

    @Test func convertsUnits() {
        #expect(FoodScale.grams(250, unitCode: 0) == 250)
        #expect(FoodScale.grams(250, unitCode: 2) == 250)
        #expect(FoodScale.grams(100, unitCode: 4) == 103)
        #expect(FoodScale.grams(4, unitCode: 6) == 113.4)
        for unit: UInt8 in [1, 3, 5, 99] { #expect(FoodScale.grams(12, unitCode: unit) == nil) }
    }

    @Test func aSliceOfALargerBuffer() {
        let data = (Data([0xAA, 0xAA, 0xAA, 0xAA]) + packet(3180)).dropFirst(4)
        #expect(FoodScale.decode(data).map(\.grams) == [318])
    }

    @Test func otherPacketsAreNotWeights() {
        #expect(FoodScale.decode(FoodScale.packet(type: 0xD5, payload: [0])).isEmpty)
    }

    @Test func liftingTheContainerOffShowsBelowZero() {
        // Tared with a 412.0 g bowl, then the bowl taken off, then food put in it.
        let stream = packet(0) + packet(-4120, settled: false) + packet(-4120) + packet(655)
        #expect(FoodScale.decode(stream).map(\.grams) == [0, -412, -412, 65.5])
    }
}
