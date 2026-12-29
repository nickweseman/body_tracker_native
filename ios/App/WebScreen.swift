import BodyCore
import Capacitor
import Combine
import SwiftUI
import WebKit

/// The web app's own screens, from the files inside this app.
struct WebScreen: UIViewControllerRepresentable {
    func makeUIViewController(context: Context) -> WebController { WebController() }
    func updateUIViewController(_ controller: WebController, context: Context) {}
}

final class WebController: CAPBridgeViewController {
    override func webViewConfiguration(for instance: InstanceConfiguration) -> WKWebViewConfiguration {
        let configuration = super.webViewConfiguration(for: instance)
        configuration.setURLSchemeHandler(ImageLoader(), forURLScheme: "btimage")
        return configuration
    }

    override func capacitorDidLoad() {
        let boot: [String: Any] = ["version": Build.text, "status": AppModel.shared.webStatus]
        if let data = try? JSONSerialization.data(withJSONObject: boot) {
            webView?.configuration.userContentController.addUserScript(
                WKUserScript(source: "window.__bodyBoot = \(String(decoding: data, as: UTF8.self));", injectionTime: .atDocumentStart, forMainFrameOnly: true))
        }
        bridge?.registerPluginInstance(BodyTrackerPlugin())
        webView?.allowsBackForwardNavigationGestures = true
        #if DEBUG
        webView?.isInspectable = true
        #endif
    }
}

/// Pictures of foods: an <img> cannot send a token, so its address leads here.
private final class ImageLoader: NSObject, WKURLSchemeHandler {
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        guard let url = task.request.url, var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return }
        parts.scheme = nil
        parts.host = nil
        let path = parts.string ?? ""
        running[id] = Task { @MainActor in
            do {
                guard path.hasPrefix("/api/foods/") else { throw URLError(.badURL) }
                let (data, answer) = try await Server.ui("GET", path, timeout: 30)
                guard running[id] != nil else { return } // the page no longer wants it, and WebKit forbids answering
                let headers = ["Content-Type": answer.value(forHTTPHeaderField: "Content-Type") ?? "image/jpeg",
                               "Access-Control-Allow-Origin": "*", "Cache-Control": "max-age=3600"]
                guard let response = HTTPURLResponse(url: url, statusCode: answer.statusCode, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
                task.didReceive(response)
                task.didReceive(data)
                task.didFinish()
            } catch {
                if running[id] != nil { task.didFailWithError(error) }
            }
            running[id] = nil
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) { running.removeValue(forKey: ObjectIdentifier(task))?.cancel() }
}

/// What the page can ask for; the other side is web/bridge.js.
@objc(BodyTrackerPlugin)
final class BodyTrackerPlugin: CAPPlugin, CAPBridgedPlugin {
    let identifier = "BodyTrackerPlugin"
    let jsName = "BodyTracker"
    let pluginMethods: [CAPPluginMethod] = ["http", "cancel", "share", "sharedPhoto", "foodScale", "scan", "open", "haptic"]
        .map { CAPPluginMethod(name: $0, returnType: CAPPluginReturnPromise) }

    @MainActor private static var requests: [Int: Task<Void, Never>] = [:]
    @MainActor private static var watching: Set<AnyCancellable> = []

    /// Capacitor calls plugins off the main thread; everything here lives on it.
    private func onMain(_ body: @escaping @MainActor () -> Void) { DispatchQueue.main.async { MainActor.assumeIsolated(body) } }

    override func load() {
        onMain { [weak self] in
            let app = AppModel.shared
            app.onStatus = { self?.notifyListeners("status", data: $0) }
            app.onChanged = { self?.notifyListeners("changed", data: [:]) }
            Self.watching = []
            app.$webPath.compactMap { $0 }.receive(on: DispatchQueue.main).sink { path in
                // Kept until the page listens, for a start straight into a screen.
                self?.notifyListeners("go", data: ["path": path], retainUntilConsumed: true)
                AppModel.shared.webPath = nil
            }.store(in: &Self.watching)
            ScaleCentral.shared.onFood = { self?.notifyListeners("food", data: Self.message($0)) }
        }
    }

    @MainActor private static func message(_ event: ScaleCentral.FoodEvent) -> [String: Any] {
        switch event {
        case .connecting: return ["kind": "state", "status": "connecting"]
        case let .connected(name): return ["kind": "state", "status": "connected", "name": name ?? "Food scale"]
        case let .disconnected(error):
            var message: [String: Any] = ["kind": "state", "status": "disconnected"]
            if let error { message["error"] = error }
            return message
        case let .measurement(m):
            let grams: Any = m.grams.map { $0 as Any } ?? NSNull()
            let measurement: [String: Any] = ["raw": m.raw, "value": m.value, "unitCode": m.unitCode, "unit": m.unit, "grams": grams, "settled": m.settled]
            return ["kind": "measurement", "measurement": measurement]
        }
    }

    @objc func http(_ call: CAPPluginCall) {
        let id = call.getInt("id") ?? 0, method = call.getString("method") ?? "GET", path = call.getString("path") ?? "", body = call.getString("body")
        onMain {
            Self.requests[id] = Task { @MainActor in
                defer { Self.requests[id] = nil }
                do {
                    let (data, answer) = try await Server.ui(method, path, body: body.map { Data($0.utf8) })
                    if answer.statusCode == 401 { AppModel.shared.unpaired() }
                    let type = answer.value(forHTTPHeaderField: "Content-Type") ?? "application/json"
                    var result: [String: Any] = ["status": answer.statusCode, "type": type]
                    result["disposition"] = answer.value(forHTTPHeaderField: "Content-Disposition")
                    if let text = type.hasPrefix("image/") ? nil : String(data: data, encoding: .utf8) { result["text"] = text } else { result["base64"] = data.base64EncodedString() }
                    call.resolve(result)
                    // The widget, the Watch and Health should follow what was changed here.
                    if method != "GET", (200..<300).contains(answer.statusCode) { AppModel.shared.refresh("web") }
                } catch {
                    call.reject((error as? URLError) != nil ? "The server did not answer." : error.localizedDescription)
                }
            }
        }
    }

    @objc func cancel(_ call: CAPPluginCall) {
        let id = call.getInt("id") ?? 0
        onMain {
            Self.requests.removeValue(forKey: id)?.cancel()
            call.resolve()
        }
    }

    @objc func share(_ call: CAPPluginCall) {
        let name = (call.getString("name") ?? "export").replacingOccurrences(of: "/", with: "-")
        guard let data = call.getString("base64").flatMap({ Data(base64Encoded: $0) }) else { return call.reject("Nothing to share") }
        onMain { [weak self] in
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            do { try data.write(to: file) } catch { return call.reject(error.localizedDescription) }
            self?.bridge?.viewController?.present(UIActivityViewController(activityItems: [file], applicationActivities: nil), animated: true)
            call.resolve()
        }
    }

    @objc func sharedPhoto(_ call: CAPPluginCall) {
        call.resolve(ShareQueue.take().map { ["base64": $0.base64EncodedString()] } ?? [:])
    }

    @objc func foodScale(_ call: CAPPluginCall) {
        let on = call.getBool("on") ?? false
        onMain {
            if on { ScaleCentral.shared.startFood() } else { ScaleCentral.shared.stopFood() }
            // Nobody touches the screen while cooking.
            UIApplication.shared.isIdleTimerDisabled = on
            call.resolve()
        }
    }

    @objc func scan(_ call: CAPPluginCall) {
        let continuous = call.getBool("continuous") ?? false
        onMain { [weak self] in
            guard let host = self?.bridge?.viewController else { return call.reject("No screen") }
            Task { @MainActor in
                if let problem = await Scanner.problem() { return call.reject(problem) }
                host.present(Scanner(continuous: continuous) { self?.notifyListeners("code", data: ["code": $0]) } onClose: { call.resolve() }, animated: true)
            }
        }
    }

    @objc func open(_ call: CAPPluginCall) {
        let screen = call.getString("screen").flatMap(Screen.init(rawValue:))
        onMain {
            guard let screen else { return call.reject("No such screen") }
            AppModel.shared.open(screen)
            call.resolve()
        }
    }

    @objc func haptic(_ call: CAPPluginCall) {
        let kind = call.getString("kind")
        onMain {
            UINotificationFeedbackGenerator().notificationOccurred(kind == "warning" ? .warning : .success)
            call.resolve()
        }
    }
}
