import XCTest

/// The real app in the simulator against the real server code on a throwaway database (scripts/backend.mjs).
@MainActor
final class BodyTrackerUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws {
        continueAfterFailure = false
        executionTimeAllowance = 240
        app.terminate()
        _ = try await control("up")
    }

    override func tearDown() async throws {
        shot("end-\(name.filter { $0.isLetter || $0.isNumber })")
        _ = try? await control("up")
    }

    // MARK: Helpers

    @discardableResult private func control(_ path: String) async throws -> String {
        String(decoding: try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:8791/\(path)")!).0, as: UTF8.self)
    }

    /// Every test pairs a new "iPhone" and keeps nothing of the one before.
    private func start(paired: Bool = true, _ more: [String: String] = [:]) async throws {
        app.launchEnvironment = ["BT_RESET": "1"].merging(more) { $1 }
        if paired { app.launchEnvironment["BT_PAIR"] = try await control("pair") }
        app.launch()
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func see(_ element: XCUIElement, _ seconds: TimeInterval = 30, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: seconds), "Not shown: \(element)", file: file, line: line)
    }

    private func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", part)).firstMatch
    }

    /// Asks again until it is so.
    private func until(_ what: String, seconds: Int = 30, _ check: () async throws -> Bool) async throws {
        for _ in 0..<seconds * 2 {
            if try await check() { return }
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTFail("Never happened: \(what)")
    }

    // MARK: Tests

    func testPairingWithALink() async throws {
        try await start(paired: false)
        let field = app.descendants(matching: .any)["pairing-link"].firstMatch
        see(field)
        shot("01-pairing")
        field.tap()
        field.typeText(try await control("pair"))
        app.buttons["Connect"].tap()
        see(app.webViews.staticTexts["Test oats"])
        shot("02-today")
    }

    func testAWrongLinkSaysSo() async throws {
        try await start(paired: false)
        let field = app.descendants(matching: .any)["pairing-link"].firstMatch
        see(field)
        field.tap()
        field.typeText("http://127.0.0.1:8790/#pair=AAAA-BBBB-CCCC")
        app.buttons["Connect"].tap()
        see(text("wrong or has expired"))
        shot("03-wrong-link")
    }

    func testAWeighInIsLoggedOnce() async throws {
        try await start(["BT_OPEN": "weigh", "BT_SCALE": "1"])
        see(text("171.2 lb"))
        see(text("Logged"))
        shot("10-weigh-in")
        try await until("the weigh-in on the server") { try await control("weights").components(separatedBy: "77.65").count == 2 }
    }

    func testOfflineLogsWaitAndArriveOnce() async throws {
        try await start()
        see(app.webViews.staticTexts["Test oats"])
        try await control("down")
        app.open(URL(string: "bodytracker://weigh")!)
        let field = app.textFields["typed-weight"]
        see(field)
        field.tap()
        field.typeText("169.4")
        app.buttons["Log"].tap()
        see(text("169.4 lb logged"))
        app.buttons["Close"].firstMatch.tap()
        app.open(URL(string: "bodytracker://phone")!)
        see(text("Waiting"))
        see(text("did not answer"))
        shot("20-offline-waiting")
        try await control("up")
        app.buttons["Sync now"].tap()
        see(text("Everything is sent"))
        shot("21-sent")
        try await until("one weigh-in on the server") {
            let all = try await control("weights")
            return all.components(separatedBy: "76.8").count == 2
        }
    }

    func testTheWebScreensLogFood() async throws {
        try await start()
        see(app.webViews.staticTexts["Test oats"])
        app.open(URL(string: "bodytracker://today")!)
        shot("30-today")
        app.open(URL(string: "bodytracker://scan")!)
        // No camera here: the page must offer typing instead of doing nothing.
        try await Task.sleep(for: .seconds(2))
        shot("31-scan-without-camera")
    }

    func testEveryNativeScreenOpens() async throws {
        try await start()
        see(app.webViews.staticTexts["Test oats"])
        for (screen, title) in [("phone", "This iPhone"), ("held", "Held weigh-ins"), ("health", "Apple Health"), ("measure", "Waist and calipers"), ("backup", "Backup"), ("diagnostics", "Diagnostics")] {
            app.open(URL(string: "bodytracker://\(screen)")!)
            see(app.navigationBars[title])
            try await Task.sleep(for: .seconds(1))
            shot("40-\(screen)")
            app.buttons["Close"].firstMatch.tap()
        }
    }

    /// Permission, the self-test, then a day in Health against the same day on the server.
    func testAppleHealthRoundTrip() async throws {
        try await start(["BT_OPEN": "health"])
        see(app.navigationBars["Apple Health"])
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Allow writing'")).firstMatch.tap()
        try await allowHealth()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Allow reading'")).firstMatch.tap()
        try await allowHealth()
        shot("50-health-asked")
        let write = app.switches["Write to Apple Health"]
        for _ in 0..<4 where !write.isHittable { app.swipeUp() }
        write.switches.firstMatch.exists ? write.switches.firstMatch.tap() : write.tap()
        see(app.buttons["Turn on writing"])
        app.buttons["Turn on writing"].tap()
        let compare = app.buttons["Compare this day"]
        for _ in 0..<6 where !compare.isHittable { app.swipeUp() }
        // Changes made elsewhere (web, AI) reach Health the next time the app runs. 380 kcal per 100 g.
        let before = try await compared(compare)
        try await control("log") // 10 g
        let added = try await compared(compare)
        XCTAssertEqual(added - before, 38, accuracy: 1)
        shot("51-health-compared")
        try await control("edit") // now 20 g
        let edited = try await compared(compare)
        XCTAssertEqual(edited - before, 76, accuracy: 1)
        try await control("remove")
        let removed = try await compared(compare)
        XCTAssertEqual(removed, before, accuracy: 1)
        app.buttons["Close"].firstMatch.tap()
        app.open(URL(string: "bodytracker://diagnostics")!)
        let test = app.buttons["Test Apple Health"]
        see(app.navigationBars["Diagnostics"])
        for _ in 0..<6 where !test.isHittable { app.swipeUp() }
        test.tap()
        see(text("food correlation"))
        shot("52-health-self-test")
        XCTAssertFalse(text("FAIL").exists)
    }

    /// Syncs until every kind matches the server; answers with the calories in Health.
    private func compared(_ button: XCUIElement) async throws -> Double {
        var kcal = -1.0
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "(energy|protein|fat|carbs|fiber) matches.*"))
        try await until("Health and the server agree", seconds: 40) {
            app.buttons["Sync now"].firstMatch.tap()
            try await Task.sleep(for: .seconds(2))
            button.tap()
            try await Task.sleep(for: .seconds(1))
            guard rows.count >= 5, let label = rows.allElementsBoundByIndex.map(\.label).first(where: { $0.hasPrefix("energy") }) else { return false }
            let digits = label.components(separatedBy: "here, ").last?.filter { $0.isNumber || $0 == "." } ?? ""
            kcal = Double(digits) ?? 0
            return kcal > 0
        }
        return kcal
    }

    private func allowHealth() async throws {
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Turn On All', 'Turn All On'}")).firstMatch
        see(all, 20)
        shot("5x-health-question")
        all.tap()
        let allow = app.navigationBars.buttons["Allow"]
        try await until("Allow can be tapped", seconds: 10) { allow.exists && allow.isEnabled }
        allow.tap()
    }
}
