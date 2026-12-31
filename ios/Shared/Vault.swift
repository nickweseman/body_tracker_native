import Foundation
import Security

/// Server address and tokens, in this phone's Keychain. Readable after the first unlock, never copied to
/// another device.
enum Vault {
    enum Key: String, CaseIterable {
        case server, deviceID, deviceToken
        /// For the web screens inside the app. Never shared with widgets or the share sheet.
        case uiToken
        /// Existing-backend bearer API token for fallback mode (Settings -> Agent access).
        case apiToken
    }

    enum SessionMode: Equatable {
        case none
        case paired
        case fallback
    }

    static func read(_ key: Key) -> String? {
        var query = base(key)
        query[kSecReturnData as String] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess, let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    static func write(_ key: Key, _ value: String?) throws {
        SecItemDelete(base(key) as CFDictionary)
        guard let value else { return }
        var item = base(key)
        item[kSecValueData as String] = Data(value.utf8)
        item[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        // An App Group is also a Keychain group.
        if key != .uiToken, let group = AppGroup.id { item[kSecAttrAccessGroup as String] = group }
        var status = SecItemAdd(item as CFDictionary, nil)
        if status == errSecMissingEntitlement || status == errSecNoAccessForItem {
            item[kSecAttrAccessGroup as String] = nil
            status = SecItemAdd(item as CFDictionary, nil)
        }
        guard status == errSecSuccess else {
            throw NSError(domain: NSOSStatusErrorDomain, code: Int(status), userInfo: [NSLocalizedDescriptionKey: "Keychain error \(status)"])
        }
    }

    static var isPaired: Bool { read(.deviceToken) != nil && read(.server) != nil }
    static var isFallback: Bool { !isPaired && read(.apiToken) != nil && read(.server) != nil }
    static var isConnected: Bool { isPaired || isFallback }
    static var sessionMode: SessionMode { isPaired ? .paired : isFallback ? .fallback : .none }

    static func clear() { for key in Key.allCases { try? write(key, nil) } }

    private static func base(_ key: Key) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "bodytracker", kSecAttrAccount as String: key.rawValue]
    }
}
