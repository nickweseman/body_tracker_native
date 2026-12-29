import BodyCore
import HealthKit
import SwiftUI
import WidgetKit
import XCTest
@testable import BodyTracker

/// Inside the app in the simulator, with invented data and no server.
@MainActor
final class BodyTrackerTests: XCTestCase {
    /// Every test starts from nothing; one must not see what another left.
    override func setUp() async throws {
        Vault.clear()
        for file in try FileManager.default.contentsOfDirectory(at: AppGroup.folder, includingPropertiesForKeys: nil) { try FileManager.default.removeItem(at: file) }
        try FileManager.default.createDirectory(at: AppGroup.folder.appendingPathComponent("photos"), withIntermediateDirectories: true)
        _ = try Hub.outbox()
    }

    func testTheAppGroupIsFoundAndShared() {
        XCTAssertEqual(AppGroup.id, AppGroup.base)
    }

    func testReadsWhatASigningToolGranted() throws {
        let plist: [String: Any] = ["TeamIdentifier": ["TEAM123456"], "ExpirationDate": Date(timeIntervalSince1970: 1_800_000_000),
                                    "Entitlements": ["com.apple.security.application-groups": ["group.x"], "get-task-allow": true]]
        let xml = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        let profile = try XCTUnwrap(Signing.read(Data([0x30, 0x82, 0x01]) + xml + Data([0, 1, 2])))
        XCTAssertEqual(profile.team, "TEAM123456")
        XCTAssertEqual(profile.entitlements["com.apple.security.application-groups"] as? [String], ["group.x"])
        XCTAssertNil(profile.entitlements["com.apple.developer.healthkit"])
        XCTAssertNil(Signing.read(Data([1, 2, 3])))
    }

    func testTheKeychainKeepsAndForgets() throws {
        XCTAssertFalse(Vault.isPaired)
        try Vault.write(.server, "https://example.invalid")
        try Vault.write(.deviceToken, "one")
        try Vault.write(.deviceToken, "two")
        XCTAssertEqual(Vault.read(.deviceToken), "two")
        XCTAssertTrue(Vault.isPaired)
        Vault.clear()
        XCTAssertNil(Vault.read(.deviceToken))
    }

    func testIntentsSaveWithoutAServer() async throws {
        let snapshot = DemoData.snapshot(at: .now)
        try Hub.snapshots.save(snapshot)
        let before = try XCTUnwrap(Hub.shown()?.glance(on: Hub.today))
        _ = try await LogFoodIntent(FoodEntity(snapshot.usuals.foods[0])).perform()
        _ = try await EatPlannedIntent(snapshot.planned[0]).perform()
        XCTAssertEqual(try Hub.outbox().count(.waiting), 2)
        let after = try XCTUnwrap(Hub.shown()?.glance(on: Hub.today))
        XCTAssertEqual(after.kcalLeft, before.kcalLeft - 304, "The planned meal was counted already")
        XCTAssertFalse(after.hasPlanned)
        _ = try await UndoIntent().perform()
        XCTAssertEqual(try Hub.outbox().count(.waiting), 1)
    }

    func testAnOldWidgetDoesNotRepeatAnotherMeal() async throws {
        let snapshot = DemoData.snapshot(at: .now)
        try Hub.snapshots.save(snapshot)
        do {
            _ = try await RepeatMealIntent(snapshot.yesterday[0]).perform()
            XCTFail("Logged a meal other than the one shown")
        } catch is IntentError {}
        XCTAssertEqual(try Hub.outbox().count(.waiting), 0)
        _ = try await RepeatMealIntent(try XCTUnwrap(snapshot.lastMeal)).perform()
        XCTAssertEqual(try Hub.outbox().count(.waiting), 1)
    }

    func testSharedPhotosAreSmallUprightAndTakenOnce() throws {
        let size = CGSize(width: 3000, height: 2000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { UIColor.orange.setFill(); $0.fill(CGRect(origin: .zero, size: size)) }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("test.jpg")
        try XCTUnwrap(image.jpegData(compressionQuality: 0.9)).write(to: file)
        try ShareQueue.add(XCTUnwrap(Photo.small(file)))
        XCTAssertEqual(ShareQueue.count, 1)
        let small = try XCTUnwrap(ShareQueue.take().flatMap { UIImage(data: $0) })
        XCTAssertEqual(small.size.width * small.scale, 1600)
        XCTAssertNil(ShareQueue.take())
    }

    func testHealthSamplesAreExact() {
        let id = SyncID(entity: "A0000000-0000-4000-8000-000000000001", type: .weight), at = Date(timeIntervalSince1970: 1_790_000_000)
        let sample = HealthSync.sample(.init(id: id, version: 3, value: 77.65, at: at))
        XCTAssertEqual(sample.quantityType, HKQuantityType(.bodyMass))
        XCTAssertEqual(sample.quantity.doubleValue(for: .gramUnit(with: .kilo)), 77.65, accuracy: 0.0001)
        XCTAssertEqual(sample.startDate, at)
        XCTAssertEqual(sample.metadata?[HKMetadataKeySyncIdentifier] as? String, "bodytracker:a0000000-0000-4000-8000-000000000001:weight")
        XCTAssertEqual(sample.metadata?[HKMetadataKeySyncVersion] as? Int, 3)
        XCTAssertNil(sample.metadata?[HKMetadataKeyWasUserEntered])
    }

    func testABackupHoldsNoSecretsAndComesBack() async throws {
        try Vault.write(.deviceToken, "btd_secret")
        try Hub.outbox().add(Event(.voice("two test eggs"), date: Hub.today))
        let file = try await Backup.make()
        let text = try String(contentsOf: file, encoding: .utf8)
        XCTAssertFalse(text.contains("btd_"))
        XCTAssertEqual(try Backup.restore(file), 1)
        XCTAssertEqual(try Hub.outbox().count(.waiting), 1, "Restoring twice is still one")
    }

    // MARK: Pictures

    private func picture(_ name: String, _ view: some View, _ size: CGSize) throws {
        let renderer = ImageRenderer(content: view.padding(14).frame(width: size.width, height: size.height)
            .background(Color(red: 0.059, green: 0.075, blue: 0.102)).environment(\.colorScheme, .dark))
        renderer.scale = 3
        let attachment = XCTAttachment(image: try XCTUnwrap(renderer.uiImage))
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testWidgetPictures() throws {
        let sizes: [(WidgetFamily, String, CGSize)] = [
            (.systemSmall, "small", CGSize(width: 170, height: 170)), (.systemMedium, "medium", CGSize(width: 364, height: 170)), (.systemLarge, "large", CGSize(width: 364, height: 382)),
            (.accessoryRectangular, "lock-rectangular", CGSize(width: 190, height: 90)), (.accessoryCircular, "lock-circular", CGSize(width: 90, height: 90)),
        ]
        let states: [(String, Snapshot?)] = [("now", DemoData.snapshot(at: .now)), ("stale", DemoData.snapshot(at: .now.addingTimeInterval(-14 * 3600))), ("empty", nil)]
        for (family, name, size) in sizes {
            for (state, snapshot) in states {
                try picture("widget-\(name)-\(state)", TodayView(entry: GlanceEntry(date: .now, snapshot: snapshot), forced: family), size)
            }
        }
    }
}
