import BodyCore
import SwiftUI

struct HealthView: View {
    @ObservedObject private var health = HealthSync.shared
    @State private var day = Date.now
    @State private var rows: [HealthSync.Compared]?
    @State private var difference: Reconcile.Difference?
    @State private var problem: String?
    @State private var asksToAccept = false

    private static let uploads = [("steps", "Steps"), ("active_kcal", "Active energy"), ("sleep_min", "Sleep"), ("resting_hr", "Resting heart rate"), ("workout", "Workouts")]
    private static let optional: [(HealthType, String)] = [(.waist, "Waist"), (.sugar, "Sugar"), (.sodium, "Sodium")]

    var body: some View {
        List {
            if let reason = HealthSync.unavailableReason {
                Section { Label(reason, systemImage: "heart.slash").foregroundStyle(.orange) }
            } else {
                permissions
                writers
                state
                check
                choices
            }
        }
        .navigationTitle("Apple Health")
        .task {
            await health.refreshStatus()
            await health.run()
        }
    }

    private var permissions: some View {
        Section {
            Button { Task { await health.askToWrite() } } label: { step(1, "Allow writing food and weight", done: health.askedToWrite) }
            if health.askedToWrite {
                let refused = HealthType.standard.filter { !health.isWritable($0) }
                if !refused.isEmpty {
                    Text("Not allowed: \(refused.map(\.rawValue).joined(separator: ", ")). Change it in the Health app: your picture, Apps, Body Tracker.").font(.footnote).foregroundStyle(.orange)
                }
            }
            Button { Task { await health.askToRead() } } label: { step(2, "Allow reading activity and weight", done: health.askedToRead) }
        } header: { Text("Permission") } footer: {
            Text("Two separate questions from iOS. Turn on everything in each list. iOS never tells an app whether reading was refused.")
        }
    }

    private func step(_ n: Int, _ text: String, done: Bool) -> some View {
        HStack {
            Image(systemName: done ? "checkmark.circle.fill" : "\(n).circle").foregroundStyle(done ? Theme.accent : Color.secondary)
            Text(text).foregroundStyle(.primary)
            Spacer()
            if done { Text("Asked").font(.footnote).foregroundStyle(.secondary) }
        }
    }

    @ViewBuilder private var writers: some View {
        if let status = health.status {
            Section {
                switch status.writerState {
                case "writers_found":
                    Text("Other apps have written food or weight:")
                    ForEach(status.writers, id: \.self) { writer in
                        LabeledContent(writer.name, value: writer.types.joined(separator: ", "))
                    }
                case "none_found": Label("No other app has written food or weight.", systemImage: "checkmark")
                case "cannot_see": Text("Cannot tell. No data of other apps can be read, so another writer would not show up here. Allow reading first.").foregroundStyle(.orange)
                default: Text("Not checked yet. Allow reading first.").foregroundStyle(.secondary)
                }
                Toggle("Write to Apple Health", isOn: Binding(
                    get: { status.writesOn },
                    set: { on in
                        asksToAccept = on
                        guard !on else { return }
                        Task { await health.change(.init(healthWrites: false)) }
                    }
                )).disabled(!health.askedToWrite)
            } header: { Text("One writer") } footer: {
                Text("If another app also writes your food or weight, Health counts it twice. Only what you log from now on is written, never your old history.")
            }
            .confirmationDialog(question(status.writerState), isPresented: $asksToAccept, titleVisibility: .visible) {
                Button("Turn on writing") { Task { await health.change(.init(healthWrites: true, acceptedState: status.writerState)) } }
            }
            Section {
                checklist("vesync_nutrition_off", "Food writing off in VeSync")
                checklist("vesync_body_fat_bmi_off", "Body fat and BMI writing off in VeSync")
                checklist("vesync_weight_off", "Weight writing off in VeSync")
            } header: { Text("VeSync, when you switch over") } footer: {
                Text("These only remember what you did. Turn the writing off in the VeSync app itself. Until weight is off there, Health shows a weigh-in twice; Body Tracker counts it once.")
            }
        }
    }

    private func question(_ state: String) -> String {
        switch state {
        case "writers_found": "Other apps wrote food or weight. Turned off there, or fine to count twice?"
        case "none_found": "No other writer was found. Turn on writing?"
        default: "The app cannot see whether another app also writes. Turn on writing anyway?"
        }
    }

    private func checklist(_ key: String, _ title: String) -> some View {
        let done = health.status?.checklist[key]
        return Toggle(isOn: Binding(
            get: { done != nil && done != "" },
            set: { on in
                var list = health.status?.checklist ?? [:]
                list[key] = on ? Hub.today : ""
                Task { await health.change(.init(checklist: list)) }
            }
        )) {
            Text(title)
            if let done, !done.isEmpty { Text("Since \(done)") }
        }
    }

    private var state: some View {
        Section("State") {
            if let status = health.status {
                LabeledContent("Waiting to be written", value: "\(status.pending)")
                if let at = status.oldestPendingAt { LabeledContent("Oldest", value: when(at)) }
                Problem(text: status.pending > 0 ? status.lastError : nil)
            }
            if let last = health.lastRun { LabeledContent("Last run", value: when(last)) }
            Problem(text: health.problem)
            Button { Task { await health.run() } } label: { HStack { Text("Sync now"); if health.isRunning { Spacer(); ProgressView() } } }
        }
    }

    private var check: some View {
        Section {
            DatePicker("Day", selection: $day, in: ...Date.now, displayedComponents: .date)
            Button("Compare this day") {
                Task { do { rows = try await health.compare(Day.key(day)); problem = nil } catch { problem = error.localizedDescription } }
            }
            ForEach(rows ?? []) { row in
                HStack {
                    Image(systemName: row.matches ? "checkmark.circle.fill" : "xmark.circle").foregroundStyle(row.matches ? Theme.accent : .orange)
                    Text(row.id.capitalized)
                    Spacer()
                    Text("\(text(row.expected)) here · \(text(row.inHealth)) in Health").font(.footnote).monospacedDigit().foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(row.id) \(row.matches ? "matches" : "differs"), \(text(row.expected)) here, \(text(row.inHealth)) in Health")
            }
            Button("Compare the last 30 days entry by entry") {
                Task { do { difference = try await health.reconcile(); problem = nil } catch { problem = error.localizedDescription } }
            }
            if let difference {
                Text(difference.isClean ? "\(difference.matching) samples, all as they should be."
                    : "\(difference.matching) match, \(difference.missing.count) are missing in Health, \(difference.extra.count) should not be there.")
            }
            Problem(text: problem)
        } header: { Text("Check") } footer: { Text("Counts only what Body Tracker wrote. In the Health app, open Dietary Energy, then Data Sources, to see the same.") }
    }

    private func text(_ n: Double?) -> String { n.map { $0.formatted(.number.precision(.fractionLength(0...1))) } ?? "–" }

    private var choices: some View {
        Group {
            Section {
                ForEach(Self.optional, id: \.0) { type, title in
                    Toggle(title, isOn: Binding(
                        get: { health.status?.optionalWrites.contains(type.rawValue) ?? false },
                        set: { on in
                            var list = Set(health.status?.optionalWrites ?? [])
                            if on { list.insert(type.rawValue) } else { list.remove(type.rawValue) }
                            Task {
                                if on { await health.askToWrite(also: [type]) }
                                await health.change(.init(optionalWrites: list.sorted()))
                            }
                        }
                    ))
                }
            } header: { Text("Also write") } footer: { Text("Off unless you want them. Many foods have no sugar or sodium value, so those totals would be too low.") }
            Section {
                ForEach(Self.uploads, id: \.0) { type, title in
                    Toggle(title, isOn: Binding(
                        get: { !(health.status?.uploadVeto.contains(type) ?? false) },
                        set: { on in
                            var list = Set(health.status?.uploadVeto ?? [])
                            if on { list.remove(type) } else { list.insert(type) }
                            Task { await health.change(.init(uploadVeto: list.sorted())) }
                        }
                    ))
                }
            } header: { Text("Send to Body Tracker") } footer: { Text("For trends. Your AI connections can read them there. Activity never changes what you may eat.") }
        }
    }
}
