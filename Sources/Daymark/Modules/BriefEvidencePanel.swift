import DaymarkCore
import SwiftUI

/// Optional, single-project lookup. The selected query goes only to the
/// local engine. A result can select identical existing draft text. This
/// view cannot save a link, verification, receipt, quote or agent message.
struct BriefEvidencePanel: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var shelf: MemoryShelf
    let reading: BriefReading
    let item: BriefRequirement
    let select: (NSRange) -> Void
    @State private var expanded = false
    @State private var project: UUID?
    @State private var query = ""
    @State private var request: Request?
    @State private var output: BriefEvidence?
    @State private var version: Key?
    @State private var error: String?

    init(shelf: MemoryShelf, reading: BriefReading, item: BriefRequirement,
         project: UUID? = nil, select: @escaping (NSRange) -> Void) {
        self.shelf = shelf
        self.reading = reading
        self.item = item
        self.select = select
        _expanded = State(initialValue: project != nil)
        _project = State(initialValue: project)
    }

    private struct Key: Equatable {
        let workspace: Int
        let memory: Int64
        let policy: UUID?
        let disabled: Set<ModuleID>
        let review: UUID
        let project: UUID?
        let query: Data
        let active: Bool
    }

    private struct Request: Identifiable {
        let id = UUID()
        let existing: BriefEvidence?
        let range: NSRange?
    }

    private var key: Key {
        Key(workspace: model.revision, memory: shelf.revision, policy: model.memoryPolicy?.revision,
            disabled: model.prefs.disabled, review: reading.review.revision, project: project,
            query: Data(query.utf8), active: expanded)
    }

    private var current: BriefEvidence? {
        guard version == key, let output, output.expiry.map({ $0 > Date() }) ?? true else { return nil }
        return output
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 11) {
                BriefNotice("Search one project on this Mac. Only the query goes to local Memory. No server or agent receives it.")
                projectChoice
                TextField("Search terms", text: $query, axis: .vertical).textFieldStyle(.roundedBorder)
                    .lineLimit(1...3).accessibilityLabel("Local Memory query")
                HStack {
                    if shelf.updating && shelf.overview == nil {
                        ProgressView().controlSize(.small)
                        Text("Updating local Memory…").font(.callout).foregroundStyle(.mutedInk)
                    } else if request != nil {
                        ProgressView().controlSize(.small)
                        Button("Stop") { request = nil }
                    } else {
                        Button("Search project", systemImage: "magnifyingglass") {
                            error = nil
                            output = nil
                            version = nil
                            request = Request(existing: nil, range: nil)
                        }
                        .disabled(project == nil || query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .keyboardShortcut("f", modifiers: [.command, .option])
                    }
                }
                if let error { BriefNotice(error, color: .amber) }
                if let response = current {
                    if response.matches.isEmpty {
                        BriefNotice("No source passages found for this query.")
                    } else {
                        InfoTag(response.model ?? "Text and links", color: .memoryInk)
                        BriefNotice("These passages are for reference. Only wording already in the draft can be linked.")
                        ForEach(response.matches) { match in
                            Divider()
                            result(match, in: response)
                        }
                    }
                }
            }.padding(.top, 10)
        } label: {
            Label("Look in Memory", systemImage: "books.vertical").font(.headline)
        }
        .panel(padding: 14)
        .onAppear { query = item.text }
        .onChange(of: key) { previous, current in
            let interrupted = (request != nil || output != nil) && current.active &&
                previous.project == current.project && previous.query == current.query
            version = nil
            request = nil
            output = nil
            error = interrupted ? "The workspace changed. Search again for current passages." : nil
        }
        .task(id: request?.id) {
            if let request, let project { await search(request, project: project) }
        }
        .task(id: output?.expiry) {
            guard let expiry = output?.expiry else { return }
            do {
                while expiry > Date() {
                    try await Task.sleep(for: .seconds(min(60, max(0.05, expiry.timeIntervalSinceNow))))
                }
                try Task.checkCancellation()
                output = nil
                error = "A source changed. Search again."
            } catch { }
        }
    }

    private var projectChoice: some View {
        let exclusions = model.memoryPolicy?.exclusions ?? []
        let choices = model.projects.filter { !$0.archived && !exclusions.contains(.init($0)) }
        let choice = Binding<UUID?>(get: { choices.contains { $0.id == project } ? project : nil },
                                    set: { project = $0 })
        return Picker("Project", selection: choice) {
            Text("Choose project").tag(UUID?.none)
            ForEach(choices) { value in
                Text(verbatim: value.name + "   " + value.id.uuidString.prefix(6)).tag(Optional(value.id))
            }
        }.onChange(of: choices.map(\.id)) {
            if !choices.contains(where: { $0.id == project }) { project = nil }
        }
    }

    private func result(_ match: BriefEvidence.Match, in response: BriefEvidence) -> some View {
        let evidence = match.evidence
        return VStack(alignment: .leading, spacing: 7) {
            TagFlow {
                InfoTag(evidence.trust.label, color: evidence.trust.tint, dense: true)
                if evidence.trust != match.fact.trust {
                    InfoTag("Claim is " + match.fact.trust.label, color: match.fact.trust.tint, dense: true)
                }
                if match.conflicting { InfoTag("Conflict", color: .coral, dense: true) }
                if match.fact.negated { InfoTag("Negated", color: .coral, dense: true) }
                InfoTag(evidence.location, color: .mutedInk, dense: true)
            }
            Text(verbatim: evidence.title).fontWeight(.medium).lineLimit(2).help(evidence.title)
            Text(verbatim: evidence.quote).font(.callout).fixedSize(horizontal: false, vertical: true)
            switch match.position {
            case .absent:
                BriefNotice("No exact draft match.", symbol: "circle.dashed")
            case .repeated:
                BriefNotice("Repeated in the draft. Select the right occurrence yourself.", color: .amber)
            case .unique(let range):
                Button("Select in draft", systemImage: "text.magnifyingglass") {
                    request = Request(existing: response, range: range)
                }.disabled(request != nil)
            }
        }
    }

    private func search(_ work: Request, project: UUID) async {
        let before = key, terms = query, active = reading
        func valid() -> Bool { !Task.isCancelled && before == key && work.id == request?.id }
        defer { if work.id == request?.id { request = nil } }
        do {
            if let existing = work.existing, let range = work.range {
                try await model.memoryJob { try $0.validateBriefEvidence(existing, reading: active) }
                if valid() { select(range) }
            } else {
                let target = item.id
                let next = try await model.memoryJob {
                    try await $0.briefEvidence(active, requirement: target, query: terms, project: project)
                }
                guard valid() else { return }
                output = next
                version = before
            }
        } catch {
            guard valid() else { return }
            output = nil
            self.error = error.localizedDescription
        }
    }
}
