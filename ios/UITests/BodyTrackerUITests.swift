import XCTest

/// The real app in the simulator against the real server code on a throwaway database (scripts/backend.mjs).
@MainActor
final class BodyTrackerUITests: XCTestCase {
    private let app = XCUIApplication()
    private let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")

    override func setUp() async throws {
        // A missing screen ends the test by throwing (see). Stopping at a failure does not end an async test: its body
        // went on during tearDown, and once hung there.
        continueAfterFailure = true
        executionTimeAllowance = name.contains("AppleHealth") ? 600 : 300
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

    private struct Missing: Error, CustomStringConvertible { let description: String }

    private func see(_ element: XCUIElement, _ seconds: TimeInterval = 30, line: UInt = #line) throws {
        guard element.waitForExistence(timeout: seconds) else { throw Missing(description: "Line \(line), not shown: \(element)") }
    }

    /// A food on Today is one button with everything about it as its label: "Test oats Test oats 80 g 304 kcal".
    private var oats: XCUIElement {
        app.webViews.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Test oats'")).firstMatch
    }

    /// Opens a screen by its address. This starts the app again, so it must not be told to reset or pair again.
    private func open(_ screen: String) {
        app.launchEnvironment = [:]
        app.open(URL(string: "bodytracker://\(screen)")!)
    }

    /// Its label gets longer while it works.
    private var syncNow: XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sync now'")).firstMatch }

    /// Drags slowly until the element is near the top, so that what appears below it is on the screen too: a list
    /// only has the rows that can be seen.
    private func bringUp(_ element: XCUIElement, line: UInt = #line) throws {
        let target = app.frame.height * 0.27
        for _ in 0..<15 {
            let away = element.exists ? element.frame.midY - target : 300
            if abs(away) < 60 { return }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: away > 0 ? 0.8 : 0.4))
            let to = from.withOffset(CGVector(dx: 0, dy: -min(max(away, -300), 300)))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.2)
        }
        // At the end of a list it cannot go higher.
        guard element.exists, element.isHittable else { throw Missing(description: "Line \(line), cannot scroll to: \(element)") }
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
        throw Missing(description: "Never happened: \(what)")
    }

    // MARK: Tests

    func testPairingWithALink() async throws {
        try await start(paired: false)
        let field = app.descendants(matching: .any)["pairing-link"].firstMatch
        try see(field)
        shot("01-pairing")
        field.tap()
        field.typeText(try await control("pair"))
        app.buttons["Connect"].tap()
        try see(oats, 60)
        shot("02-today")
    }

    func testAWrongLinkSaysSo() async throws {
        try await start(paired: false)
        let field = app.descendants(matching: .any)["pairing-link"].firstMatch
        try see(field)
        field.tap()
        field.typeText("http://127.0.0.1:8790/#pair=AAAA-BBBB-CCCC")
        app.buttons["Connect"].tap()
        try see(text("wrong or has expired"))
        shot("03-wrong-link")
    }

    func testAWeighInIsLoggedOnce() async throws {
        try await start(["BT_OPEN": "weigh", "BT_SCALE": "1"])
        try see(text("171.2 lb"))
        try see(text("Logged"))
        shot("10-weigh-in")
        try await until("the weigh-in on the server") { try await control("weights").components(separatedBy: "77.65").count == 2 }
    }

    func testOfflineLogsWaitAndArriveOnce() async throws {
        try await start()
        try see(oats, 60)
        try await control("down")
        open("weigh")
        let field = app.textFields["typed-weight"]
        try see(field)
        field.tap()
        field.typeText("169.4")
        app.buttons["Log"].tap()
        try see(text("169.4 lb logged"))
        app.buttons["Close"].firstMatch.tap()
        open("phone")
        try see(text("Waiting"))
        try see(text("did not answer"))
        shot("20-offline-waiting")
        try await control("up")
        syncNow.tap()
        try see(text("Everything is sent"))
        shot("21-sent")
        try await until("one weigh-in on the server") {
            let all = try await control("weights")
            return all.components(separatedBy: "76.8").count == 2
        }
    }

    func testTheWebScreensLogFood() async throws {
        try await start()
        try see(oats, 60)
        open("today")
        try see(oats, 60)
        shot("30-today")
        open("scan")
        // No camera here: the page must offer typing instead of doing nothing.
        try await Task.sleep(for: .seconds(2))
        shot("31-scan-without-camera")
    }

    func testEveryNativeScreenOpens() async throws {
        try await start()
        try see(oats, 60)
        for (screen, title) in [("phone", "This iPhone"), ("held", "Held weigh-ins"), ("health", "Apple Health"), ("measure", "Waist and calipers"), ("backup", "Backup"), ("diagnostics", "Diagnostics")] {
            open(screen)
            try see(app.navigationBars[title])
            try await Task.sleep(for: .seconds(1))
            shot("40-\(screen)")
            app.buttons["Close"].firstMatch.tap()
        }
    }

    /// Permission, the self-test, then a day in Health against the same day on the server.
    func testAppleHealthRoundTrip() async throws {
        try await start(["BT_OPEN": "health"])
        try see(app.navigationBars["Apple Health"])
        try await allowHealth("Allow writing")
        try await allowHealth("Allow reading")
        shot("50-health-asked")
        let write = app.switches["Write to Apple Health"]
        for _ in 0..<4 where !write.isHittable { app.swipeUp() }
        write.switches.firstMatch.exists ? write.switches.firstMatch.tap() : write.tap()
        try see(app.buttons["Turn on writing"])
        app.buttons["Turn on writing"].tap()
        let compare = app.buttons["Compare this day"]
        try bringUp(syncNow)
        // Changes made elsewhere (web, AI) reach Health the next time the app runs. 380 kcal per 100 g.
        let before = try await compared(compare)
        try await control("log") // 10 g
        try await compared(compare, kcal: before + 38)
        shot("51-health-compared")
        try await control("edit") // now 20 g
        try await compared(compare, kcal: before + 76)
        try await control("remove")
        try await compared(compare, kcal: before)
        app.buttons["Close"].firstMatch.tap()
        open("diagnostics")
        let test = app.buttons["Test Apple Health"]
        try see(app.navigationBars["Diagnostics"])
        try bringUp(test)
        test.tap()
        try see(text("food correlation"))
        shot("52-health-self-test")
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'FAIL'")).firstMatch.exists)
    }

    /// Syncs until every kind matches the server, with these calories if given; answers with the calories in Health.
    @discardableResult private func compared(_ button: XCUIElement, kcal wanted: Double? = nil) async throws -> Double {
        var kcal = -1.0
        let rows = app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "(energy|protein|fat|carbs|fiber) matches.*"))
        try await until("Health and the server agree\(wanted.map { " on \($0) kcal" } ?? "")", seconds: 40) {
            syncNow.tap()
            try await Task.sleep(for: .seconds(2))
            button.tap()
            try await Task.sleep(for: .seconds(1))
            guard rows.count >= 5, let label = rows.allElementsBoundByIndex.map(\.label).first(where: { $0.hasPrefix("energy") }) else { return false }
            let digits = label.components(separatedBy: "here, ").last?.filter { $0.isNumber || $0 == "." } ?? ""
            kcal = Double(digits) ?? 0
            return wanted.map { abs(kcal - $0) <= 1 } ?? (kcal > 0)
        }
        return kcal
    }

    /// Taps the question and turns everything on. On a Mac that had just started, the list of iOS did not come within 20 seconds.
    private func allowHealth(_ question: String) async throws {
        let button = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", question)).firstMatch
        let all = app.descendants(matching: .any).matching(NSPredicate(format: "label IN {'Turn On All', 'Turn All On'}")).firstMatch
        for _ in 0..<4 {
            if button.exists, button.isHittable { button.tap() }
            if all.waitForExistence(timeout: 30) { break }
        }
        try see(all, 1)
        shot("5x-health-question")
        all.tap()
        let allow = app.buttons["Allow"].firstMatch
        try await until("Allow can be tapped", seconds: 10) { allow.exists && allow.isEnabled }
        allow.tap()
        try await until("the list of iOS closes", seconds: 20) { !all.exists }
    }
}
