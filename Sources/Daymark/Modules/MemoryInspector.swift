import SwiftUI
import DaymarkCore

struct MemoryInspector: View {
    private enum Change: String, Identifiable {
        case forget, reject, confirm
        var id: String { rawValue }
        var label: String { rawValue.capitalized }
        var explanation: String {
            switch self {
            case .forget: "This hides the relationship after reindexing. Its words can still appear in a separate passage or another claim. To hide a whole record, use Exclude source on its citation. You cannot undo Forget here."
            case .reject: "The claim will leave current results and remain in the timeline. A new version of the evidence will need a separate review."
            case .confirm: "This marks the current version as confirmed by you. The original evidence and how it was extracted remain visible."
            }
        }
    }
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    @Environment(\.dismiss) private var dismiss
    let id: String
    @State private var fact: MemoryFact?
    @State private var evidence = [MemoryEvidence]()
    @State private var failure: String?
    @State private var busy = false
    @State private var choice: Change?
    @State private var exclusion: MemoryAccessChange?
    @State private var correction = false
    @State private var replacement = ""
    @State private var reason = ""
    @State private var alias: MemoryEntity?
    @State private var related: MemoryPanel?
    @State private var origins: MemoryFact?
    @State private var extraction: MemoryFact?
    @State private var offset = 0
    private let length = 6

    var body: some View {
        MemorySheetFrame("Evidence", busy: busy, error: failure) {
            if let fact {
                summary(fact)
                if correction { edit(fact) }
                else {
                    MemoryRelatedEntities(fact: fact) { entity in alias = entity }
                    Button("Compare dates", systemImage: "calendar.badge.clock") {
                        related = .intervals(fact.id, fact.validFrom ?? fact.validUntil ?? fact.updated)
                    }.help("Check for gaps and conflicting dates for this relationship")
                    citations(fact)
                    Button("Session briefings with this claim", systemImage: "clock.arrow.circlepath") {
                        related = .impact(fact.id)
                    }.help("See which retained session briefings selected this exact relationship")
                }
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 165)
            }
        } actions: {
            if let fact {
                if correction {
                    Button("Cancel edit") { correction = false }
                    Spacer()
                    Button("Save correction") { correct(fact) }
                        .disabled(replacement.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        .buttonStyle(.borderedProminent)
                } else {
                    Button("Forget…", role: .destructive) { choice = .forget }
                    Spacer()
                    if model.memoryPolicy?.providers.contains(.statements) == true {
                        Button("Correct…") { replacement = fact.object.name; correction = true }
                    }
                    if fact.trust != .rejected && fact.supersededBy == nil {
                        Button("Reject") { choice = .reject }
                    }
                    if fact.trust != .confirmed && fact.supersededBy == nil {
                        Button("Confirm") { choice = .confirm }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .alert("\(choice?.label ?? "Review") this claim?",
               isPresented: Binding(get: { choice != nil }, set: { if !$0 { choice = nil } }), presenting: choice) { decision in
            Button("Cancel", role: .cancel) {}
            Button(decision.label, role: decision == .confirm ? nil : .destructive) {
                if let fact { review(fact, decision) }
            }
        } message: { decision in Text(decision.explanation) }
        .task(id: "\(id)-\(model.revision)-\(shelf.revision)-\(offset)") { await load() }
        .modifier(MemoryAccessConfirmation(change: $exclusion, busy: $busy, error: $failure, completion: { dismiss() }))
        .sheet(item: $origins) { source in
            MemoryOriginSheet(fact: source).environmentObject(model)
        }
        .sheet(item: $extraction) { source in
            MemoryExtractionSheet(fact: source) {
                model.toast("Saved suggestions for review")
            }.environmentObject(model)
        }
        .sheet(item: $related) { panel in MemorySheet(panel: panel) }
        .sheet(item: $alias) { entity in
            if let fact { MemoryEntityForm(fact: fact, entity: entity).frame(width: 514, height: 456) }
        }
    }

    private func summary(_ fact: MemoryFact) -> some View {
        VStack(alignment: .leading, spacing: 11) {
            TagFlow {
                InfoTag(fact.category.title, symbol: fact.category.symbol, color: fact.category.color)
                InfoTag(fact.trust.label, color: fact.trust.tint)
                if let _ = fact.supersededBy { InfoTag("Replaced", color: .mutedInk) }
                else if !fact.active(at: Date()) && fact.trust != .rejected {
                    InfoTag((fact.validFrom ?? .distantPast) > Date() ? "Upcoming" : "Past", color: .mutedInk)
                }
            }
            Text(fact.statement).font(.system(size: 16, weight: .semibold)).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            if let project = fact.project, model.enabled(.projects), let name = model.projects.first(where: { $0.id == project })?.name {
                MemoryMeasurement("Project", name)
            }
            if let from = fact.validFrom { MemoryMeasurement("Effective from", from.formatted()) }
            if let until = fact.validUntil { MemoryMeasurement("Effective until", until.formatted()) }
            if let newer = fact.supersededBy {
                Button("View replacement", systemImage: "arrow.forward") { related = .fact(newer) }
            }
            DisclosureGroup("How this was recorded") {
                VStack(alignment: .leading, spacing: 8) {
                    MemoryMeasurement("Method", fact.method.memoryLabel)
                    MemoryMeasurement("Assigned confidence", fact.confidence.formatted(.percent))
                    MemoryMeasurement("Latest evidence", fact.updated.formatted())
                    Text("Confidence is a rule or reviewer assessment. It is not a measured probability.")
                        .font(.caption).foregroundStyle(.mutedInk)
                    Text(fact.id).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                }.padding(.top, 7)
            }.font(.callout)
        }.panel()
    }
    private func edit(_ fact: MemoryFact) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New value").font(.headline)
            TextField("Replacement", text: $replacement, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...5)
            TextField("Why did this change?", text: $reason, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(3...6)
            Text("Your statement takes effect now. The previous claim stays in the timeline and links to this correction.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func citations(_ fact: MemoryFact) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if fact.active(at: Date()), model.enabled(.agents),
               model.memoryPolicy?.providers.contains(.statements) == true {
                Button("Suggest relationships…", systemImage: "point.3.connected.trianglepath.dotted") {
                    extraction = fact
                }.help("Choose passages and review exactly what a model would receive")
            }
            HStack {
                Text("Supporting passages").font(.headline)
                InfoTag(fact.evidenceCount == 1 ? "1 source" : "\(fact.evidenceCount) sources", color: .tide, dense: true)
                Spacer()
                MemoryPager(offset: $offset, rows: evidence.count, page: length)
            }
            if fact.active(at: Date()) {
                HStack(spacing: 8) {
                    Button("Trace sources…", systemImage: "arrow.triangle.branch") { origins = fact }
                    Spacer(minLength: 5)
                    if let review = fact.origins {
                        InfoTag("\(review.firsthand) firsthand", color: .tide, dense: true)
                        if review.unresolved > 0 { InfoTag("\(review.unresolved) unresolved", color: .amber, dense: true) }
                    } else {
                        Text("Origins unchecked").font(.callout).foregroundStyle(.mutedInk)
                    }
                }
            }
            ForEach(evidence.prefix(length)) { item in
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(item.title).fontWeight(.semibold).lineLimit(2).textSelection(.enabled)
                        Spacer()
                        Button("Source") { related = .source(item.source) }
                        if let policy = model.memoryPolicy {
                            Button("Exclude source…") {
                                let detail = item.source.kind == Project.kind ?
                                    "Memory will exclude this project and its assigned records. Originals stay in their own modules." :
                                    "Memory will exclude this entire record and claims that depend on it. Other sources may still contain the same information."
                                exclusion = .init(title: "Exclude this source?", detail: detail, policy: policy.excluding(item.source))
                            }.help("Stop using this record in Memory")
                        }
                    }
                    Text(verbatim: item.quote).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(11)
                        .background(.memoryInk.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
                    TagFlow {
                        InfoTag(item.trust.label, color: item.trust.tint, dense: true)
                        InfoTag(item.method.memoryLabel, color: .memoryInk, dense: true)
                        InfoTag(item.source.label, color: .mutedInk, dense: true)
                    }
                    MemoryMeasurement("Location", item.location)
                    MemoryMeasurement("Recorded", item.recordedAt.formatted())
                    DisclosureGroup("Source ID and SHA-256") {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.source.id.uuidString)
                            Text(item.revision)
                        }.textSelection(.enabled).font(.system(.caption, design: .monospaced))
                            .fixedSize(horizontal: false, vertical: true)
                    }.font(.callout)
                }.panel()
            }
        }
    }

    private func load() async {
        let previous = fact
        fact = nil
        evidence = []
        failure = nil
        let scope = desk.project, key = id, start = offset, count = length + 1
        do {
            let result = try await model.memoryJob { service in
                let item = try service.fact(key, project: scope)
                return (item, try service.evidence(key, revision: item.revision, project: scope, limit: count, offset: start))
            }
            if previous != nil && previous != result.0 { correction = false; choice = nil }
            fact = result.0
            evidence = result.1
            if result.1.isEmpty && start > 0 { offset = 0 }
        } catch { if !Task.isCancelled { failure = error.localizedDescription } }
    }

    private func review(_ fact: MemoryFact, _ decision: Change) {
        let action: MemoryResolution.Choice = switch decision {
        case .reject: .reject
        case .confirm: .confirm
        case .forget: .forget
        }
        commit(decision == .forget ? "Relationship forgotten" : "Review saved") { service in
            try service.review(fact, as: action)
        }
    }
    private func correct(_ fact: MemoryFact) {
        let text = replacement, details = reason
        commit("Correction saved") { service in
            try service.correct(fact, object: text, details: details)
        }
    }
    private func commit(_ notice: String, _ operation: @escaping @Sendable (MemoryService) throws -> Void) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.memoryJob { try operation($0) }
                model.reload()
                dismiss()
                model.toast(notice)
            } catch { failure = error.localizedDescription }
        }
    }
}

private extension MemoryOrigin {
    var memoryLabel: String {
        switch self {
        case .deterministic: "Record field"
        case .pattern: "Text pattern"
        case .person: "Personal entry"
        case .model: "Model suggestion"
        case .worker: "Agent report"
        }
    }
}
