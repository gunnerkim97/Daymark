import SwiftUI
import DaymarkCore

struct MemoryIntervalSheet: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    let claim: String
    @State private var start: Date
    @State private var through: Date
    @State private var suggestions = false
    @State private var comparison: MemoryIntervals?
    @State private var loaded: Query?
    @State private var offset = 0
    @State private var evidence: MemoryFact?
    @State private var failure: String?
    @State private var refresh = UUID()

    private struct Query: Equatable {
        let project: UUID?
        let claim: String
        let start: Date
        let until: Date?
        let include: Bool
        let revision: Int64
        let workspace: Int
        let refresh: UUID
    }

    init(claim: String, around: Date) {
        self.claim = claim
        let cal = Calendar.current
        _start = State(initialValue: cal.date(byAdding: .day, value: -15, to: around) ?? around)
        _through = State(initialValue: cal.date(byAdding: .day, value: 15, to: around) ?? around)
    }

    private var query: Query {
        let cal = Calendar.current
        return Query(project: desk.project, claim: claim, start: cal.startOfDay(for: start),
                     until: cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: through)),
                     include: suggestions, revision: shelf.revision, workspace: model.revision, refresh: refresh)
    }

    var body: some View {
        MemorySheetFrame("Compare dates", error: failure) {
            HStack(spacing: 12) {
                DatePicker("From", selection: $start, displayedComponents: .date)
                Spacer()
                DatePicker("Through", selection: $through, displayedComponents: .date)
            }
            HStack {
                Toggle("Include unreviewed suggestions", isOn: $suggestions)
                Spacer()
                Button("Around today") { center(Date()) }
            }
            if loaded == query, let value = comparison {
                MemoryIntervalChart(value: value, offset: $offset)
                let span = value.spans[offset]
                MemoryIntervalDetail(value: value, span: span) { evidence = $0 }
                explanation(value)
            } else if failure == nil {
                ProgressView("Checking dates").frame(maxWidth: .infinity, minHeight: 130)
            }
        } actions: {
            if loaded == query, let value = comparison {
                Button { offset -= 1 } label: { Image(systemName: "chevron.left") }
                    .disabled(offset <= 0).keyboardShortcut(.leftArrow, modifiers: [.command])
                    .accessibilityLabel("Previous period").help("Previous period")
                Button { offset += 1 } label: { Image(systemName: "chevron.right") }
                    .disabled(offset + 1 >= value.spans.count).keyboardShortcut(.rightArrow, modifiers: [.command])
                    .accessibilityLabel("Next period").help("Next period")
                Text("Period \(offset + 1) of \(value.spans.count)").monospacedDigit()
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                jump("Next gap", .gap, value)
                jump("Next conflict", .conflict, value)
            } else {
                Spacer()
                Button("Refresh", systemImage: "arrow.clockwise") { refresh = UUID() }
            }
        }
        .task(id: query) { await load(query) }
        .sheet(item: $evidence) { item in
            MemorySheet(panel: .fact(item.id))
                .environmentObject(model).environmentObject(desk).environmentObject(shelf)
        }
    }

    @MainActor private func load(_ request: Query) async {
        failure = nil
        loaded = nil
        comparison = nil
        guard let end = request.until, request.start < end else {
            failure = "Choose a final day on or after the first."
            return
        }
        do {
            let result = try await model.memoryJob { service in
                try service.compareDates(fact: request.claim, project: request.project,
                                         from: request.start, until: end, includeSuggestions: request.include)
            }
            guard !Task.isCancelled, request == query else { return }
            let previous = result.spans.firstIndex { $0.coverage == .conflict }
                ?? result.spans.firstIndex { $0.members.contains { result.rows[$0].id == request.claim } }
                ?? result.spans.firstIndex { !$0.members.isEmpty }
            offset = previous ?? 0
            comparison = result
            loaded = request
        } catch {
            if !Task.isCancelled, request == query { failure = error.localizedDescription }
        }
    }

    private func center(_ date: Date) {
        let cal = Calendar.current
        start = cal.date(byAdding: .day, value: -15, to: date) ?? date
        through = cal.date(byAdding: .day, value: 15, to: date) ?? date
    }

    private func jump(_ label: String, _ goal: MemoryIntervals.Coverage, _ value: MemoryIntervals) -> some View {
        let matches = value.spans.indices.filter { $0 != offset && value.spans[$0].coverage == goal }
        let next = matches.first(where: { $0 > offset }) ?? matches.first
        return Button(label) { if let next { offset = next } }.disabled(next == nil)
    }

    @ViewBuilder private func explanation(_ value: MemoryIntervals) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("How to read these dates").font(.headline)
            Text("This compares the same subject and relationship in one project using the evidence available now. It cannot recover deleted or withdrawn claims.")
            Text("Each period includes its start and stops just before its end. Daymark uses the earliest record shown in a claim’s preview when it has no start date. Gaps mean this view has no matching claim.")
            if value.omittedUnreviewed > 0 { MemoryMeasurement("Suggestions hidden", value.omittedUnreviewed.formatted()) }
            if value.rejected > 0 { MemoryMeasurement("Rejected", value.rejected.formatted()) }
            if value.outsideRange > 0 { MemoryMeasurement("Outside this range", value.outsideRange.formatted()) }
            if value.emptyRanges > 0 { MemoryMeasurement("Ended by the first known date", value.emptyRanges.formatted()) }
        }.font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
    }
}

extension MemoryIntervals.Coverage {
    var tint: Color {
        switch self {
        case .gap: .mutedInk
        case .covered: .tide
        case .overlap: .iris
        case .conflict: .coral
        }
    }
    var label: String {
        switch self {
        case .gap: "Gap"
        case .covered: "One claim"
        case .overlap: "Overlap"
        case .conflict: "Conflict"
        }
    }
    var symbol: String {
        switch self {
        case .gap: "minus"
        case .covered: "1.circle"
        case .overlap: "square.on.square"
        case .conflict: "exclamationmark.triangle"
        }
    }
}
