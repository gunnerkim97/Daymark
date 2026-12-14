import SwiftUI
import DaymarkCore

private extension MemoryFilter {
    var title: String {
        switch self {
        case .all: "All dates"
        case .current: "Current"
        case .former: "Past or rejected"
        case .pending: "Needs review"
        case .upcoming: "Upcoming"
        }
    }
}

struct MemoryTimeline: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var shelf: MemoryShelf
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    let review: Bool
    @State private var rows: [MemoryFact]?
    @State private var failure: String?
    @State private var offset = 0
    private let length = 30

    private struct Filter: Hashable {
        let project: UUID?
        let entity: String?
        let category: MemoryClass?
        let status: MemoryFilter
    }
    private var filter: Filter {
        Filter(project: desk.project, entity: desk.entity?.id, category: desk.category, status: review ? .pending : desk.filter)
    }
    private struct Query: Hashable {
        let filter: Filter
        let offset: Int
        let revision: Int64
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if review {
                MemoryNotice("Check the exact words before confirming. An inference, suggestion or possible link can be wrong.", symbol: "checklist", color: .iris)
            }
            VStack(alignment: .leading, spacing: 13) {
                if let entity = desk.entity {
                    HStack {
                        Text(entity.name).font(.title3.weight(.semibold)).lineLimit(2)
                        Spacer()
                        Button("Clear filter", systemImage: "xmark") { desk.entity = nil }
                    }
                }
                HStack(spacing: 10) {
                    if !review {
                        Picker("Status", selection: $desk.filter) {
                            ForEach(MemoryFilter.allCases, id: \.self) { item in Text(item.title).tag(item) }
                        }.labelsHidden().fixedSize()
                    }
                    MemoryCategoryPicker(category: $desk.category)
                    Spacer()
                    if let rows { MemoryPager(offset: $offset, rows: rows.count, page: length) }
                }
                if let failure {
                    MemoryNotice(failure)
                } else if let rows {
                    if rows.isEmpty {
                        EmptyPanel(review ? "Nothing waiting for review" : "No claims in this view",
                                   symbol: review ? "checkmark.circle" : "clock",
                                   message: review ? "New suggestions will appear here once you save them." : "Try a different date range, kind or project.")
                            .frame(minHeight: 190)
                    } else {
                        let items = Array(rows.prefix(length))
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, fact in
                            if index == 0 || !Calendar.current.isDate(fact.updated, inSameDayAs: items[index - 1].updated) {
                                Text(fact.updated.formatted(date: .long, time: .omitted))
                                    .font(.callout.weight(.semibold)).foregroundStyle(.memoryInk)
                                    .padding(.top, 5)
                            } else { Divider() }
                            MemoryClaimRow(fact: fact, review: !compact) { desk.inspect(fact) }
                        }
                        HStack {
                            Spacer()
                            MemoryPager(offset: $offset, rows: rows.count, page: length)
                        }
                    }
                } else { ProgressView().frame(maxWidth: .infinity, minHeight: 140) }
            }.panel()
        }
        .onChange(of: filter) { offset = 0 }
        .task(id: Query(filter: filter, offset: offset, revision: shelf.revision)) {
            failure = nil
            rows = nil
            let criteria = filter, start = offset, count = length + 1
            do {
                let result = try await model.memoryJob { service in
                    try service.timeline(project: criteria.project, entity: criteria.entity, category: criteria.category,
                                         filter: criteria.status, limit: count, offset: start)
                }
                rows = result
                if result.isEmpty && offset > 0 { offset = 0 }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }
}

struct MemoryConflicts: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var shelf: MemoryShelf
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    @State private var rows: [MemoryConflict]?
    @State private var offset = 0
    @State private var failure: String?
    @State private var saving = false
    @State private var replacement: Pair?
    private let length = 15

    private struct Pair: Identifiable {
        var id: String { older.id + current.id }
        let older: MemoryFact
        let current: MemoryFact
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let failure { MemoryNotice(failure) }
            if let rows {
                HStack {
                    Text("Conflicting accounts").font(.title3.weight(.semibold))
                    Spacer()
                    MemoryPager(offset: $offset, rows: rows.count, page: length)
                }
                if rows.isEmpty {
                    EmptyPanel("No open conflicts", symbol: "checkmark.circle",
                               message: "Daymark checks for opposing statements and competing values such as two owners or deadlines for the same item.")
                        .frame(minHeight: 210).panel()
                }
                ForEach(rows.prefix(length)) { pair in
                    VStack(alignment: .leading, spacing: 13) {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: "arrow.triangle.branch").foregroundStyle(.coral)
                                .frame(width: 29, height: 29)
                                .background(.coral.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 5) {
                                Text(pair.first.subject.name).font(.headline)
                                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                                HStack(spacing: 8) {
                                    InfoTag(pair.first.predicate.label, color: .memoryInk, dense: true)
                                    Text(pair.reason).font(.callout).foregroundStyle(.mutedInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        let layout = compact ? AnyLayout(VStackLayout(alignment: .leading, spacing: 13)) :
                            AnyLayout(HStackLayout(alignment: .top, spacing: 14))
                        layout {
                            choice(pair.first, other: pair.second)
                            choice(pair.second, other: pair.first)
                        }
                    }.panel()
                }
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 150)
            }
        }
        .disabled(saving)
        .onChange(of: desk.project) { offset = 0 }
        .task(id: "\(desk.project?.uuidString ?? "")-\(shelf.revision)-\(offset)") {
            rows = nil
            failure = nil
            let project = desk.project, start = offset, count = length + 1
            do {
                let result = try await model.memoryJob { try $0.contradictions(project: project, limit: count, offset: start) }
                rows = result
                if result.isEmpty && start > 0 { offset = 0 }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .alert("Replace the other claim?", isPresented: Binding(get: { replacement != nil }, set: { if !$0 { replacement = nil } }), presenting: replacement) { pair in
            Button("Cancel", role: .cancel) {}
            Button("Keep this claim") { save(pair) }
        } message: { pair in
            Text("“\(pair.current.statement)” stays current. “\(pair.older.statement)” moves to the timeline with a link to its replacement.")
        }
    }

    private func choice(_ fact: MemoryFact, other: MemoryFact) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if fact.negated { InfoTag("Denied", color: .coral, dense: true) }
                Text(fact.object.name).font(.system(size: 17, weight: .semibold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                InfoTag(fact.trust.label, color: fact.trust.tint, dense: true)
            }
            if let support = fact.evidence.first {
                Text(support.quote).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 9) {
                    Text(support.title == fact.subject.name ? support.source.label : support.title)
                        .lineLimit(2).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Text(support.recordedAt, format: .dateTime.year().month().day()).monospacedDigit().fixedSize()
                }.font(.caption).foregroundStyle(.mutedInk)
            }
            HStack {
                Button("Evidence") { desk.inspect(fact) }
                Spacer()
                if fact.trust.established {
                    Button("Keep this") { replacement = Pair(older: other, current: fact) }
                } else {
                    Button("Review first") { desk.inspect(fact) }
                }
            }
        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
            .background(.memoryInk.opacity(0.055), in: RoundedRectangle(cornerRadius: 12))
    }

    private func save(_ pair: Pair) {
        saving = true
        Task {
            defer { saving = false }
            do {
                try await model.memoryJob { try $0.review(pair.older, as: .replace, replacement: pair.current) }
                model.reload()
                model.toast("Conflict resolved")
            } catch { failure = error.localizedDescription }
        }
    }
}
