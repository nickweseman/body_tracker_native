#if DEBUG
import BodyCore
import Foundation
import WidgetKit

/// Simulator only. BT_PAIR: a link to pair with at the start. BT_RESET=1: start as if just installed.
/// BT_OPEN: a screen. BT_SCALE=1: a made-up weigh-in; a simulator has no Bluetooth.
@MainActor
enum TestHooks {
    static func launch() {
        let env = ProcessInfo.processInfo.environment
        if env["BT_RESET"] == "1" {
            Vault.clear()
            for file in (try? FileManager.default.contentsOfDirectory(at: AppGroup.folder, includingPropertiesForKeys: nil)) ?? [] { try? FileManager.default.removeItem(at: file) }
            for defaults in [AppGroup.defaults, UserDefaults.standard] { defaults.dictionaryRepresentation().keys.filter { !$0.hasPrefix("Apple") && !$0.hasPrefix("NS") }.forEach(defaults.removeObject) }
        }
        Task {
            if let link = env["BT_PAIR"], !Vault.isPaired {
                do { try await AppModel.shared.pair(link) } catch { Log.add("test pairing failed: \(error)") }
            }
            if let screen = env["BT_OPEN"].flatMap(Screen.init(rawValue:)) { AppModel.shared.open(screen) }
            if env["BT_SCALE"] == "1" { ScaleCentral.shared.pretend(frames: [40_000, 77_600, 77_650], final: 77_650) }
        }
    }
}

extension ScaleCentral {
    /// The documented frame layout with made-up weights, through the same path as real notifications.
    func pretend(frames: [Int], final: Int) {
        func frame(_ grams: Int, _ last: Bool) -> Data {
            var b: [UInt8] = [0xA5, 0x02, 0, 0x10, 0, 0x5A, 0x01, 0x61, 0xA1, 0] + [UInt8](repeating: 0, count: 12)
            (b[10], b[11], b[12], b[19]) = (UInt8(grams & 0xFF), UInt8(grams >> 8 & 0xFF), UInt8(grams >> 16 & 0xFF), last ? 1 : 0)
            return Data(b)
        }
        Task {
            for grams in frames {
                received(frame(grams, false))
                try? await Task.sleep(for: .milliseconds(300))
            }
            for _ in 0..<3 { received(frame(final, true)) }
        }
    }
}
#endif
