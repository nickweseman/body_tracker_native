import AccessorySetupKit
import BodyCore
import Combine
import CoreBluetooth
import UIKit

/// The only way a force-quit app is started again by the scale (iOS 26 and later). Off unless the build has the
/// Info.plist flag: whether the picker finds the scale in the seconds it is awake can only be tried on a phone.
/// The flagged build is made from the same archive (scripts/package.mjs).
@MainActor
final class AccessorySetup: ObservableObject {
    static let isEnabled = Bundle.main.object(forInfoDictionaryKey: "BTAccessorySetupEnabled") as? Bool ?? false
    static let shared = AccessorySetup()

    @Published private(set) var status = "Not started"
    private let session = ASAccessorySession()
    private var ready: (() -> Void)?

    /// The Bluetooth manager must not exist before an already paired scale has been moved over.
    func launch(then ready: @escaping () -> Void) {
        self.ready = ready
        session.activate(on: .main) { [weak self] event in MainActor.assumeIsolated { self?.handle(event) } }
    }

    private var hasBodyScale: Bool { session.accessories.contains { $0.descriptor.bluetoothNameSubstring == Self.bodyName } }
    private static let bodyName = "Fitness Scale", foodName = "Nutrition Scale"

    private func item(_ name: String, _ substring: String, _ symbol: String, existing: UUID?) -> ASPickerDisplayItem {
        let descriptor = ASDiscoveryDescriptor()
        descriptor.bluetoothCompanyIdentifier = ASBluetoothCompanyIdentifier(rawValue: BodyScale.companyID)
        descriptor.bluetoothNameSubstring = substring
        let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 80)) ?? UIImage()
        guard let existing else { return ASPickerDisplayItem(name: name, productImage: image, descriptor: descriptor) }
        let migration = ASMigrationDisplayItem(name: name, productImage: image, descriptor: descriptor)
        migration.peripheralIdentifier = existing
        return migration
    }

    func showPicker() {
        let items = [item("Body scale", Self.bodyName, "figure.stand", existing: hasBodyScale ? nil : ScaleCentral.shared.bodyID),
                     item("Food scale", Self.foodName, "scalemass", existing: nil)]
        session.showPicker(for: items) { [weak self] error in
            Task { @MainActor in if let error { self?.status = "Not set up: \(error.localizedDescription)" } }
        }
    }

    private func handle(_ event: ASAccessoryEvent) {
        Log.add("accessory setup event \(event.eventType.rawValue)")
        switch event.eventType {
        case .activated:
            status = session.accessories.isEmpty ? "Ready, no scale set up" : "\(session.accessories.count) scale(s) set up"
            // With a scale paired the old way, wait for the move.
            if hasBodyScale || ScaleCentral.shared.bodyID == nil { finish() }
        case .accessoryAdded, .migrationComplete:
            status = "Set up"
            finish()
        case .pickerDidDismiss: finish()
        default: break
        }
    }

    private func finish() {
        ready?()
        ready = nil
    }
}
