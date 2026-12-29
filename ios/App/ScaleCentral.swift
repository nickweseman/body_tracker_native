import BodyCore
import Combine
import CoreBluetooth
import UIKit

/// Both scales, through the one Bluetooth manager iOS restores after it has shut the app down.
///
/// Body scale: a connection request that never times out waits for the scale to wake up, also with the app
/// closed. Food scale: only while a food screen wants it; it never touches the body scale's request.
@MainActor
final class ScaleCentral: NSObject, ObservableObject {
    static let shared = ScaleCentral()

    struct Live: Equatable {
        var grams: Int
        var isFinal: Bool
        var at: Date
    }

    @Published private(set) var armed: Armed
    /// What the body scale shows right now.
    @Published private(set) var live: Live?
    @Published private(set) var isBodyConnected = false
    @Published private(set) var isSearching = false

    /// A finished weigh-in.
    var onReading: (Event) -> Void = { _ in }
    var onFood: (FoodEvent) -> Void = { _ in }

    enum FoodEvent {
        case connecting, connected(name: String?), disconnected(error: String?)
        case measurement(FoodScale.Measurement)
    }

    private var central: CBCentralManager?
    private var body: CBPeripheral?
    private var food: CBPeripheral?
    /// Found while looking for a body scale; kept only once it has sent a real weight.
    private var candidate: CBPeripheral?
    private var foodWanted = false
    private var foodTimeout: Task<Void, Never>?
    private var session = BodyScale.Session()

    private static let bodyKey = "bodyScale", foodKey = "foodScale", armedKey = "armed", bodyServiceKey = "bodyScaleService"
    private static let bodyNotify = CBUUID(string: BodyScale.notifyUUID)
    private static let foodService = CBUUID(string: FoodScale.serviceUUID), foodNotify = CBUUID(string: FoodScale.notifyUUID)
    private let defaults = UserDefaults.standard

    private override init() {
        armed = UserDefaults.standard.data(forKey: Self.armedKey).flatMap { try? JSONDecoder().decode(Armed.self, from: $0) } ?? Armed()
        super.init()
        armed.paired = bodyID != nil
    }

    var bodyID: UUID? { defaults.string(forKey: Self.bodyKey).flatMap(UUID.init) }
    private var foodID: UUID? { defaults.string(forKey: Self.foodKey).flatMap(UUID.init) }

    private func note(_ change: (inout Armed) -> Void) {
        change(&armed)
        armed.aliveAt = .now
        defaults.set(try? JSONEncoder().encode(armed), forKey: Self.armedKey)
    }

    // MARK: Start

    /// On every launch, also the ones iOS makes in the background. Does not ask for Bluetooth: that waits for
    /// the first time a scale is wanted.
    func launch() {
        note { $0.paired = bodyID != nil }
        if CBManager.authorization == .allowedAlways, bodyID != nil || foodID != nil { start() }
        if CBManager.authorization == .denied || CBManager.authorization == .restricted { note { $0.bluetooth = .denied } }
    }

    private func start() {
        guard central == nil else { return }
        central = CBCentralManager(delegate: self, queue: .main, options: [
            CBCentralManagerOptionRestoreIdentifierKey: "bodytracker.scales",
            CBCentralManagerOptionShowPowerAlertKey: false,
        ])
    }

    private var isOn: Bool { central?.state == .poweredOn }

    // MARK: Body scale

    /// Asks for the next connection. It stays asked until the scale is on and in range.
    func arm() {
        guard isOn, let id = bodyID else { return }
        if body?.identifier != id { body = central?.retrievePeripherals(withIdentifiers: [id]).first }
        guard let body else { return Log.add("body scale not known to iOS any more") }
        body.delegate = self
        switch body.state {
        case .connected: discover(body)
        case .connecting: if armed.armedAt == nil { note { $0.armedAt = .now } }
        default:
            central?.connect(body)
            note { $0.armedAt = .now }
            Log.add("armed")
        }
    }

    /// The Weigh screen is open. A scale not seen before is looked for by its name.
    func beginWeighing() {
        start()
        live = nil
        isSearching = true
        guard isOn else { return }
        if bodyID == nil { updateScan() } else { arm() }
    }

    func endWeighing() {
        isSearching = false
        updateScan()
        if let candidate, candidate.identifier != bodyID { central?.cancelPeripheralConnection(candidate) }
        candidate = nil
    }

    func forgetBodyScale() {
        if let body { central?.cancelPeripheralConnection(body) }
        body = nil
        defaults.removeObject(forKey: Self.bodyKey)
        defaults.removeObject(forKey: Self.bodyServiceKey)
        isBodyConnected = false
        note { $0.paired = false; $0.armedAt = nil }
    }

    private func updateScan() {
        guard isOn else { return }
        let wanted = (isSearching && bodyID == nil) || (foodWanted && food?.state != .connected)
        // Neither scale is known to advertise its services, so names are compared. That works only in the
        // foreground, which is the only time this runs.
        if wanted { central?.scanForPeripherals(withServices: nil) } else { central?.stopScan() }
    }

    private func discover(_ peripheral: CBPeripheral) {
        // Only what is needed, and nothing is ever written: the first frames count.
        let known = defaults.string(forKey: Self.bodyServiceKey).map { [CBUUID(string: $0)] }
        peripheral.discoverServices(known)
    }

    func received(_ data: Data, from peripheral: CBPeripheral? = nil) {
        Frames.add(data)
        // The session outlives a reconnection: the scale goes on repeating its last frame.
        guard let output = session.feed(data) else { return }
        if bodyID == nil, let peripheral { keep(peripheral) }
        switch output {
        case let .settling(grams): live = Live(grams: grams, isFinal: false, at: .now)
        case .repeated: break
        case let .reading(grams, impedance):
            live = Live(grams: grams, isFinal: true, at: .now)
            Log.add("weigh-in captured, app \(UIApplication.shared.applicationState == .active ? "open" : "in background")")
            onReading(Event(.scale(grams: grams, impedance: impedance, at: .now, model: "ESF-551"), date: Hub.today))
        }
    }

    private func keep(_ peripheral: CBPeripheral) {
        defaults.set(peripheral.identifier.uuidString, forKey: Self.bodyKey)
        body = peripheral
        candidate = nil
        note { $0.paired = true; $0.armedAt = .now }
        updateScan()
        Log.add("body scale paired")
    }

    // MARK: Food scale

    func startFood() {
        foodWanted = true
        start()
        onFood(.connecting)
        foodTimeout?.cancel()
        foodTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(25))
            guard !Task.isCancelled, let self, self.foodWanted, self.food?.state != .connected else { return }
            self.stopFood(error: self.isOn ? "Food scale not found. Turn it on and try again." : Self.reason(self.central?.state))
        }
        if isOn { connectFood() }
    }

    func stopFood(error: String? = nil) {
        foodWanted = false
        foodTimeout?.cancel()
        if let food { central?.cancelPeripheralConnection(food) }
        updateScan()
        onFood(.disconnected(error: error))
    }

    private func connectFood() {
        guard foodWanted, isOn else { return }
        if food == nil, let foodID { food = central?.retrievePeripherals(withIdentifiers: [foodID]).first }
        if let food {
            food.delegate = self
            if food.state == .connected { food.discoverServices([Self.foodService]) } else { central?.connect(food) }
        }
        updateScan()
    }

    func enteredBackground() {
        // The food scale has no background use. It comes back by itself with the app.
        if let food, food.state != .disconnected { central?.cancelPeripheralConnection(food) }
        if isSearching { endWeighing() }
        note { _ in }
    }

    func becameActive() {
        note { _ in }
        arm()
        if foodWanted { connectFood() }
    }

    private static func reason(_ state: CBManagerState?) -> String {
        switch state {
        case .unauthorized: "Bluetooth is not allowed for Body Tracker. Allow it in Settings."
        case .poweredOff: "Bluetooth is off."
        case .unsupported: "This device has no Bluetooth."
        default: "Bluetooth is not ready yet. Try again."
        }
    }

    /// For Diagnostics.
    var summary: String {
        let state = switch body?.state {
        case .connected: "connected"
        case .connecting: "waiting for the scale"
        case .disconnecting: "disconnecting"
        case .disconnected: "not connected"
        default: "none"
        }
        return "\(armed.bluetooth.rawValue), body scale \(bodyID == nil ? "not paired" : state), food scale \(foodID == nil ? "never used" : "known")"
    }
}

// The manager runs on the main queue, so its callbacks are already where this class lives.
extension ScaleCentral: @preconcurrency CBCentralManagerDelegate, @preconcurrency CBPeripheralDelegate {
    func centralManager(_ central: CBCentralManager, willRestoreState state: [String: Any]) {
        Log.add("restored by iOS")
        for peripheral in state[CBCentralManagerRestoredStatePeripheralsKey] as? [CBPeripheral] ?? [] where peripheral.identifier == bodyID {
            body = peripheral
            peripheral.delegate = self
        }
    }

    func centralManagerDidUpdateState(_ central: CBCentralManager) {
        note {
            $0.bluetooth = switch central.state {
            case .poweredOn: .on
            case .unauthorized: .denied
            case .poweredOff: .off
            default: .unknown
            }
            if central.state != .poweredOn { $0.armedAt = nil }
        }
        if central.state == .poweredOn {
            arm()
            connectFood()
            updateScan()
        } else {
            isBodyConnected = false
            if foodWanted, central.state != .resetting, central.state != .unknown { stopFood(error: Self.reason(central.state)) }
        }
    }

    func centralManager(_ central: CBCentralManager, didDiscover peripheral: CBPeripheral, advertisementData: [String: Any], rssi: NSNumber) {
        let name = advertisementData[CBAdvertisementDataLocalNameKey] as? String ?? peripheral.name
        let manufacturer = advertisementData[CBAdvertisementDataManufacturerDataKey] as? Data
        if isSearching, bodyID == nil, candidate == nil, BodyScale.isAdvertisement(manufacturer) || BodyScale.isName(name) {
            Frames.addAdvertisement(advertisementData)
            candidate = peripheral
            peripheral.delegate = self
            central.connect(peripheral)
        } else if foodWanted, food?.state != .connected, food?.identifier != peripheral.identifier || food?.state == .disconnected,
                  FoodScale.isName(name), !BodyScale.isAdvertisement(manufacturer) {
            if let food, food.identifier != peripheral.identifier { central.cancelPeripheralConnection(food) }
            food = peripheral
            peripheral.delegate = self
            central.connect(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didConnect peripheral: CBPeripheral) {
        if peripheral.identifier == food?.identifier {
            guard foodWanted else { return central.cancelPeripheralConnection(peripheral) }
            peripheral.discoverServices([Self.foodService])
        } else {
            isBodyConnected = true
            Log.add("body scale connected")
            discover(peripheral)
        }
    }

    func centralManager(_ central: CBCentralManager, didFailToConnect peripheral: CBPeripheral, error: Error?) {
        disconnected(peripheral)
    }

    func centralManager(_ central: CBCentralManager, didDisconnectPeripheral peripheral: CBPeripheral, error: Error?) {
        disconnected(peripheral)
    }

    private func disconnected(_ peripheral: CBPeripheral) {
        if peripheral.identifier == food?.identifier {
            guard foodWanted else { return }
            // Asleep in the middle of cooking: say so, and wait for it to wake up.
            onFood(.connecting)
            if UIApplication.shared.applicationState != .background { connectFood() }
        } else {
            isBodyConnected = false
            if peripheral.identifier == candidate?.identifier { candidate = nil }
            Log.add("body scale disconnected")
            arm() // for the next time
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverServices error: Error?) {
        let isFood = peripheral.identifier == food?.identifier
        if !isFood, peripheral.services?.isEmpty ?? true, defaults.string(forKey: Self.bodyServiceKey) != nil {
            // The remembered service is gone (new firmware): look at everything once.
            defaults.removeObject(forKey: Self.bodyServiceKey)
            return peripheral.discoverServices(nil)
        }
        for service in peripheral.services ?? [] { peripheral.discoverCharacteristics([isFood ? Self.foodNotify : Self.bodyNotify], for: service) }
    }

    func peripheral(_ peripheral: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let isFood = peripheral.identifier == food?.identifier
        for characteristic in service.characteristics ?? [] where characteristic.uuid == (isFood ? Self.foodNotify : Self.bodyNotify) {
            peripheral.setNotifyValue(true, for: characteristic)
            if !isFood { defaults.set(service.uuid.uuidString, forKey: Self.bodyServiceKey) }
        }
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateNotificationStateFor characteristic: CBCharacteristic, error: Error?) {
        if let error { return Log.add("subscribe failed: \(error.localizedDescription)") }
        guard peripheral.identifier == food?.identifier, characteristic.isNotifying else { return }
        foodTimeout?.cancel()
        defaults.set(peripheral.identifier.uuidString, forKey: Self.foodKey)
        updateScan()
        onFood(.connected(name: peripheral.name))
    }

    func peripheral(_ peripheral: CBPeripheral, didUpdateValueFor characteristic: CBCharacteristic, error: Error?) {
        guard let data = characteristic.value else { return }
        if peripheral.identifier == food?.identifier {
            for measurement in FoodScale.decode(data) { onFood(.measurement(measurement)) }
        } else {
            received(data, from: peripheral)
        }
    }
}

/// The body scale's raw frames, kept on this phone to check the decoder against the real scale. A frame holds a
/// weight and an impedance, no address or serial number. Shared only when they are exported by hand.
@MainActor
enum Frames {
    static let file = URL.applicationSupportDirectory.appendingPathComponent("scale-frames.txt")
    private static var last: Data?

    static func add(_ data: Data) {
        guard data != last else { return }
        last = data
        append("frame \(data.map { String(format: "%02x", $0) }.joined())")
    }

    /// Which fields are advertised, not their contents: the manufacturer data holds the scale's address.
    static func addAdvertisement(_ data: [String: Any]) {
        let services = (data[CBAdvertisementDataServiceUUIDsKey] as? [CBUUID] ?? []).map(\.uuidString).joined(separator: ",")
        let maker = data[CBAdvertisementDataManufacturerDataKey] as? Data
        append("advertisement services=[\(services)] manufacturer=\(maker?.count ?? 0) bytes, known model: \(BodyScale.isAdvertisement(maker))")
    }

    private static func append(_ text: String) {
        try? FileManager.default.createDirectory(at: .applicationSupportDirectory, withIntermediateDirectories: true)
        var lines = read().split(separator: "\n").suffix(1999).map(String.init)
        lines.append("\(ISO.string(.now)) \(text)")
        try? lines.joined(separator: "\n").write(to: file, atomically: true, encoding: .utf8)
    }

    static func read() -> String { (try? String(contentsOf: file, encoding: .utf8)) ?? "" }
}
