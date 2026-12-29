import SwiftUI

/// Shown until this iPhone is connected to the server. One link to paste, nothing to type.
struct PairView: View {
    @State private var link = ""
    @State private var problem: String?
    @State private var isWorking = false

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
                        .buttonStyle(.borderedProminent).disabled(link.isEmpty || isWorking)
                }
                .controlSize(.large)
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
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
        Task {
            do { try await AppModel.shared.pair(link) } catch { problem = error.localizedDescription }
            isWorking = false
        }
    }
}
