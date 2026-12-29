import BodyCore
import Foundation

/// The Watch app's state, where its complications can read it.
enum WatchFile {
    private static let file = AppGroup.folder.appendingPathComponent("watch.json")

    static func load() -> WatchStore? { (try? Data(contentsOf: file)).flatMap { try? ISO.decoder().decode(WatchStore.self, from: $0) } }
    static func save(_ store: WatchStore) { try? ISO.encoder().encode(store).write(to: file, options: .atomic) }
}
