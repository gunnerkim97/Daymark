import SwiftUI
import DaymarkCore

struct CanvasRecordPicker: View {
    @EnvironmentObject private var model: Workspace
    let board: CanvasBoard
    let point: CanvasBoard.Point
    let save: CanvasSave
    @State private var kind: WorkReference.Kind = .task
    @State private var query = ""
    @State private var chosen: [WorkReference] = []
    @State private var review = false
    @State private var highlight: WorkReference?
    @FocusState private var focus: Bool

    private var capacity: Int { min(12, CanvasBoard.maxCards - board.cards.count) }
    private var kinds: [WorkReference.Kind] { CanvasBoard.available.filter { model.enabled($0.module) } }
    private var active: WorkReference.Kind { kinds.contains(kind) ? kind : (kinds.first ?? .task) }

    private func candidates(_ selected: WorkReference.Kind) -> [CanvasRecord] {
        let filter = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let attached = Set(board.cards.compactMap(\.reference))
        func find<T: Record>(_ rows: [T], _ title: (T) -> String, _ project: (T) -> CanvasRecord,
                             later: (T) -> Bool = { _ in false }) -> [CanvasRecord] {
            var found = [CanvasRecord](), inactive = [CanvasRecord](), placed = [CanvasRecord]()
            for row in rows where filter.isEmpty || title(row).localizedStandardContains(filter) {
                if attached.contains(WorkReference(selected, row.id)) {
                    if placed.count < 60 { placed.append(project(row)) }
                } else if later(row) {
                    if inactive.count < 60 { inactive.append(project(row)) }
                } else {
                    found.append(project(row))
                    if found.count == 60 { break }
                }
            }
            return Array((found + inactive + placed).prefix(60))
        }
        guard kinds.contains(selected) else { return [] }
        switch selected {
        case .project: return find(model.projects, { $0.name }, CanvasRecord.init, later: { $0.archived })
        case .task: return find(model.tasks, { $0.title }, CanvasRecord.init, later: { $0.isDone })
        case .note: return find(model.items(Note.self), { $0.title }, CanvasRecord.init)
        case .question: return find(model.items(ResearchQuestion.self), { $0.title }, CanvasRecord.init)
        default: return []
        }
    }

    private var reviewed: [CanvasRecord] {
        chosen.compactMap { key in
            guard model.enabled(key.kind.module) else { return nil }
            switch key.kind {
            case .task: return model.item(WorkItem.self, id: key.id).map(CanvasRecord.init)
            case .note: return model.item(Note.self, id: key.id).map(CanvasRecord.init)
            case .project: return model.item(Project.self, id: key.id).map(CanvasRecord.init)
            case .question: return model.item(ResearchQuestion.self, id: key.id).map(CanvasRecord.init)
            default: return nil
            }
        }
    }

    var body: some View {
        let attached = Set(board.cards.compactMap(\.reference))
        let results = review ? reviewed : candidates(active)
        let rows = results.filter { !attached.contains($0.id) } + results.filter { attached.contains($0.id) }
        let first = rows.first(where: { $0.id == highlight })?.id ?? rows.first?.id
        return VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 8) {
                Text(review ? "Review cards" : "Add live cards").font(.title3.weight(.semibold))
                Spacer()
                if review || !chosen.isEmpty {
                    Button(review ? "Add more" : "Review \(chosen.count)") {
                        review.toggle()
                        highlight = nil
                        if !review { focus = true }
                    }
                    Button("Clear") { chosen = []; review = false }
                }
            }
            if !review {
                Picker("Source", selection: Binding(get: { active }, set: { kind = $0; highlight = nil; focus = true })) {
                    ForEach(kinds, id: \.self) { type in
                        Text(type.module.title).tag(type)
                    }
                }.pickerStyle(.segmented).labelsHidden()
                TextField("Search by title", text: $query).focused($focus)
                    .textFieldStyle(.roundedBorder).controlSize(.large).accessibilityLabel("Search by title")
                    .onChange(of: query) { highlight = nil }
                    .onKeyPress(.upArrow) { step(-1, rows: rows, current: first); return .handled }
                    .onKeyPress(.downArrow) { step(1, rows: rows, current: first); return .handled }
                    .onKeyPress(.return) {
                        if let first, !attached.contains(first) { toggle(first) }
                        return .handled
                    }
            }
            if rows.isEmpty {
                EmptyPanel(review ? "No cards selected" : "No matches", symbol: "square.on.square",
                           message: review ? "Choose Add more to find another item." : "Try another title or switch source.")
                    .frame(height: 192)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        LazyVStack(spacing: 5) {
                            ForEach(rows) { record in
                                row(record, ambiguous: rows.contains(where: { $0.title == record.title && $0.id != record.id }), onBoard: attached.contains(record.id), highlighted: first == record.id && !review)
                            }
                        }.padding(.horizontal, 1).padding(.vertical, 2)
                    }.frame(height: 194).onChange(of: first) {
                        if let first { reader.scrollTo(first) }
                    }
                }
            }
            HStack {
                if rows.count == 60 {
                    Text("First 60 results").font(.caption).foregroundStyle(.mutedInk)
                } else if !review {
                    Text("Return to select").font(.caption).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                InfoTag("\(chosen.count) of \(capacity) selected", color: .tide, dense: true)
            }
            CanvasFormActions(title: chosen.count == 1 ? "Add card" : "Add cards",
                              enabled: !chosen.isEmpty && chosen.allSatisfy { model.enabled($0.kind.module) }, command: true) {
                var next = board
                var firstID: UUID?
                for key in chosen {
                    let item = CanvasBoard.Card(reference: key, at: next.freePoint(near: point))
                    if firstID == nil { firstID = item.id }
                    next.cards.append(item)
                }
                save(next, firstID, chosen.count == 1 ? "Card added" : "\(chosen.count) cards added")
            }
        }.onAppear { focus = true }
    }

    private func step(_ delta: Int, rows: [CanvasRecord], current: WorkReference?) {
        guard let current, let index = rows.firstIndex(where: { $0.id == current }) else { return }
        highlight = rows[min(rows.count - 1, max(0, index + delta))].id
    }

    private func toggle(_ key: WorkReference) {
        if let i = chosen.firstIndex(of: key) { chosen.remove(at: i) }
        else if chosen.count < capacity { chosen.append(key) }
    }

    private func row(_ value: CanvasRecord, ambiguous: Bool, onBoard: Bool, highlighted: Bool) -> some View {
        let active = chosen.contains(value.id)
        let kind = value.id.kind
        return Button { toggle(value.id) } label: {
            HStack(spacing: 10) {
                Image(systemName: onBoard ? "square.on.square" : active ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(active ? Color.brand : Color.mutedInk).font(.system(size: 16))
                    .frame(width: 19).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(value.title).fontWeight(.medium).lineLimit(1).help(value.title)
                    HStack(spacing: 6) {
                        if review { Image(systemName: kind.symbol).foregroundStyle(kind.tint) }
                        CanvasCardFacts(record: value, color: kind.tint)
                    }
                }
                Spacer(minLength: 0)
                if onBoard {
                    InfoTag("On canvas", color: .mutedInk, dense: true)
                } else if ambiguous {
                    Text(String(value.id.id.uuidString.prefix(6))).font(.caption.monospaced()).foregroundStyle(.mutedInk)
                }
            }
            .padding(.horizontal, 12).frame(height: 60)
            .background(active ? Color.brand.opacity(0.095) : Color.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(highlighted ? Color.brand : Color.line))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).disabled(onBoard || (!active && chosen.count >= capacity))
            .accessibilityAddTraits(active ? .isSelected : [])
    }
}
