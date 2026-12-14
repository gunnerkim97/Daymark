import SwiftUI
import DaymarkCore

struct CanvasArrowEditor: View {
    @EnvironmentObject private var model: Workspace
    let board: CanvasBoard
    let original: CanvasBoard.Arrow
    let save: CanvasSave
    @State private var arrow: CanvasBoard.Arrow
    @FocusState private var focused: Bool

    init(board: CanvasBoard, arrow: CanvasBoard.Arrow, save: @escaping CanvasSave) {
        self.board = board
        self.original = arrow
        self.save = save
        _arrow = State(initialValue: arrow)
    }

    private var existing: Bool { board.arrows.contains { $0.id == arrow.id } }
    var body: some View {
        let cleaned = arrow.label.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 14) {
            Text(existing ? "Edit arrow" : "Connect cards").font(.title3.weight(.semibold))
            VStack(alignment: .leading, spacing: 9) {
                endpoint(arrow.from, "From")
                Divider()
                endpoint(arrow.to, "To")
            }
            .padding(.trailing, 32).panel(padding: 14)
            .overlay(alignment: .trailing) {
                IconButton("Reverse direction", "arrow.up.arrow.down") {
                    let source = arrow.from
                    arrow.from = arrow.to
                    arrow.to = source
                }.padding(.trailing, 12)
            }
            TextField("Describe this link (optional)", text: $arrow.label)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
                .accessibilityLabel("Arrow label")
            HStack(spacing: 7) {
                ForEach(["Needs", "Supports", "Leads to", "Explore"], id: \.self) { example in
                    Button(example) { arrow.label = example }
                }.controlSize(.small)
                Spacer(minLength: 2)
                Text("\(cleaned.count) / 40").font(.caption).monospacedDigit()
                    .foregroundStyle(cleaned.count > 40 ? Color.coral : Color.mutedInk)
            }
            Text("An arrow belongs to this canvas. Your tasks, schedule and Library links stay the same.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                if existing {
                    Button("Remove arrow", role: .destructive) {
                        var next = board
                        next.arrows.removeAll { $0.id == arrow.id }
                        save(next, nil, "Arrow removed")
                    }
                }
                CanvasFormActions(title: existing ? "Save" : "Connect",
                                  enabled: cleaned.count <= 40 && (!existing || original != arrow)) {
                    var next = board, final = arrow
                    final.label = cleaned
                    if let index = next.arrows.firstIndex(where: { $0.id == final.id }) {
                        next.arrows[index] = final
                    } else {
                        next.arrows.append(final)
                    }
                    save(next, nil, existing ? "Arrow updated" : "Cards connected")
                }
            }
        }.onAppear { focused = true }
    }

    @ViewBuilder private func endpoint(_ id: UUID, _ name: String) -> some View {
        if let card = board.card(id) {
            let data = model.canvasLabel(card)
            HStack(spacing: 8) {
                Text(name).font(.callout).foregroundStyle(.mutedInk).frame(width: 35, alignment: .leading)
                Image(systemName: data.symbol).foregroundStyle(data.color)
                Text(data.title).lineLimit(2).help(data.title)
                Spacer(minLength: 0)
            }.frame(minHeight: 28)
        }
    }
}

extension Workspace {
    func canvasLabel(_ card: CanvasBoard.Card) -> CanvasCardData {
        var record: CanvasRecord?
        let disabled = card.reference.map { !enabled($0.kind.module) } ?? false
        if let ref = card.reference, !disabled {
            switch ref.kind {
            case .project: record = item(Project.self, id: ref.id).map(CanvasRecord.init)
            case .task: record = item(WorkItem.self, id: ref.id).map(CanvasRecord.init)
            case .note: record = item(Note.self, id: ref.id).map(CanvasRecord.init)
            case .question: record = item(ResearchQuestion.self, id: ref.id).map(CanvasRecord.init)
            default: break
            }
        }
        return CanvasCardData(card: card, record: record, disabled: disabled)
    }
}

struct CanvasPositionEditor: View {
    @EnvironmentObject private var model: Workspace
    let board: CanvasBoard
    let card: CanvasBoard.Card
    let save: CanvasSave
    @State private var x: String
    @State private var y: String

    init(board: CanvasBoard, card: CanvasBoard.Card, save: @escaping CanvasSave) {
        self.board = board
        self.card = card
        self.save = save
        _x = State(initialValue: String(card.position.x))
        _y = State(initialValue: String(card.position.y))
    }

    private var point: CanvasBoard.Point? {
        guard let px = Int(x), let py = Int(y) else { return nil }
        let result = CanvasBoard.Point(px, py)
        return result.valid ? result : nil
    }

    var body: some View {
        let data = model.canvasLabel(card)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Move card").font(.title3.weight(.semibold))
            HStack(spacing: 8) {
                Image(systemName: data.symbol).foregroundStyle(data.color)
                Text(data.title).lineLimit(2).help(data.title)
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
            HStack(spacing: 20) {
                coordinate("X", value: $x)
                coordinate("Y", value: $y)
                Spacer(minLength: 0)
                Button("Reset") { x = String(card.position.x); y = String(card.position.y) }
            }
            Text("Coordinates set the center. X increases to the right and Y increases down. Use whole numbers from −12,000 to 12,000.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            CanvasFormActions(title: "Move", enabled: point != nil && point != card.position) {
                guard let point, let index = board.cards.firstIndex(where: { $0.id == card.id }) else { return }
                var next = board
                next.cards[index].position = point
                save(next, card.id, "Card moved")
            }
        }
    }

    private func coordinate(_ label: String, value: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label).foregroundStyle(.mutedInk)
            TextField(label, text: value).monospacedDigit().frame(width: 83).accessibilityLabel(label)
            Stepper(label, value: Binding(get: { Int(value.wrappedValue) ?? 0 },
                                         set: { value.wrappedValue = String($0) }),
                    in: -CanvasBoard.limit...CanvasBoard.limit, step: 8).labelsHidden()
        }
    }
}

struct CanvasVersions: View {
    @Environment(\.dismiss) var dismiss
    let board: CanvasBoard
    let save: CanvasSave
    @State private var name = ""
    @State private var pending: CanvasBoard.Version?
    @State private var restoring = false

    var body: some View {
        let cleaned = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let full = board.versions.count >= CanvasBoard.maxVersions
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Saved versions").font(.title3.weight(.semibold))
                Spacer()
                InfoTag("\(board.versions.count) of \(CanvasBoard.maxVersions)", color: .tide)
            }
            Text("Keep the current layout, arrows and sticky notes. Linked records always show their latest titles and progress.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField(full ? "Remove a version to save another" : "Name this version", text: $name)
                    .disabled(full).accessibilityLabel("Version name")
                Button("Save version") {
                    var next = board
                    guard (try? next.remember(cleaned)) != nil else { return }
                    save(next, nil, "Version saved")
                }.disabled(full || cleaned.isEmpty || cleaned.count > 64 || cleaned.utf8.count > 768)
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
            if !board.versions.isEmpty {
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(board.versions) { version in versionRow(version) }
                    }
                }.frame(height: min(251, CGFloat(board.versions.count) * 86))
            }
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }
        .confirmationDialog(restoring ? "Restore this version?" : "Remove this version?",
                            isPresented: Binding(get: { pending != nil }, set: { if !$0 { pending = nil } }),
                            presenting: pending) { version in
            Button(restoring ? "Restore version" : "Remove version", role: .destructive) {
                var next = board
                if restoring { try? next.restore(version.id) } else { next.forget(version.id) }
                save(next, nil, restoring ? "Version restored" : "Saved version removed")
            }
            Button("Cancel", role: .cancel) {}
        } message: { version in
            Text(restoring ? "Replace the current layout and sticky notes with “\(version.name)”? The original records stay unchanged."
                           : "Remove “\(version.name)” from saved versions? The current board stays unchanged.")
        }
    }

    private func versionRow(_ version: CanvasBoard.Version) -> some View {
        HStack(spacing: 10) {
            CanvasOverview(board: CanvasBoard(title: board.title, cards: version.cards, arrows: version.arrows))
                .frame(width: 71, height: 52)
            VStack(alignment: .leading, spacing: 4) {
                Text(version.name).lineLimit(1).help(version.name).fontWeight(.semibold)
                Text(version.savedAt.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                    .font(.caption).foregroundStyle(.mutedInk)
                HStack(spacing: 5) {
                    InfoTag(String(version.cards.count), symbol: "square.on.square", color: .tide, dense: true)
                        .accessibilityLabel("\(version.cards.count) cards")
                    InfoTag(String(version.arrows.count), symbol: "arrow.right", color: .iris, dense: true)
                        .accessibilityLabel("\(version.arrows.count) arrows")
                }
            }
            Spacer(minLength: 2)
            Button("Restore…") { restoring = true; pending = version }
            IconButton("Remove version", "trash") { restoring = false; pending = version }
        }.panel(padding: 10)
    }
}
