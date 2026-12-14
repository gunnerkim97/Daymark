import AppKit
import DaymarkCore
import SwiftUI
import UniformTypeIdentifiers

private struct TrialJSONPreview: NSViewRepresentable {
    let data: Data

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let text = scroll.documentView as? NSTextView {
            text.isEditable = false
            text.isRichText = false
            text.isSelectable = true
            text.isAutomaticLinkDetectionEnabled = false
            text.isAutomaticDataDetectionEnabled = false
            text.usesFindPanel = true
            text.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
            text.textContainerInset = NSSize(width: 9, height: 9)
            text.setAccessibilityLabel("Exact JSON")
            text.string = String(decoding: data, as: UTF8.self)
        }
        return scroll
    }

    func updateNSView(_ nsView: NSScrollView, context: Context) {}
}

struct TrialImportSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var ready: Packet?
    @State private var issue: String?
    @State private var busy = false
    @State private var checked = false
    @State private var json = false

    private struct Packet: Sendable {
        let plan: TrialPlan
        let preview: Data
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(ready == nil ? "Import supplied pairs" : "Review private copies").font(.title2.weight(.semibold))
                Spacer()
                if ready != nil {
                    Picker("Review format", selection: $json) {
                        Text("Fields").tag(false)
                        Text("JSON").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if let ready {
                Text("Review the title, candidate instructions, checks, inputs, expected behavior, replies and usage below. Saving adds a separate private draft. No requests or links are created.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if json { TrialJSONPreview(data: ready.preview) }
                else { TrialImportedFields(plan: ready.plan) }
                Toggle("I reviewed these fields and want to keep local copies.", isOn: $checked)
            } else {
                Text("Choose a local UTF-8 JSON file or paste a daymark.trial.v1 packet. Use Export JSON in a saved draft to get a blank harness. The limit is 1 MiB and 48 cases.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $text).font(.system(.body, design: .monospaced))
                    .accessibilityLabel("Pairs JSON").disabled(busy)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if ready == nil {
                    Button("Choose JSON…") { choose() }.disabled(busy)
                } else {
                    Button("Back") { ready = nil; checked = false; issue = nil }
                }
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let ready {
                    Button("Save draft") {
                        do {
                            try model.saveTrial(ready.plan, replacing: nil)
                            dismiss()
                        } catch { issue = error.localizedDescription }
                    }.disabled(!checked).keyboardShortcut(.defaultAction)
                } else {
                    Button("Review fields") { parse(nil) }.disabled(busy || text.isEmpty)
                        .keyboardShortcut(.defaultAction)
                }
            }
        }.padding(18).frame(width: 530, height: 462)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.message = "Choose a local JSON packet to review before saving."
        if panel.runModal() == .OK, let url = panel.url { parse(url) }
    }

    private func parse(_ url: URL?) {
        let input = text
        issue = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                ready = try await Task.detached(priority: .userInitiated) {
                    let plan: TrialPlan
                    if let url { plan = try TrialExchange.read(url) }
                    else {
                        guard input.utf8.count <= TrialExchange.limit else { throw DaymarkError("Keep JSON within 1 MiB.") }
                        plan = try TrialExchange.decode(Data(input.utf8))
                    }
                    return try Packet(plan: plan, preview: TrialExchange.review(plan))
                }.value
            } catch { issue = error.localizedDescription }
        }
    }
}

struct TrialImportedFields: View {
    let plan: TrialPlan

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                Text(verbatim: plan.title).font(.headline)
                ForEach(TrialArm.allCases, id: \.self) { arm in
                    VStack(alignment: .leading, spacing: 5) {
                        InfoTag(arm.label, color: .iris)
                        Text(verbatim: plan[arm].name).fontWeight(.medium)
                        if !plan[arm].instructions.isEmpty { Text(verbatim: plan[arm].instructions) }
                    }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                }
                Text("Checks").font(.headline)
                ForEach(plan.checks.indices, id: \.self) { i in
                    HStack {
                        Text(verbatim: plan.checks[i].question).frame(maxWidth: .infinity, alignment: .leading)
                        InfoTag(plan.checks[i].required ? "Required" : "Optional", color: .mutedInk, dense: true)
                    }
                }
                ForEach(Array(plan.cases.enumerated()), id: \.element.id) { index, row in
                    VStack(alignment: .leading, spacing: 9) {
                        Text("Case \(index + 1)").font(.headline)
                        Text(verbatim: row.input)
                        if let reference = row.expectation {
                            Text("Expected behavior").fontWeight(.medium)
                            Text(verbatim: reference)
                        }
                        ForEach(TrialArm.allCases, id: \.self) { arm in
                            Divider()
                            Text(arm.label).fontWeight(.medium).foregroundStyle(.iris)
                            switch row[arm]?.source {
                            case .supplied(let text, let usage):
                                Text(verbatim: text)
                                if let usage {
                                    measurement("Input tokens", usage.inputTokens?.formatted())
                                    measurement("Output tokens", usage.outputTokens?.formatted())
                                    measurement("Cached input tokens", usage.cachedInputTokens?.formatted())
                                    measurement("Cache writes", usage.cacheWriteTokens?.formatted())
                                    measurement("Estimated USD", usage.estimatedCostUSD.map { String($0) })
                                }
                            case .failed: InfoTag("Failed", color: .coral)
                            default: InfoTag("Missing", color: .amber)
                            }
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                }
            }.padding(3)
        }
    }

    @ViewBuilder private func measurement(_ label: String, _ value: String?) -> some View {
        if let value {
            HStack {
                Text(label)
                Spacer()
                Text(verbatim: value).monospacedDigit()
            }.font(.caption).foregroundStyle(.mutedInk)
        }
    }
}

struct TrialExportSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let report: TrialReport
    @State private var mode = TrialExchange.Export.template
    @State private var prepared: Prepared?
    @State private var issue: String?

    private struct Key: Equatable {
        let mode: TrialExchange.Export
        let revision: Int
    }
    private struct Prepared {
        let key: Key
        let data: Data
    }

    var body: some View {
        let key = Key(mode: mode, revision: model.revision)
        VStack(alignment: .leading, spacing: 11) {
            Text("Review JSON export").font(.title2.weight(.semibold))
            Picker("Contents", selection: $mode) {
                ForEach(TrialExchange.Export.allCases, id: \.self) { choice in
                    if choice != .results || report.trial.phase == .revealed {
                        Text(choice.title).tag(choice)
                    }
                }
            }.labelsHidden().pickerStyle(.segmented)
            Text(description).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let prepared, prepared.key == key {
                TrialJSONPreview(data: prepared.data).id(key.mode)
            } else {
                Spacer()
                if issue == nil { ProgressView().frame(maxWidth: .infinity) }
                Spacer()
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.coral) }
            HStack {
                Text("Readable text on disk").font(.caption).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save JSON…") {
                    if let prepared, prepared.key == key { save(prepared) }
                }.disabled(prepared?.key != key).keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 536, height: 476)
            .task(id: key) {
                prepared = nil
                issue = nil
                let service = model.trialService
                let trial = report.trial
                do {
                    let data = try await Task.detached(priority: .userInitiated) {
                        try TrialExchange.encode(key.mode, report: service.report(trial))
                    }.value
                    if !Task.isCancelled { prepared = Prepared(key: key, data: data) }
                } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
    }

    private var description: String {
        let base = "Includes names, instructions, checks, inputs and expected behavior. "
        switch mode {
        case .template: return base + "Answer slots contain only the tested input. No grades or run links."
        case .pairs: return base + "Adds supplied replies, failures and supplied usage. Linked runs are omitted. No grades."
        case .results: return base + "Adds outcomes, marks and reported usage. No answers or run links. Results cannot be imported."
        }
    }

    private func save(_ snapshot: Prepared) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "trial-\(snapshot.key.mode.rawValue).json"
        panel.message = "Choose a new name for this private trial export."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let current = try model.trialService.report(report.trial)
            guard try TrialExchange.encode(snapshot.key.mode, report: current) == snapshot.data else {
                throw DaymarkError("The trial or source access changed. Review the latest export first.")
            }
            try TrialExchange.write(snapshot.data, to: url)
            dismiss()
            model.toast("Trial JSON saved")
        } catch { issue = error.localizedDescription }
    }
}
