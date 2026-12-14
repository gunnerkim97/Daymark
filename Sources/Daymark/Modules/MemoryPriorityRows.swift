import SwiftUI
import DaymarkCore

struct MemoryPriorityRows: View {
    let trial: MemoryPriorityTrial
    let inspect: (MemoryFact) -> Void
    let choose: (String, MemoryPriority) -> Void
    @State private var mode = Mode.selection
    @State private var offset = 0
    @State private var filter = ""
    private let pageSize = 8

    enum Mode { case selection, previous, choices, all }

    private var matching: [MemoryPriorityTrial.Row] {
        let shown = Set(trial.standard.map(\.id) + trial.proposed.map(\.id))
        let term = filter.trimmingCharacters(in: .whitespacesAndNewlines)
        return trial.rows.filter { row in
            guard term.isEmpty || row.fact.readerText.localizedStandardContains(term) else { return false }
            switch mode {
            case .selection: return shown.contains(row.id) || trial.choices[row.id] != nil || row.previous != .normal
            case .previous: return trial.receiptPositions[row.id] != nil
            case .choices: return trial.choices[row.id] != nil || row.previous != .normal
            case .all: return true
            }
        }
    }

    var body: some View {
        let rows = matching
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("Claims", selection: $mode) {
                    Text("Briefing and choices").tag(Mode.selection)
                    if !trial.receiptPositions.isEmpty { Text("From this receipt").tag(Mode.previous) }
                    Text("My choices").tag(Mode.choices)
                    Text("All candidates").tag(Mode.all)
                }.labelsHidden().accessibilityLabel("Claims to compare").fixedSize()
                Spacer(minLength: 0)
                MemoryPager(offset: $offset, rows: max(0, rows.count - offset), page: pageSize)
            }
            if trial.rows.count > pageSize || !filter.isEmpty {
                TextField("Filter the available claims", text: $filter).textFieldStyle(.roundedBorder)
            }
            if mode == .previous {
                Text("Only unchanged lines from the earlier briefing appear here. The ranking columns use the current preview.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            if rows.isEmpty {
                empty
            } else {
                HStack(spacing: 8) {
                    Text("Claim").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Standard").frame(width: 68, alignment: .trailing)
                    Text("With choices").frame(width: 88, alignment: .trailing)
                }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                ForEach(rows.dropFirst(offset).prefix(pageSize)) { row in
                    Divider()
                    entry(row)
                }
                Text("A dash means the claim is outside that briefing. The rows stay in place as you change their order.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.panel()
            .onAppear { if !trial.receiptPositions.isEmpty { mode = .previous } }
            .onChange(of: mode) { offset = 0 }
            .onChange(of: filter) { offset = 0 }
            .onChange(of: rows.count) { if offset >= rows.count { offset = 0 } }
    }

    @ViewBuilder private var empty: some View {
        if trial.rows.isEmpty {
            EmptyPanel("No current claims", symbol: "doc.text.magnifyingglass",
                       message: "Try a different request, add a project entry or check the sources available to Memory.")
        } else if !filter.isEmpty {
            Text("No matching claims here.").foregroundStyle(.mutedInk)
        } else if mode == .choices {
            Text("Choose Prefer or Less often on a claim in the preview.").foregroundStyle(.mutedInk)
            Button("Show briefing") { mode = .selection }
        } else {
            Button("Show all candidates") { mode = .all }
        }
    }

    private func rank(_ position: Int?, width: CGFloat, highlighted: Bool = false) -> some View {
        Text(position.map { ($0 + 1).formatted() } ?? "–")
            .font(.body.weight(highlighted ? .semibold : .medium)).monospacedDigit()
            .foregroundStyle(highlighted ? Color.memoryInk : Color.ink)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel(position.map { "Rank \($0 + 1)" } ?? "Outside the briefing")
    }

    private func entry(_ row: MemoryPriorityTrial.Row) -> some View {
        let first = trial.standard.firstIndex { $0.id == row.id }
        let next = trial.proposed.firstIndex { $0.id == row.id }
        let selection = Binding<MemoryPriority>(get: { trial.choices[row.id] ?? .normal },
                                                set: { choose(row.id, $0) })
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: row.fact.statement).fontWeight(.medium).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).help(row.fact.statement)
                    .frame(maxWidth: .infinity, alignment: .leading)
                rank(first, width: 68)
                rank(next, width: 88, highlighted: first != next)
            }
            TagFlow {
                InfoTag(row.fact.trust.label, color: row.fact.trust.tint, dense: true)
                if let n = trial.receiptPositions[row.id] {
                    InfoTag("Earlier #\(n)", color: .iris, dense: true)
                }
                if row.conflict { InfoTag("Disputed", color: .coral, dense: true) }
                if row.fact.negated { InfoTag("Denied", color: .coral, dense: true) }
                if !row.candidate { InfoTag("Outside this search", color: .mutedInk, dense: true) }
                if row.previous != selection.wrappedValue { InfoTag("Edited", color: .tide, dense: true) }
            }
            if let source = row.fact.evidence.first {
                Text(verbatim: source.previewText).font(.callout).foregroundStyle(.mutedInk).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(spacing: 8) {
                if row.eligible {
                    Picker("Priority", selection: selection) {
                        Text("Less often").tag(MemoryPriority.less)
                        Text("Normal").tag(MemoryPriority.normal)
                        Text("Prefer").tag(MemoryPriority.prefer)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                        .accessibilityLabel("Priority for \(row.fact.statement)")
                } else {
                    Text("Review the evidence first.").font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                Button("Evidence", systemImage: "doc.text.magnifyingglass") { inspect(row.fact) }
                    .accessibilityLabel("Evidence for \(row.fact.statement)")
            }
        }
    }
}
