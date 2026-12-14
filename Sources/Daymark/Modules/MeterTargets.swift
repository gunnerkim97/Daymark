import SwiftUI
import DaymarkCore

struct MeterTargets: View {
    @EnvironmentObject private var model: Workspace
    let runs: [AgentRun]
    @State private var editor: MeterEditorState?
    @State private var removing: MeterTarget?

    var body: some View {
        let profiles = model.items(AgentProfile.self)
        let targets = model.items(MeterTarget.self)
        let taken = Set(targets.map(\.id))
        let available = profiles.filter { !taken.contains($0.id) }
        let connections = Dictionary(uniqueKeysWithValues: profiles.map { ($0.id, $0) })
        let byProfile = Dictionary(grouping: runs, by: \.profileID)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Personal targets").font(.system(size: 15, weight: .semibold))
                Spacer()
                if profiles.isEmpty {
                    Button("Connections", systemImage: "plus") { model.go(.agents, section: .connections) }
                } else if !available.isEmpty {
                    Button("Set target", systemImage: "plus") { editor = MeterEditorState(profiles: available) }
                }
            }
            if targets.isEmpty {
                Text(profiles.isEmpty ? "Add a connection to track a personal target." : "Choose a connection and track runs, tokens or estimated USD over 7 or 30 days.")
                    .fixedSize(horizontal: false, vertical: true)
            }
            ForEach(targets) { target in
                Divider()
                row(target, profile: connections[target.id],
                    progress: target.progress(in: byProfile[target.id] ?? [], now: model.now))
            }
            Text("Each target covers its own period across all filters. Targets never block a run or change provider limits.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
        }.panel()
        .sheet(item: $editor) { selection in MeterEditor(selection: selection) }
        .alert("Remove this personal target?", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing) { target in
            Button("Cancel", role: .cancel) {}
            Button("Remove", role: .destructive) { model.write { try target.remove(from: $0) } }
        } message: { _ in Text("The connection, run history and usage measurements will stay in Daymark.") }
    }

    private func progressText(_ target: MeterTarget, _ progress: MeterProgress) -> String {
        let amount = "\(target.metric.display(progress.value)) / \(target.metric.display(target.limit))"
        return target.metric == .estimatedUSD ? "Est. \(amount) USD" : "\(amount) \(target.metric.title.lowercased())"
    }

    private func row(_ target: MeterTarget, profile: AgentProfile?, progress: MeterProgress) -> some View {
        let fraction = progress.fraction
        let over = (fraction ?? 0) > 1
        let tint: Color = over ? .coral : .brand
        let label = profile?.name ?? "Removed connection"
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(label).fontWeight(.semibold).lineLimit(1).help(label)
                if let profile {
                    let route = MeterRoute(profile.provider)
                    InfoTag(label == profile.provider.label ? route.title : profile.provider.label,
                            symbol: route.symbol, color: route.tint, dense: true)
                }
                Spacer(minLength: 4)
                if let profile {
                    IconButton("Edit target for \(label)", "pencil") {
                        editor = MeterEditorState(profiles: [profile], original: target)
                    }
                }
                IconButton("Remove target for \(label)", "trash") { removing = target }
            }
            HStack {
                Text("Last \(target.window.rawValue) days").foregroundStyle(.mutedInk)
                if over { InfoTag("Over target", symbol: "exclamationmark.circle", color: .coral, dense: true) }
                else if fraction == 1 { InfoTag("Target reached", symbol: "flag", color: .brand, dense: true) }
                Spacer(minLength: 4)
                Text(progressText(target, progress))
                    .monospacedDigit().fontWeight(.medium).foregroundStyle(tint)
                    .lineLimit(1).minimumScaleFactor(0.7)
            }
            if let fraction {
                GeometryReader { proxy in
                    Capsule().fill(.wash)
                    Capsule().fill(tint).frame(width: proxy.size.width * CGFloat(min(fraction, 1)))
                }
                .frame(height: 6)
                .accessibilityElement()
                .accessibilityLabel("\(label) personal target")
                .accessibilityValue(fraction.formatted(.percent.precision(.fractionLength(0...1))))
            }
            if progress.incomplete || progress.runs == 0 {
                Text(progress.runs == 0 ? "No runs in this period" : progress.reported == 0 ? "No measurements reported for this target." : "\(progress.reported) of \(progress.runs) runs reported this measurement.")
                    .font(.system(size: 12)).foregroundStyle(progress.runs == 0 ? Color.mutedInk : .amber)
            }
        }
    }
}

private struct MeterEditorState: Identifiable {
    let id = UUID()
    let profiles: [AgentProfile]
    var original: MeterTarget?
}

private struct MeterEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let selection: MeterEditorState
    @State private var profileID: UUID
    @State private var window: MeterWindow
    @State private var metric: MeterMetric
    @State private var amount: String
    @State private var error: String?

    init(selection: MeterEditorState) {
        self.selection = selection
        _profileID = State(initialValue: selection.profiles[0].id)
        _window = State(initialValue: selection.original?.window ?? .week)
        _metric = State(initialValue: selection.original?.metric ?? .runs)
        _amount = State(initialValue: selection.original?.limit.formatted(.number.grouping(.never).precision(.fractionLength(0...4))) ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text(selection.original == nil ? "Set a personal target" : "Edit personal target")
                .font(.system(size: 19, weight: .semibold))
            Form {
                Picker("Connection", selection: $profileID) {
                    ForEach(selection.profiles) { profile in Text(profile.name).tag(profile.id) }
                }.disabled(selection.original != nil)
                if let profile = selection.profiles.first(where: { $0.id == profileID }) {
                    LabeledContent("Provider", value: profile.provider.label)
                    LabeledContent("Model", value: profile.modelLabel).lineLimit(2)
                }
                Picker("Period", selection: $window) {
                    ForEach(MeterWindow.allCases, id: \.self) { Text("Last \($0.rawValue) days").tag($0) }
                }.pickerStyle(.segmented)
                Picker("Measure", selection: $metric) {
                    ForEach(MeterMetric.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented)
                TextField(metric.title, text: $amount, prompt: Text(metric == .estimatedUSD ? "10" : metric == .runs ? "30" : "100000"))
                    .monospacedDigit()
            }
            Text(explanation).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let error {
                Text(error).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save target") { save() }.keyboardShortcut(.defaultAction).disabled(amount.isEmpty)
            }
        }.padding(24).frame(width: 440)
    }

    private var explanation: String {
        switch metric {
        case .runs: return "Count every Daymark run when it’s created, including failed and cancelled runs. One run can make several requests."
        case .tokens: return "Count input plus output on runs that reported both. Input already includes cache reads and writes."
        case .estimatedUSD: return "Use saved rates and reported estimates only. Your provider determines plan charges and quotas."
        }
    }

    private func save() {
        do {
            let normalized = amount.trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: Locale.current.decimalSeparator ?? ".", with: ".")
            guard normalized.allSatisfy({ $0.isNumber || $0 == "." }), let value = Double(normalized),
                  normalized.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0 <= 4 else {
                throw DaymarkError("Enter a number without thousands separators and with up to four decimal places.")
            }
            let target = try MeterTarget(profileID: profileID, window: window, metric: metric, limit: value)
            try target.save(in: model.db, replacing: selection.original)
            model.reload()
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}
