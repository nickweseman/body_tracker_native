import Foundation

/// What the signing tool really granted. It may rename the App Group or leave permissions out, so nothing here
/// is assumed; the app reads its own provisioning profile and works with what it finds.
enum Signing {
    struct Profile {
        var entitlements: [String: Any] = [:]
        var expires: Date?
        var team: String?
    }

    /// nil in the simulator, which has no profile.
    static let profile: Profile? = {
        guard let url = Bundle.main.url(forResource: "embedded", withExtension: "mobileprovision"),
              let data = try? Data(contentsOf: url) else { return nil }
        return read(data)
    }()

    /// The profile is a signed envelope around a property list.
    static func read(_ data: Data) -> Profile? {
        guard let start = data.range(of: Data("<?xml".utf8)), let end = data.range(of: Data("</plist>".utf8), in: start.lowerBound..<data.endIndex),
              let list = try? PropertyListSerialization.propertyList(from: data[start.lowerBound..<end.upperBound], format: nil) as? [String: Any]
        else { return nil }
        return Profile(entitlements: list["Entitlements"] as? [String: Any] ?? [:], expires: list["ExpirationDate"] as? Date,
                       team: (list["TeamIdentifier"] as? [String])?.first)
    }

    static func has(_ entitlement: String) -> Bool {
        guard let profile else { return true }
        return profile.entitlements[entitlement] as? Bool ?? (profile.entitlements[entitlement] != nil)
    }
}

/// The folder and Keychain group shared by the app, its widgets and the share sheet.
enum AppGroup {
    static let base = "group.com.nickweseman.bodytracker"

    static let id: String? = {
        let granted = Signing.profile?.entitlements["com.apple.security.application-groups"] as? [String] ?? []
        let renamed = Bundle.main.object(forInfoDictionaryKey: "ALTAppGroups") as? [String] ?? []
        let derived = Signing.profile?.team.map { ["\(base).\($0)", "group.\($0).com.nickweseman.bodytracker"] } ?? []
        let candidates = (granted + renamed).sorted { $0.contains("bodytracker") && !$1.contains("bodytracker") } + [base] + derived
        return candidates.first { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) != nil }
    }()

    /// Without a group the app still works on its own; widgets then have nothing to show and say so.
    static let folder: URL = {
        let shared = id.flatMap { FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0) }
        let folder = (shared ?? URL.applicationSupportDirectory).appendingPathComponent("BodyTracker", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Readable while the phone is locked: a weigh-in or a widget tap can happen then.
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: folder.path)
        return folder
    }()

    static let defaults = id.flatMap { UserDefaults(suiteName: $0) } ?? .standard

    static let isApp = Bundle.main.bundlePath.hasSuffix(".app")
}

enum Build {
    static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    static let sha = Bundle.main.object(forInfoDictionaryKey: "BTBuild") as? String ?? "dev"
    static var text: String { "\(version) (\(sha))" }
}
