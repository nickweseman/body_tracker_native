import Foundation

/// Photos from the share sheet, as small files in the App Group until the app shows them to the meal scan.
enum ShareQueue {
    private static let folder: URL = {
        let folder = AppGroup.folder.appendingPathComponent("photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }()

    private static var files: [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "jpg" }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    static var count: Int { files.count }

    static func add(_ jpeg: Data) throws {
        let name = String(format: "%015.0f-%@.jpg", Date.now.timeIntervalSince1970 * 1000, UUID().uuidString)
        try jpeg.write(to: folder.appendingPathComponent(name), options: .atomic)
    }

    /// The oldest one, once.
    static func take() -> Data? {
        guard let file = files.first else { return nil }
        defer { try? FileManager.default.removeItem(at: file) }
        return try? Data(contentsOf: file)
    }
}
