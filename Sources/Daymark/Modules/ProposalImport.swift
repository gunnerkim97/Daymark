import DaymarkCore
import SwiftUI

struct ProposalImportSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Workspace
    let completion: (ChangeProposal) -> Void
    @State private var text = ""
    @State private var preview: ChangeProposal?
    @State private var problem: String?
    @State private var busy = false

    var body: some View {
        let enabled = model.enabled(.proposals)
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .firstTextBaseline) {
                Text("Paste a proposal").font(.title2.bold())
                Spacer()
                if model.enabled(.agents) { recentRuns }
                Button("Try example") { replace(ProposalPacket.example(day: model.now)) }
                    .disabled(!text.isEmpty).help("Start with a sample that creates two linked tasks")
            }
            if let preview {
                if !enabled || preview.missingModule(in: model) != nil {
                    ProposalBanner(message: "A required module is off. Verify your module settings first.")
                } else {
                    details(preview)
                }
            } else {
                Text("Paste one JSON object. Checking a draft runs locally without saving or contacting an agent.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $text).font(.system(.callout, design: .monospaced))
                    .disableAutocorrection(true).scrollContentBackground(.hidden)
                    .padding(9).background(.paper, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                    .accessibilityLabel("Proposal JSON")
                    .disabled(busy)
                HStack {
                    Button("Clear") { replace("") }.disabled(text.isEmpty || busy).buttonStyle(.link)
                    Spacer()
                    Text("\(text.utf8.count.formatted()) of \(ProposalPacket.byteLimit.formatted()) bytes")
                        .font(.caption).foregroundStyle(.mutedInk).monospacedDigit()
                }
            }
            if let problem { ProposalBanner(message: problem) }
            Divider()
            HStack(spacing: 10) {
                if busy { ProgressView().controlSize(.small) }
                if preview != nil { Button("Back to JSON") { replace(text) }.disabled(busy) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction).disabled(busy)
                if let preview {
                    let exists = model.item(ChangeProposal.self, id: preview.id) != nil
                    Button(exists ? "Open existing" : "Save for review") { check(save: true) }
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || !enabled || preview.missingModule(in: model) != nil || problem != nil)
                } else {
                    Button("Check draft") { check(save: false) }.buttonStyle(.borderedProminent)
                        .disabled(busy || !enabled || text.isEmpty)
                }
            }
        }
        .padding(22).frame(width: 520, height: 490, alignment: .topLeading)
        .interactiveDismissDisabled(busy)
    }

    /// Use one explicitly chosen local run. Never parse every agent answer
    /// on page load or give the claimed author an identity checkmark.
    @ViewBuilder private var recentRuns: some View {
        let runs = model.items(AgentRun.self).filter {
            $0.status == .completed && !$0.output.isEmpty && $0.output.utf8.count <= ProposalPacket.byteLimit
        }.sorted { $0.updatedAt > $1.updatedAt }.prefix(20)
        if !runs.isEmpty {
            Menu("From run") {
                ForEach(Array(runs)) { run in
                    Button { replace(run.output) } label: { Text(verbatim: run.title) }
                }
            }.fixedSize().disabled(!text.isEmpty || busy)
                .help("Bring in one completed answer from Agents. Clear the editor before choosing another.")
        }
    }

    private func details(_ value: ChangeProposal) -> some View {
        let exists = model.item(ChangeProposal.self, id: value.id) != nil
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: value.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                ProposalIdentity(value: value)
                Text(verbatim: value.reason).fixedSize(horizontal: false, vertical: true)
                ProposalCounts(rows: value.rows)
                if exists {
                    Label("This request is already saved. It will open without creating a copy.", systemImage: "info.circle")
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Label("Saving keeps this draft, comparisons and note excerpts in your local database and full backups. You choose what to apply later.",
                          systemImage: "lock")
                        .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
                }
                ForEach(value.rows) { row in
                    VStack(alignment: .leading, spacing: 6) {
                        InfoTag(row.operation.title, symbol: row.operation.symbol, color: row.operation.color, dense: true)
                        Text(verbatim: row.title).fixedSize(horizontal: false, vertical: true)
                        ProposalDiff(value: value, row: row)
                    }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
                }
            }.padding(1)
        }
    }

    private func replace(_ value: String) {
        text = value
        problem = nil
        preview = nil
    }

    private func check(save: Bool) {
        guard !busy, model.enabled(.proposals) else { return }
        if save, preview?.missingModule(in: model) != nil { return }
        let input = text
        let service = ProposalService(database: model.db)
        busy = true
        problem = nil
        Task {
            defer { busy = false }
            do {
                let item = try await Task.detached(priority: .userInitiated) {
                    let draft = try ProposalPacket.decode(Data(input.utf8))
                    return save ? try service.submit(draft) : try service.preview(draft)
                }.value
                if save {
                    model.reload()
                    completion(item)
                    dismiss()
                } else {
                    preview = item
                }
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

struct ProposalGuide: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Working with proposals").font(.title2.bold())
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    section("Connect a trusted agent", icon: "cable.connector") {
                        Text("Use Daymark’s local MCP server with draft access. Set DAYMARK_DATABASE to the same workspace if you use a custom database.")
                        command("daymarkctl mcp --propose")
                        Text("This grants workspace reads and draft submission. Only enable it for an agent you trust with those records. Omit --propose for read-only access.")
                        command("daymark_proposal_preview\ndaymark_proposal_submit")
                    }
                    section("Try it without a connection", icon: "doc.on.clipboard") {
                        Text("Choose Paste proposal, then Try example. You can also paste an agent’s JSON answer or pick a recent completed run. The CLI accepts a draft on standard input.")
                        command("daymarkctl proposal preview --json -\ndaymarkctl proposal submit --json -")
                    }
                    section("Review the full change", icon: "checklist") {
                        Text("Treat every sender name as unverified. Check each before and after value. Choose a project, linked tasks or a paragraph to append to a plain note. Only the desktop confirmation applies the group.")
                        Text("Uncheck a prerequisite to see its dependents. Review also flags overlapping Daymark tasks. It doesn’t check external calendars.")
                    }
                    section("Keep decisions private", icon: "lock") {
                        Text("Drafts and receipts include comparisons and short note excerpts. Full database backups include them. Portable exports omit them. Approved tasks, projects and notes export normally.")
                        Text("Undo is available while affected records are unchanged and no new links point to created items. Remove a receipt in History to erase the local copy and give up undo. Older backups stay intact.")
                    }
                }.padding(1)
            }
            HStack { Spacer(); Button("Done") { dismiss() }.keyboardShortcut(.cancelAction) }
        }.padding(22).frame(width: 520, height: 490)
    }

    private func section<Content: View>(_ label: String, icon: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(label, systemImage: icon).font(.headline).foregroundStyle(.iris)
            content().fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }

    private func command(_ value: String) -> some View {
        Text(verbatim: value).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            .padding(9).frame(maxWidth: .infinity, alignment: .leading)
            .background(.wash, in: RoundedRectangle(cornerRadius: 8))
    }
}
