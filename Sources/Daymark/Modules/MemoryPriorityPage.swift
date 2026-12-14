import SwiftUI
import DaymarkCore

/// A local rehearsal. The editor never saves a prompt, dispatches an agent
/// or makes an embedding server request. Each proposal uses a fixed pool.
struct MemoryPriorityPage: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var shelf: MemoryShelf
    @EnvironmentObject private var desk: MemoryDesk
    let target: MemoryDesk.PriorityTarget
    @State private var query = ""
    @State private var budget: MemoryBudget = .normal
    @State private var trial: MemoryPriorityTrial?
    @State private var revision: String?
    @State private var request = UUID()
    @State private var loading = false
    @State private var saving = false
    @State private var error: String?
    @State private var saved = false
    @State private var action: Pending?
    @State private var showDetails = false
    @State private var reviewing: MemoryFact?

    private enum Pending { case back, replace, clear }
    private var key: String { "\(target.project)-\(model.revision)-\(shelf.revision)" }
    private var current: MemoryPriorityTrial? { revision == key ? trial : nil }
    private var pending: Bool {
        guard let current else { return false }
        return current.query != query.trimmingCharacters(in: .whitespacesAndNewlines) || budget != current.budget
    }
    private var busy: Bool { loading || saving }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                IconButton("Back to agent history", "chevron.left") {
                    if current?.modified == true { action = .back } else { desk.priorities = nil }
                }.disabled(saving)
                Text("Briefing priorities").font(.title3.weight(.semibold))
                Spacer(minLength: 4)
                if let current {
                    Text(verbatim: current.title).lineLimit(1).help(current.title)
                        .foregroundStyle(.memoryInk).font(.callout)
                }
            }
            form
            if let error { MemoryNotice(error) }
            if let current {
                if saved {
                    Label("Saved for future briefings in this project.", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.tide).font(.callout.weight(.medium))
                }
                summary(current)
                MemoryPriorityRows(trial: current, inspect: { reviewing = $0 }) { id, priority in
                    change { try $0.set(priority, for: id) }
                }.id(current.id).disabled(busy)
            }
            if loading {
                ProgressView("Checking approved sources").frame(maxWidth: .infinity, minHeight: 115)
            }
        }
        .onChange(of: key) {
            guard !saving else { return }
            if trial != nil {
                trial = nil
                reviewing = nil
                saved = false
                error = "Sources or settings changed. Run a new preview before saving."
            }
        }
        .task(id: current?.nextTransition) {
            guard let date = current?.nextTransition else { return }
            do {
                while date > Date() {
                    try await Task.sleep(for: .seconds(min(300, max(0.05, date.timeIntervalSinceNow))))
                }
                try Task.checkCancellation()
                trial = nil
                reviewing = nil
                error = "A claim’s validity changed. Preview the current evidence again."
            } catch {}
        }
        .task(id: request) { await run(request) }
        .sheet(item: $reviewing) { fact in
            MemoryInspector(id: fact.id).frame(width: 536, height: 485)
                .environmentObject(model).environmentObject(desk).environmentObject(shelf)
        }
        .confirmationDialog(action == .clear ? "Reset all project priorities?" : "Discard your unsaved choices?",
                            isPresented: Binding(get: { action != nil }, set: { if !$0 { action = nil } }),
                            presenting: action) { intent in
            switch intent {
            case .replace: Button("Discard and preview", role: .destructive) { request = UUID() }
            case .back: Button("Discard choices", role: .destructive) { desk.priorities = nil }
            case .clear: Button("Reset in preview", role: .destructive) { change { try $0.clear() } }
            }
        } message: { intent in
            Text(intent == .clear ? "This changes the preview. Save to remove the choices from this project." :
                    "Saved priorities stay in place.")
        }
    }

    private var form: some View {
        VStack(alignment: .leading, spacing: 11) {
            TextField("Try a request, or leave blank for a project handoff", text: $query)
                .textFieldStyle(.roundedBorder).onSubmit { start() }
            ViewThatFits(in: .horizontal) {
                HStack { MemoryBudgetMenu(selection: $budget); Spacer(); previewButton }.fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 10) { MemoryBudgetMenu(selection: $budget); previewButton }
            }
            Text("Try a local session without a task. This preview stays out of agent history and sends nothing.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if query.utf8.count > 4_096 {
                MemoryNotice("Use at most 4,096 UTF-8 bytes.")
            } else if pending {
                Label("Your request changed. Preview again to update the comparison.", systemImage: "arrow.clockwise")
                    .foregroundStyle(.amber).font(.callout)
            }
        }.panel().disabled(busy)
    }

    private var previewButton: some View {
        Button("Preview", systemImage: "play") { start() }
            .keyboardShortcut(.return, modifiers: .command)
            .disabled(query.utf8.count > 4_096).fixedSize()
    }

    private func summary(_ value: MemoryPriorityTrial) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 7) {
                Text("Compare the briefing").font(.headline)
                Spacer(minLength: 0)
                Button("Undo edits") { change { try $0.reset() } }.disabled(!value.modified || busy)
                Button("Save priorities") { save(value) }.buttonStyle(.borderedProminent)
                    .disabled(!value.modified || pending || busy)
            }
            TagFlow {
                InfoTag(value.model ?? "Text and links", color: .memoryInk)
                InfoTag("\(value.choices.count) of 64 choices", color: .iris)
                if value.moved > 0 { InfoTag("\(value.moved) positions changed", color: .tide) }
                if value.stale > 0 { InfoTag("\(value.stale) expired", color: .amber) }
            }
            if let fallback = value.fallback {
                Text(verbatim: fallback).font(.callout).foregroundStyle(.mutedInk)
            }
            HStack(spacing: 12) {
                budgetLine("Standard", value.standardTokens, value.budget.rawValue, color: .mutedInk)
                Divider().frame(height: 31)
                budgetLine("With priorities", value.proposedTokens, value.budget.rawValue, color: .memoryInk)
            }
            if value.stale > 0 {
                Text("Some choices no longer match the evidence or access settings. Saving drops those choices.")
                    .fixedSize(horizontal: false, vertical: true).font(.callout).foregroundStyle(.amber)
            }
            Text("A choice changes the order of eligible claims in this project’s future sessions. Authorized tools can see the effect and the ranking reason. Review status and access stay the same.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 10) {
                Button(showDetails ? "Hide exact text" : "Compare exact text") { showDetails.toggle() }
                    .buttonStyle(.link)
                Spacer()
                if !value.choices.isEmpty || value.stale > 0 {
                    Button("Reset project…") { action = .clear }.disabled(busy)
                }
            }
            if showDetails {
                exact("Standard", value.standardContext)
                exact("With priorities", value.proposedContext)
            }
        }.panel()
    }

    private func exact(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.headline)
            Text(verbatim: text.isEmpty ? "No matching claims." : text)
                .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func budgetLine(_ title: String, _ tokens: Int, _ limit: Int, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.callout.weight(.medium))
            ProgressView(value: Double(tokens), total: Double(limit)).tint(color)
            Text("\(tokens.formatted()) of \(limit.formatted()) est. tokens")
                .font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func start() {
        guard !busy, query.utf8.count <= 4_096 else { return }
        saved = false
        if current?.modified == true { action = .replace } else { request = UUID() }
    }

    private func change(_ update: (inout MemoryPriorityTrial) throws -> Void) {
        guard var draft = current, !busy else { return }
        do {
            try update(&draft)
            trial = draft
            saved = false
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    private func run(_ id: UUID) async {
        loading = true
        let before = key
        defer { if id == request { loading = false } }
        error = nil
        trial = nil
        showDetails = false
        let project = target.project, prompt = query, span = budget, receipt = target.receipt
        do {
            let result = try await model.memoryJob {
                try await $0.tryPriorities(project: project, query: prompt, budget: span, receipt: receipt)
            }
            guard id == request, !Task.isCancelled else { return }
            guard key == before else {
                error = "Sources changed. Try the preview again."
                return
            }
            query = result.query
            revision = before
            trial = result
        } catch {
            if id == request && !Task.isCancelled { self.error = error.localizedDescription }
        }
    }

    private func save(_ draft: MemoryPriorityTrial) {
        guard !busy, current?.id == draft.id, draft.modified, !pending else { return }
        saving = true
        error = nil
        Task {
            defer { saving = false }
            do {
                try await model.memoryJob { try $0.savePriorities(draft) }
                trial = nil
                saved = true
                model.reload()
                for _ in 0..<200 {
                    if !shelf.updating || shelf.overview != nil { break }
                    try? await Task.sleep(for: .milliseconds(50))
                }
                request = UUID()
            } catch {
                trial = nil
                self.error = error.localizedDescription
            }
        }
    }
}
