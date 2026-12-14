import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

private let sessionTools: [AgentProvider] = [.codex, .claude, .geminiCLI]

func sessionTint(_ provider: AgentProvider) -> Color {
    switch provider {
    case .codex: return .tide
    case .claude: return .amber
    default: return .iris
    }
}

struct UsageImportPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var job: Task<Void, Never>?
    @State private var review: UsageImportPlan?
    @State private var removal: [UsageImportRecord]?

    var body: some View {
        let records = model.items(UsageImportRecord.self)
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if records.isEmpty {
                    VStack(spacing: 15) {
                        EmptyPanel("Explore coding sessions", symbol: "chart.bar.doc.horizontal",
                                   message: "Compare token use by day and model family in the session files you choose.")
                        HStack(spacing: 7) {
                            ForEach(sessionTools, id: \.self) { tool in
                                InfoTag(tool.label, color: sessionTint(tool))
                            }
                        }
                        chooser
                    }.padding(.vertical, 10).panel()
                    UsageImportPrivacy()
                } else {
                    ModuleToolbar {
                        InfoTag("Files only", symbol: "doc.on.doc", color: .tide)
                        Text("Separate from Daymark runs").font(.system(size: 12)).foregroundStyle(.mutedInk)
                        Spacer(minLength: 0)
                        chooser
                        IconButton("Clear all imported usage", "trash") { removal = records }.disabled(job != nil)
                    }
                    UsageImportHistory(records: records, now: model.now)
                }
            }.padding(.bottom, 8)
        }
        .sheet(item: $review) { plan in
            UsageImportReview(plan: plan) {
                review = nil
                save("Session totals imported") { try plan.apply(to: model.db) }
            }
        }
        .alert("Clear all imported usage?", isPresented: .init(get: { removal != nil }, set: { if !$0 { removal = nil } }),
               presenting: removal) { records in
            Button("Clear imports", role: .destructive) {
                save("Imported usage cleared") { try UsageImportPlan.clear(records, in: model.db) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This removes all imported totals and duplicate checks for every tool and period. Your original files and Daymark runs stay intact.")
        }
        .onDisappear { job?.cancel() }
    }

    @ViewBuilder private var chooser: some View {
        if let job {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small).accessibilityLabel("Reading session files")
                Button("Cancel") { job.cancel() }.keyboardShortcut(.cancelAction)
            }
        } else {
            Button("Choose files…", systemImage: "folder", action: choose).buttonStyle(.borderedProminent)
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, UTType(filenameExtension: "jsonl") ?? .data]
        panel.canChooseDirectories = false
        panel.canDownloadUbiquitousContents = false
        panel.canResolveUbiquitousConflicts = false
        panel.allowsMultipleSelection = true
        panel.resolvesAliases = false
        panel.prompt = "Preview"
        panel.message = "Select up to 50 complete JSONL session files or Gemini CLI JSON recordings. Daymark reads them locally for a preview."
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        let existing = model.items(UsageImportRecord.self)
        job = Task { @MainActor in
            defer { job = nil }
            let worker = Task.detached(priority: .userInitiated) {
                try UsageImportPlan(files: urls, existing: existing)
            }
            do {
                let plan = try await withTaskCancellationHandler {
                    try await worker.value
                } onCancel: { worker.cancel() }
                try Task.checkCancellation()
                if model.enabled(.agents) { review = plan }
            } catch {
                if !Task.isCancelled { model.report(error) }
            }
        }
    }

    private func save(_ message: String, _ operation: () throws -> UsageImportUndo) {
        do {
            let undo = try operation()
            model.reload()
            model.toast(message) { [weak model] in
                model?.write { try undo.apply(to: $0) }
            }
        } catch { model.report(error) }
    }
}

private struct UsageImportPrivacy: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Saved on this Mac", systemImage: "lock.shield").font(.system(size: 14, weight: .semibold))
            Text("Daymark saves token totals by UTC day, tool and model family, plus hashed session and message IDs to detect duplicates.")
            Text("Prompts, answers, file paths and raw IDs stay out of the workspace. Daymark never contacts a provider during import.")
                .foregroundStyle(.mutedInk)
        }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}

struct UsageImportReview: View {
    @Environment(\.dismiss) private var dismiss
    let plan: UsageImportPlan
    let apply: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(plan.canApply ? "Review session totals" : "No new usage").font(.title3.weight(.semibold))
                Spacer()
                InfoTag(plan.fileCount == 1 ? "1 file" : "\(plan.fileCount) files", symbol: "doc.on.doc")
            }
            if plan.canApply {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Saved locally", systemImage: "lock.shield").fontWeight(.semibold)
                    Text("Token totals by UTC day, tool and model family. Hashed session and message IDs help detect duplicates.")
                    Text("No prompts, answers, paths or raw IDs are saved.")
                        .foregroundStyle(.mutedInk)
                }.font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    if plan.canApply {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack {
                                Fact(label: "New sessions", value: plan.added.formatted(), symbol: "plus.circle", color: .good)
                                Fact(label: "Updates", value: plan.updated.formatted(), symbol: "arrow.triangle.2.circlepath")
                                Fact(label: "Extra tokens", value: plan.changes.values.reduce(0, +).formatted(),
                                     symbol: "number", color: .iris)
                            }
                            Divider()
                            ForEach(sessionTools, id: \.self) { tool in
                                if let count = plan.changes[tool] {
                                    HStack {
                                        InfoTag(tool.label, color: sessionTint(tool))
                                        Spacer()
                                        Text("+\(count.formatted()) tokens").monospacedDigit()
                                    }
                                }
                            }
                        }.panel(padding: 14)
                    }
                    if !plan.skipped.isEmpty {
                        VStack(alignment: .leading, spacing: 9) {
                            Text("Files skipped").font(.system(size: 14, weight: .semibold))
                            ForEach(UsageImportIssue.allCases, id: \.self) { issue in
                                if let count = plan.skipped[issue] {
                                    HStack {
                                        Text(issue.description).fixedSize(horizontal: false, vertical: true)
                                        Spacer()
                                        Text(count.formatted()).fontWeight(.medium).monospacedDigit()
                                    }
                                }
                            }
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
                    }
                    if !plan.canApply {
                        Text("Choose a complete recording with measured usage. Daymark accepts JSONL up to 64 MiB per file, Gemini CLI JSON up to 16 MiB and selections up to 128 MiB in total.")
                            .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            HStack {
                if plan.canApply {
                    Text("Kept separate from Daymark runs and targets.")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button(plan.canApply ? "Cancel" : "Close") { dismiss() }.keyboardShortcut(.cancelAction)
                if plan.canApply {
                    Button("Import totals", action: apply).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
        }.padding(22).frame(width: 510, height: 490).background(.canvas)
    }
}

private extension UsageImportIssue {
    var description: String {
        switch self {
        case .duplicate: return "Already counted"
        case .older: return "Earlier or conflicting session copy"
        case .fork: return "Codex session with inherited history"
        case .overlap: return "Messages already present in another session"
        case .noUsage: return "No measured tokens"
        case .unavailable: return "Unreadable file or link"
        case .unsupported: return "Unrecognized session format"
        case .invalid: return "Invalid or inconsistent recording"
        case .tooLarge: return "File or selection exceeds the read limit"
        }
    }
}
