import Foundation
import Testing
@testable import BodyCore

@Suite struct GlanceTests {
    struct Case: Decodable {
        var name, date: String
        var days: [DayTotals]
        var targets: Targets
        var expected: Glance
    }

    @Test func givesTheServersAnswers() throws {
        let cases = try JSONDecoder().decode([Case].self, from: fixture("glance.json"))
        #expect(cases.count >= 10)
        for c in cases { #expect(Glance(on: c.date, days: c.days, targets: c.targets) == c.expected, "\(c.name)") }
    }

    @Test func snapshotFromTheRealServerDecodesAndAgrees() throws {
        let snapshot = try testSnapshot()
        #expect(snapshot.days.count == 14)
        let raw = try JSONSerialization.jsonObject(with: fixture("snapshot.json")) as! [String: Any]
        let glance = raw["glance"] as! [String: Any]
        let mine = try #require(snapshot.glance(on: snapshot.date))
        #expect(mine.kcalLeft == glance["kcalLeft"] as? Int)
        #expect(mine.proteinLeft == glance["proteinLeft"] as? Int)
        #expect(try ISO.decoder().decode(Snapshot.self, from: ISO.encoder().encode(snapshot)) == snapshot)
    }

    @Test func rollsOverMidnightAndTheWeekByItself() throws {
        let snapshot = try testSnapshot()
        let tomorrow = try #require(snapshot.glance(on: Day.adding(1, to: snapshot.date)))
        #expect(tomorrow.kcalLeftBeforePlanned == tomorrow.guideKcal)
        #expect(tomorrow.proteinLeft == 180)
        let start = Day.adding(7, to: Day.weekStart(snapshot.date))
        #expect(snapshot.glance(on: start)?.weekSpentKcal == 0)
        #expect(snapshot.glance(on: Day.adding(7, to: start)) == nil, "Too far ahead to say anything")
        #expect(snapshot.plannedMeals(on: Day.adding(1, to: snapshot.date)).isEmpty)
    }

    @Test func wording() {
        let targets = Targets(kcalMin: 2400, kcalMax: 2800, proteinG: 180)
        let planned = Glance(on: "2026-12-27", days: [DayTotals(date: "2026-12-27", eaten: .init(kcal: 950, proteinG: 60),
                                                              planned: .init(kcal: 610, proteinG: 45))], targets: targets)
        #expect(planned.kcalText.hasSuffix(" left") && planned.kcalText.filter(\.isNumber) == "1240")
        #expect(planned.beforePlannedText?.filter(\.isNumber) == "1850")
        #expect(planned.proteinText == "75 g protein")
        let over = Glance(on: "2026-12-27", days: [DayTotals(date: "2026-12-27", eaten: .init(kcal: 3000, proteinG: 200))], targets: targets)
        #expect(over.kcalText == "200 over")
        #expect(over.proteinText == "Protein done")
        #expect(over.beforePlannedText == nil)
    }

    @Test func staleAfterTwelveHoursOrAnotherDay() throws {
        var snapshot = try testSnapshot()
        snapshot.generatedAt = at("2026-12-29T22:00:00-06:00")
        #expect(!snapshot.isStale(at: at("2026-12-29T23:59:00-06:00"), zone: chicago))
        #expect(snapshot.isStale(at: at("2026-12-30T00:01:00-06:00"), zone: chicago))
        snapshot.generatedAt = at("2026-12-29T06:00:00-06:00")
        #expect(snapshot.isStale(at: at("2026-12-29T18:01:00-06:00"), zone: chicago))
    }
}

@Suite struct DayTests {
    @Test func arithmeticSurvivesClockChanges() {
        #expect(Day.adding(1, to: "2027-03-13") == "2027-03-14")
        #expect(Day.adding(1, to: "2027-03-14") == "2027-03-15")
        #expect(Day.adding(-1, to: "2027-01-01") == "2026-12-31")
        #expect(Day.distance(from: "2026-10-25", to: "2026-11-08") == 14)
        #expect(Day.weekStart("2026-12-29") == "2026-12-27")
        #expect(Day.weekStart("2026-12-27") == "2026-12-27")
        #expect(Day.weekStart("2027-01-02") == "2026-12-27")
    }

    @Test func midnightIsLocal() {
        let night = Day.nextMidnight(after: at("2027-03-13T23:00:00-06:00"), in: chicago)
        #expect(ISO.string(night) == "2027-03-14T06:00:00.000Z")
        // 23 hours later: the night the clocks change.
        #expect(Day.nextMidnight(after: night, in: chicago).timeIntervalSince(night) == 23 * 3600)
        #expect(Day.key(at("2026-12-30T05:59:00Z"), in: chicago) == "2026-12-29")
    }
}

@Suite struct MealTimeTests {
    let slots = [("Breakfast", "11:00"), ("Lunch", "15:00"), ("Dinner", "17:00"), ("Snacks", "19:00")].enumerated().map {
        Snapshot.Slot(id: UUID(), name: $0.element.0, defaultTime: $0.element.1, sortOrder: $0.offset)
    }

    func name(_ time: String) -> String? { MealTime.slot(at: at("2026-12-29T\(time):00-06:00"), in: slots, zone: chicago)?.name }

    @Test func windows() {
        #expect(name("08:00") == "Breakfast")
        #expect(name("12:59") == "Breakfast")
        #expect(name("13:00") == "Lunch")
        #expect(name("15:59") == "Lunch")
        #expect(name("16:00") == "Dinner")
        #expect(name("17:59") == "Dinner")
        #expect(name("18:00") == "Snacks")
        #expect(name("23:30") == "Snacks")
    }

    @Test func afterMidnightIsYesterdaysSnackAndAsks() {
        let night = MealTime.assign(at: at("2026-12-30T00:30:00-06:00"), slots: slots, zone: chicago)
        #expect(night == .init(date: "2026-12-29", slot: slots[3].id, asks: true))
        let early = MealTime.assign(at: at("2026-12-30T04:59:00-06:00"), slots: slots, zone: chicago)
        #expect(early.asks && early.date == "2026-12-29")
        let morning = MealTime.assign(at: at("2026-12-30T05:00:00-06:00"), slots: slots, zone: chicago)
        #expect(morning == .init(date: "2026-12-30", slot: slots[0].id, asks: false))
    }

    @Test func worksWithoutTimesOrSlots() {
        #expect(MealTime.slot(at: .now, in: []) == nil)
        var bare = slots
        for i in bare.indices { bare[i].defaultTime = nil }
        #expect(MealTime.slot(at: .now, in: bare)?.name == "Snacks")
    }
}

@Suite struct SmallThings {
    @Test func pairingLinks() {
        #expect(PairLink("https://app.example.com/#pair=ABCD-EFGH-JKLM")?.server.absoluteString == "https://app.example.com")
        #expect(PairLink("  Open this:\nhttps://app.example.com:8443/#pair=abcd-efgh-jklm ")?.code == "ABCD-EFGH-JKLM")
        for bad in ["", "ABCD-EFGH", "http://app.example.com/#pair=ABCDEFGH", "https://user:pw@app.example.com/#pair=ABCDEFGH",
                    "https:///#pair=ABCDEFGH", "https://app.example.com/#pair=", "http://127.0.0.1:8790/#pair=ABCDEFGH"] {
            #expect(PairLink(bad) == nil, "\(bad)")
        }
        #expect(PairLink("http://127.0.0.1:8790/#pair=ABCDEFGH", allowLocalHTTP: true) != nil)
    }

    @Test func barcodes() {
        #expect(Barcode.normalize("0012345678905") == "012345678905", "UPC-A as iOS reports it")
        #expect(Barcode.normalize("012345678905") == "012345678905")
        #expect(Barcode.normalize("4006381333931") == "4006381333931")
        #expect(Barcode.normalize("4006381333930") == nil, "Wrong check digit")
        #expect(Barcode.normalize("96385074") == "96385074")
        #expect(Barcode.normalize("https://example.com") == nil)
        #expect(Barcode.upcE("04252614") == "042100005264")
    }

    @Test func aPackageInViewCountsOnce() {
        var seen = Barcode.Suppressor()
        let start = Date(timeIntervalSince1970: 0)
        #expect(seen.isNew("a", at: start) == true)
        #expect((1...40).allSatisfy { !seen.isNew("a", at: start + Double($0) * 0.5) })
        #expect(seen.isNew("b", at: start + 20) == true)
        #expect(seen.isNew("a", at: start + 23) == true, "Gone from view for three seconds")
    }

    @Test func armedStateSaysMayWhenItIsAGuess() {
        let now = at("2026-12-29T12:00:00-06:00")
        #expect(Armed().status(at: now, inApp: true).fix == .pair)
        var a = Armed(paired: true, bluetooth: .on, armedAt: now - 3600, aliveAt: now - 3600)
        #expect(a.status(at: now, inApp: true, zone: chicago).ok)
        #expect(a.status(at: now, inApp: true, zone: chicago).detail.contains("11:00"))
        a.bluetooth = .off
        #expect(a.status(at: now, inApp: false).fix == .turnOnBluetooth)
        a.bluetooth = .denied
        #expect(a.status(at: now, inApp: false).fix == .allowBluetooth)
        a = Armed(paired: true, bluetooth: .on, armedAt: now - 30 * 3600, aliveAt: now - 25 * 3600)
        let doubt = a.status(at: now, inApp: false, zone: chicago)
        #expect(!doubt.ok && doubt.title.contains("may") && doubt.fix == .openApp)
        #expect(doubt.detail.contains("28"), "The day, when it was not today")
    }
}
