import SwiftUI
import DaymarkCore

struct MemoryOutcomeSheet: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    let session: UUID
    @State private var review: MemoryOutcomeReview?
    @State private var choices = [UUID: MemoryOutcomeReview.Choice]()
    @State private var evidence: MemoryFact?
    @State private var saving = false
    @State private var saved = false
    @State private var failure: String?
    @State private var loaded: String?
    @State private var refresh = UUID()

    private var key: String {
        "\(session)-\(desk.project?.uuidString ?? "")-\(model.revision)-\(shelf.revision)-\(refresh)"
    }

    var body: some View {
        MemorySheetFrame("Worker outcomes", busy: saving, error: failure) {
            if saved {
                Label("Saved your decisions for future briefings.", systemImage: "checkmark.circle.fill")
                    .font(.callout).foregroundStyle(.tide)
            }
            if loaded == key, let review {
                HStack {
                    Text(review.closed.formatted(date: .abbreviated, time: .standard)).fontWeight(.medium)
                    Spacer()
                    Text("\(review.pending) proposed").foregroundStyle(.memoryInk).monospacedDigit()
                }
                Text("A starting point is a line the worker picked from its briefing. Check its sources before confirming the worker’s own conclusion.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                ForEach(review.items) { item in row(item) }
                if review.unavailable > 0 {
                    MemoryNotice("\(review.unavailable) unavailable. Withdrawn statements are hidden.")
                }
                Text("Confirm makes the claim eligible for future briefings. Reject keeps it in history. Later leaves it unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else if failure == nil {
                ProgressView("Checking outcomes").frame(maxWidth: .infinity, minHeight: 120)
            }
        } actions: {
            if loaded == key, let review {
                Button("Reset") { choices = [:] }.disabled(choices.isEmpty)
                Spacer()
                if choices.isEmpty {
                    Text("No changes").foregroundStyle(.mutedInk).font(.callout)
                } else {
                    let yes = choices.values.filter { $0 == .confirm }.count
                    Text("\(yes) confirm").foregroundStyle(.good).monospacedDigit().font(.callout)
                    Text("\(choices.count - yes) reject").foregroundStyle(.coral).monospacedDigit().font(.callout)
                }
                Button("Save decisions") { save(review) }.buttonStyle(.borderedProminent)
                    .disabled(choices.isEmpty)
            } else {
                Spacer()
                Button("Check again") { refresh = UUID() }
            }
        }
        .task(id: key) { await load() }
        .sheet(item: $evidence) { item in
            MemorySheet(panel: .fact(item.id))
                .environmentObject(model).environmentObject(desk).environmentObject(shelf)
        }
    }

    private func row(_ item: MemoryOutcomeReview.Item) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            TagFlow {
                InfoTag(item.fact.category.title, symbol: item.fact.category.symbol, color: item.fact.category.color)
                InfoTag(item.fact.trust.label, color: item.fact.trust.tint)
                if item.conflicts { InfoTag("Conflict", color: .coral) }
                if !item.singleSource { InfoTag("Merged evidence", color: .iris) }
                if item.fact.negated { InfoTag("Negated", color: .coral) }
                Text(verbatim: item.fact.subject.name).font(.callout.weight(.medium))
                    .foregroundStyle(.mutedInk).lineLimit(1).help(item.fact.subject.name)
            }
            Text(verbatim: item.fact.object.name).fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
            if let line = item.background {
                Divider()
                HStack {
                    Text("Starting point \(line.id)").font(.callout.weight(.semibold))
                    Spacer()
                    if line.status != .current {
                        InfoTag(line.status == .unavailable ? "Unavailable" : "Changed", color: .amber)
                    }
                }
                if let source = line.fact {
                    Button {
                        evidence = source
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                if line.status != .current {
                                    Text("Current version").font(.caption.weight(.medium))
                                }
                                TagFlow {
                                    Text(verbatim: source.subject.name).fontWeight(.medium)
                                    if source.negated { InfoTag("Negated", color: .coral, dense: true) }
                                    InfoTag(source.predicate.label, color: .mutedInk, dense: true)
                                    Text(verbatim: source.object.name).fontWeight(.medium)
                                }.multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption)
                        }.contentShape(Rectangle())
                    }.foregroundStyle(.memoryInk).buttonStyle(.plain).help("Read current evidence for this starting point")
                }
            }
            if item.canReview && !item.canConfirm {
                Text("Check this proposal individually in Evidence before confirming.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if item.canReview {
                    Picker("Decision for \(item.fact.statement)", selection: binding(item)) {
                        Text("Later").tag(MemoryOutcomeReview.Choice?.none)
                        if item.canConfirm { Text("Confirm").tag(MemoryOutcomeReview.Choice?.some(.confirm)) }
                        Text("Reject").tag(MemoryOutcomeReview.Choice?.some(.reject))
                    }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 245)
                }
                Spacer(minLength: 4)
                Button("Evidence", systemImage: "doc.text.magnifyingglass") { evidence = item.fact }
                    .help("Inspect this outcome and its sources")
            }
        }.panel(padding: 14)
    }

    private func binding(_ item: MemoryOutcomeReview.Item) -> Binding<MemoryOutcomeReview.Choice?> {
        Binding(get: { choices[item.id] }, set: { value in
            choices[item.id] = value
            saved = false
        })
    }

    private func load() async {
        let request = key, project = desk.project, receipt = session
        loaded = nil
        review = nil
        choices = [:]
        failure = nil
        do {
            let result = try await model.memoryJob { try $0.outcomes(session: receipt, project: project) }
            guard !Task.isCancelled, request == key else { return }
            guard let result else { throw DaymarkError("No outcomes are available for this session.") }
            review = result
            loaded = request
        } catch {
            if !Task.isCancelled, request == key { failure = error.localizedDescription }
        }
    }

    private func save(_ group: MemoryOutcomeReview) {
        guard !saving, loaded == key else { return }
        let edits = choices
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.memoryJob { try $0.reviewOutcomes(group, choices: edits) }
                saved = true
                model.reload()
                refresh = UUID()
            } catch {
                failure = error.localizedDescription
                loaded = nil
                choices = [:]
            }
        }
    }
}
