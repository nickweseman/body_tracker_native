import AVFoundation
import BodyCore
import SwiftUI

/// Records a sentence, lets the server write it down, and logs it after a look. Typing works too, also offline.
struct VoiceView: View {
    @EnvironmentObject private var app: AppModel
    @StateObject private var recorder = Recorder()
    @State private var text = ""
    @State private var date = Hub.today
    @State private var asksDay = false
    /// When day and meal were last worked out.
    @State private var openedAt = Date.distantPast
    @Environment(\.scenePhase) private var phase
    @State private var slot: UUID?
    @State private var isWorking = false
    @State private var problem: String?
    @State private var logged: Outbox.Row?
    @FocusState private var isTyping: Bool

    private struct Audio: Encodable { var audioBase64: String; var mimeType = "audio/mp4" }
    private struct Transcript: Decodable { var transcript: String }

    var body: some View {
        Form {
            if let logged {
                result(logged)
            } else {
                Section {
                    VStack(spacing: 14) {
                        Button { toggle() } label: {
                            Image(systemName: recorder.isRecording ? "stop.fill" : "mic.fill").font(.system(size: 38))
                                .frame(width: 96, height: 96)
                                .background(recorder.isRecording ? Color.red : Theme.accent, in: .circle)
                                .foregroundStyle(.black)
                                .scaleEffect(1 + recorder.level * 0.15)
                        }
                        .buttonStyle(.plain).disabled(isWorking)
                        .accessibilityLabel(recorder.isRecording ? "Stop" : "Record")
                        Text(recorder.isRecording ? "Say what you ate. Tap when done." : isWorking ? "Writing it down…" : "Tap to speak, or type below")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12)
                }
                Section {
                    TextField("Two eggs and a banana", text: $text, axis: .vertical).lineLimit(2...6).focused($isTyping).accessibilityIdentifier("voice-text")
                    if asksDay {
                        Picker("Day", selection: $date) {
                            Text("Yesterday").tag(Day.adding(-1, to: Hub.today))
                            Text("Today").tag(Hub.today)
                        }
                        .pickerStyle(.segmented)
                    }
                    Picker("Meal", selection: $slot) {
                        ForEach(app.snapshot?.slots ?? []) { Text($0.name).tag(Optional($0.id)) }
                    }
                    Button { log() } label: { HStack { Text("Log it"); if isWorking { Spacer(); ProgressView() } } }
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking || recorder.isRecording)
                    Problem(text: problem)
                    if problem != nil, recorder.file != nil, text.isEmpty { Button("Try writing it down again") { transcribe() } }
                } footer: { Text("Foods you already have are logged at once. A new food waits for your approval on Today.") }
            }
        }
        .navigationTitle("Voice log")
        .onAppear {
            assign()
            if logged == nil, text.isEmpty, !recorder.isRecording { start() }
        }
        .onDisappear { recorder.stop() }
        // Left open and come back to later: it is another meal by now, maybe another day.
        .onChange(of: phase) { if phase == .active, Date.now.timeIntervalSince(openedAt) > 1800 { assign() } }
    }

    private func assign() {
        openedAt = .now
        let when = MealTime.assign(at: .now, slots: app.snapshot?.slots ?? [])
        (date, slot, asksDay) = (when.date, when.slot, when.asks)
    }

    @ViewBuilder private func result(_ row: Outbox.Row) -> some View {
        Section {
            switch row.state {
            case .done:
                Label(row.message ?? "Logged", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.accent)
                if let count = app.snapshot?.pendingApprovals, count > 0 {
                    Text("\(count) new \(count == 1 ? "food waits" : "foods wait") for your approval on Today.")
                }
                Button("Undo") { app.undo(row.id); logged = nil }
            case .waiting: Label("Saved. It will be logged when the server answers.", systemImage: "clock")
            default: Problem(text: row.message ?? "Not logged")
            }
            Button("Log something else") { logged = nil; text = ""; start() }
        }
    }

    private func toggle() {
        if recorder.isRecording {
            recorder.stop()
            transcribe()
        } else { start() }
    }

    private func start() {
        problem = nil
        isTyping = false
        Task { problem = await recorder.start() }
    }

    private func transcribe() {
        guard let file = recorder.file, let audio = try? Data(contentsOf: file) else { return }
        isWorking = true
        problem = nil
        Task {
            defer { isWorking = false }
            do {
                let (data, answer) = try await Server.ui("POST", "/api/log/voice/transcribe", body: JSONEncoder().encode(Audio(audioBase64: audio.base64EncodedString())))
                guard answer.statusCode == 200, let heard = try? JSONDecoder().decode(Transcript.self, from: data).transcript else {
                    problem = "The server could not write it down (\(answer.statusCode)). Try again, or type it."
                    return
                }
                text = [text, heard].filter { !$0.isEmpty }.joined(separator: " ")
                recorder.discard()
            } catch { problem = "The server did not answer. Your recording is kept until you close this; you can also type it." }
        }
    }

    private func log() {
        isTyping = false
        isWorking = true
        Task {
            defer { isWorking = false }
            let row = await app.logNow(Event(.voice(text.trimmingCharacters(in: .whitespacesAndNewlines)), date: date, slot: slot))
            if row?.state == .refused {
                problem = row?.message
                if let row { app.dismiss(row.id) } // shown here, and the words are still in the field
            } else if let row {
                logged = row
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            } else { problem = app.syncProblem }
        }
    }
}

@MainActor
private final class Recorder: ObservableObject {
    @Published private(set) var isRecording = false
    @Published private(set) var level: CGFloat = 0
    private(set) var file: URL?
    private var recorder: AVAudioRecorder?
    private var meter: Task<Void, Never>?

    /// nil when it runs, else why not.
    func start() async -> String? {
        guard await AVAudioApplication.requestRecordPermission() else { return "The microphone is not allowed for Body Tracker. Allow it in Settings, or type." }
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .spokenAudio)
            try session.setActive(true)
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("voice.m4a")
            let recorder = try AVAudioRecorder(url: url, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record(forDuration: 120) else { return "The microphone is in use." }
            self.recorder = recorder
            file = url
            isRecording = true
            meter = Task { [weak self] in
                while !Task.isCancelled, let self, let recorder = self.recorder {
                    recorder.updateMeters()
                    self.level = CGFloat(max(0, min(1, (recorder.averagePower(forChannel: 0) + 50) / 50)))
                    if !recorder.isRecording { self.stop() }
                    try? await Task.sleep(for: .milliseconds(100))
                }
            }
            return nil
        } catch { return "Recording did not start: \(error.localizedDescription)" }
    }

    func stop() {
        guard isRecording else { return }
        meter?.cancel()
        recorder?.stop()
        recorder = nil
        isRecording = false
        level = 0
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func discard() {
        if let file { try? FileManager.default.removeItem(at: file) }
        file = nil
    }
}
