import BodyCore
import Combine
import os
import WatchConnectivity
import WatchKit
import WidgetKit

private let trace = Logger(subsystem: "com.nickweseman.bodytracker", category: "watch")

/// Taps are kept here until the iPhone says it has them. Sending twice does no harm: each has its own ID.
@MainActor
final class PhoneLink: NSObject, ObservableObject {
    static let shared = PhoneLink()

    @Published private(set) var store = WatchStore()
    /// What the last tap came to: "Test oats · 304 kcal · Breakfast".
    @Published private(set) var lastID: UUID?
    private var isDemo = false
    private var retry: Task<Void, Never>?
    /// What the last background transfer holds.
    private var queued: [UUID] = []

    var snapshot: Snapshot? { store.shown }

    func launch() {
        #if DEBUG
        if let demo = Demo.snapshot {
            isDemo = true
            store.receive(PhoneState(paired: true, snapshot: demo))
            return
        }
        #endif
        store = WatchFile.load() ?? WatchStore()
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    func becameActive() {
        // What came of a tap hours ago is no news.
        if let id = lastID, let last = store.recent.last, last.id != id || store.lastUndoable(at: .now) == nil { lastID = nil }
        if !isDemo, WCSession.default.activationState == .activated { sync() }
    }

    func log(_ event: Event) {
        store.log(event)
        lastID = event.id
        WKInterfaceDevice.current().play(.success)
        saved()
        if !isDemo { sync() }
    }

    func undo() {
        guard store.undoLast(at: .now) != nil else { return }
        lastID = nil
        WKInterfaceDevice.current().play(.click)
        saved()
        if !isDemo { sync() }
    }

    private func saved() {
        guard !isDemo else { return }
        WatchFile.save(store)
        WidgetCenter.shared.reloadAllTimelines()
    }

    /// Everything the iPhone has not confirmed, in order; without any, it asks for the current numbers.
    private func sync() {
        var message: [String: Any] = [WatchMessage.requestKey: "state"]
        if !store.unsent.isEmpty { message[WatchMessage.eventsKey] = WatchMessage.encode(store.unsent) }
        // Wakes the app on the iPhone. Both answers come on a queue of WatchConnectivity.
        WCSession.default.sendMessage(message, replyHandler: { @Sendable [weak self] reply in self?.receive(reply) },
                                      errorHandler: { @Sendable [weak self] error in
                                          trace.notice("message failed: \((error as NSError).code)")
                                          Task { @MainActor in self?.sendLater() }
                                      })
        keepTrying()
    }

    /// One failed message must not leave taps here until the app is opened again. Only runs while the app does.
    private func keepTrying() {
        guard retry == nil, !store.unsent.isEmpty else { return }
        retry = Task {
            while !store.unsent.isEmpty {
                try? await Task.sleep(for: .seconds(10))
                if !store.unsent.isEmpty { sync() }
            }
            retry = nil
        }
    }

    /// watchOS keeps this and delivers it when the iPhone is near again, also with this app closed.
    private func sendLater() {
        guard !store.unsent.isEmpty, let data = WatchMessage.encode(store.unsent) else { return }
        let ids = store.unsent.map(\.id)
        // The same taps are already on their way.
        if ids == queued, !WCSession.default.outstandingUserInfoTransfers.isEmpty { return }
        queued = ids
        WCSession.default.outstandingUserInfoTransfers.forEach { $0.cancel() }
        WCSession.default.transferUserInfo([WatchMessage.eventsKey: data])
    }

    nonisolated private func receive(_ message: [String: Any]) {
        guard let state = WatchMessage.decode(PhoneState.self, from: message[WatchMessage.stateKey]) else { return }
        Task { @MainActor in
            guard store.receive(state) else { return }
            saved()
            #if DEBUG
            TestScript.step()
            #endif
        }
    }
}

extension PhoneLink: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        receive(session.receivedApplicationContext)
        Task { @MainActor in sync() }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        guard session.isReachable else { return }
        Task { @MainActor in sync() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) { receive(context) }
    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) { receive(message) }
    nonisolated func session(_ session: WCSession, didReceiveUserInfo info: [String: Any]) { receive(info) }
}
