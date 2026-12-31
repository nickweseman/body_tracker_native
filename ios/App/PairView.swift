import SwiftUI

/// Shown until this iPhone is connected to the server.
/// Offers the standard pairing-link path alongside the existing-backend API token fallback path.
struct PairView: View {
    @State private var link = ""
    @State private var problem: String?
    @State private var isWorking = false

    @State private var serverAddress = ""
    @State private var apiToken = ""
    @State private var fallbackProblem: String?
    @State private var isFallbackWorking = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: "circle.dotted.and.circle").font(.system(size: 44)).foregroundStyle(Theme.accent)
                Text("Connect to Body Tracker").font(.title.bold())
                Text("On your computer or in Safari, open Body Tracker, then Settings, then “Pair an iPhone”. Copy the link and paste it here. It works once, for 10 minutes.")
                    .foregroundStyle(.secondary)
                TextField("https://…/#pair=…", text: $link, axis: .vertical)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .padding(12).background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
                    .accessibilityIdentifier("pairing-link")
                HStack {
                    PasteButton(payloadType: String.self) { strings in
                        let text = strings.first ?? ""
                        Task { @MainActor in
                            link = text
                            connect()
                        }
                    }
                    Spacer()
                    Button(action: connect) { if isWorking { ProgressView() } else { Text("Connect") } }
                        .buttonStyle(.borderedProminent).disabled(link.isEmpty || isWorking || isFallbackWorking)
                }
                .controlSize(.large)
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }

                Divider().padding(.vertical, 6)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Or connect with an existing API token").font(.headline)
                    Text("If your server does not show “Pair an iPhone” yet, enter your server address and paste an API token from Settings → Agent access.")
                        .font(.subheadline).foregroundStyle(.secondary)
                    TextField("https://your-server.example", text: $serverAddress)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                        .padding(12).background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
                        .accessibilityIdentifier("fallback-server")
                    SecureField("API token", text: $apiToken)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(12).background(.white.opacity(0.08), in: .rect(cornerRadius: 12))
                        .accessibilityIdentifier("fallback-token")
                    HStack {
                        PasteButton(payloadType: String.self) { strings in
                            let text = strings.first ?? ""
                            Task { @MainActor in
                                apiToken = text.trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                        }
                        Spacer()
                        Button(action: connectFallback) {
                            if isFallbackWorking { ProgressView() } else { Text("Connect with Token") }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(serverAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || apiToken.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || isWorking || isFallbackWorking)
                        .accessibilityIdentifier("fallback-connect")
                    }
                    .controlSize(.large)
                    if let fallbackProblem {
                        Label(fallbackProblem, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                            .accessibilityIdentifier("fallback-error")
                    }
                }

                if let waiting = try? Hub.outbox().count(.waiting), waiting > 0 {
                    Text("\(waiting) \(waiting == 1 ? "log is" : "logs are") still on this iPhone and will be sent after connecting.").font(.footnote).foregroundStyle(.secondary)
                }
                Text("Body Tracker \(Build.text)").font(.footnote).foregroundStyle(.tertiary)
            }
            .padding(24)
        }
    }

    private func connect() {
        guard !isWorking else { return }
        isWorking = true
        problem = nil
        fallbackProblem = nil
        Task {
            do { try await AppModel.shared.pair(link) } catch { problem = error.localizedDescription }
            isWorking = false
        }
    }

    private func connectFallback() {
        guard !isFallbackWorking else { return }
        isFallbackWorking = true
        problem = nil
        fallbackProblem = nil
        let targetServer = serverAddress
        let targetToken = apiToken
        Task {
            do {
                try await AppModel.shared.connectFallback(server: targetServer, token: targetToken)
                apiToken = ""
            } catch {
                fallbackProblem = error.localizedDescription
            }
            isFallbackWorking = false
        }
    }
}
