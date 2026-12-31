import BodyCore
import Foundation
import UIKit
import WatchConnectivity

/// The Watch has no way to the server; it sends its taps here. Each goes into the same outbox as everything
/// else, which knows it by its ID however often it arrives.
@MainActor
final class WatchLink: NSObject {
    static let shared = WatchLink()

    /// The last Watch taps, to tell the Watch what became of them.
    private var ids: [UUID] = (UserDefaults.standard.stringArray(forKey: "watchEvents") ?? []).compactMap(UUID.init)
    private var lastSent: PhoneState?

    func launch() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    var summary: String {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated else { return "not available" }
        let s = WCSession.default
        return !s.isPaired ? "no Watch paired" : !s.isWatchAppInstalled ? "Watch app not installed" : s.isReachable ? "reachable" : "installed"
    }

    func currentState() -> PhoneState { state() }

    private func state() -> PhoneState {
        let outbox = try? Hub.outbox()
        let handled = ids.compactMap { id -> PhoneState.Handled? in
            guard let row = try? outbox?.row(id) else { return nil }
            return PhoneState.Handled(id: id, summary: row.state == .waiting ? nil : row.message, refused: row.state == .refused)
        }
        return PhoneState(paired: Vault.isConnected, snapshot: Hub.shown(), handled: handled, canUndo: !Vault.isFallback)
    }

    func send() {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated, WCSession.default.isWatchAppInstalled else { return }
        let next = state()
        var same = next
        same.sentAt = lastSent?.sentAt ?? .distantPast
        guard same != lastSent, let data = WatchMessage.encode(fitting: next) else { return }
        lastSent = next
        let message = [WatchMessage.stateKey: data]
        do { try WCSession.default.updateApplicationContext(message) } catch { Log.add("watch context: \(error.localizedDescription)") }
        if WCSession.default.isReachable { WCSession.default.sendMessage(message, replyHandler: nil, errorHandler: { _ in }) }
        // Wakes the Watch app so that its complication is right without it being opened. iOS allows about 50 a day.
        if WCSession.default.isComplicationEnabled, WCSession.default.remainingComplicationUserInfoTransfers > 0 {
            WCSession.default.transferCurrentComplicationUserInfo(message)
        }
    }

    private func receive(_ received: Received) {
        let events = WatchMessage.decode([Event].self, from: received.values[WatchMessage.eventsKey]) ?? []
        for event in events where !ids.contains(event.id) {
            do {
                try Hub.add(event)
                ids.append(event.id)
            } catch { Log.add("watch event not stored: \(error.localizedDescription)") }
        }
        ids = Array(ids.suffix(60))
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: "watchEvents")
        if let reply = received.reply, let data = WatchMessage.encode(fitting: state()) { reply([WatchMessage.stateKey: data]) }
        // Also without events: the Watch asks when it is opened.
        AppModel.shared.refresh("watch", outside: !events.isEmpty)
    }
}

extension WatchLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in send() }
    }

    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in
            lastSent = nil
            send()
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any], replyHandler: @escaping ([String: Any]) -> Void) {
        let received = Received(values: message, reply: replyHandler)
        Task { @MainActor in receive(received) }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) {
        let received = Received(values: info, reply: nil)
        Task { @MainActor in receive(received) }
    }
}

/// Carries a message from WatchConnectivity's queue to the main actor; used once, there.
private struct Received: @unchecked Sendable {
    let values: [String: Any]
    let reply: (([String: Any]) -> Void)?
}
