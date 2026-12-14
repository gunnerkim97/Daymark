import SwiftUI
import DaymarkCore

/// An editor owns an immutable reviewed board. Saving rebuilds only from
/// that version. Incoming changes do not silently retarget a user's draft.
struct CanvasRequest: Identifiable {
    enum Target {
        case create(Bool), rename, sticky(CanvasBoard.Card?, CanvasBoard.Point)
        case picker(CanvasBoard.Point), arrow(CanvasBoard.Arrow), move(CanvasBoard.Card)
        case versions, importJSON, exportJSON
    }
    let id = UUID()
    let target: Target
    let board: CanvasBoard?
    init(_ target: Target, _ board: CanvasBoard? = nil) {
        self.target = target
        self.board = board
    }
}

typealias CanvasSave = (CanvasBoard, UUID?, String) -> Void

struct CanvasSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let request: CanvasRequest
    let stored: (CanvasBoard, UUID?) -> Void
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !problem.isEmpty {
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.coral).font(.callout).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true).help(problem)
            }
            switch request.target {
            case .create(let fromProject):
                CanvasTitleSheet(fromProject: fromProject, save: save)
            case .rename: CanvasTitleSheet(original: request.board, fromProject: false, save: save)
            case .sticky(let card, let point):
                if let board = request.board {
                    CanvasStickyEditor(board: board, card: card, point: point, save: save)
                }
            case .arrow(let arrow):
                if let board = request.board { CanvasArrowEditor(board: board, arrow: arrow, save: save) }
            case .picker(let point):
                if let board = request.board { CanvasRecordPicker(board: board, point: point, save: save) }
            case .move(let card):
                if let board = request.board { CanvasPositionEditor(board: board, card: card, save: save) }
            case .importJSON: CanvasImportSheet(save: save)
            case .exportJSON:
                if let board = request.board { CanvasExportSheet(board: board) }
            case .versions:
                if let board = request.board { CanvasVersions(board: board, save: save) }
            }
        }.padding(20).frame(width: 492).background(.canvas).foregroundStyle(.ink).tint(.brand)
    }

    private func save(_ board: CanvasBoard, _ selection: UUID?, _ message: String) {
        guard model.changeCanvas(board, replacing: request.board, message: message) else {
            problem = model.errorText ?? "Enable Canvas in Modules first."
            model.errorText = nil
            return
        }
        dismiss()
        stored(board, selection)
    }
}

struct CanvasFormActions: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var enabled = true
    var command = false
    let submit: () -> Void
    var body: some View {
        HStack(spacing: 10) {
            Spacer(minLength: 2)
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            if command {
                Button(title, action: submit).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command).disabled(!enabled)
            } else {
                Button(title, action: submit).buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction).disabled(!enabled)
            }
        }
    }
}

struct CanvasTitleSheet: View {
    @EnvironmentObject private var model: Workspace
    let original: CanvasBoard?
    let save: CanvasSave
    @State private var title: String
    @State private var projectMode: Bool
    @State private var project: UUID?
    @FocusState private var focused: Bool

    init(original: CanvasBoard? = nil, fromProject: Bool, save: @escaping CanvasSave) {
        self.original = original
        self.save = save
        _title = State(initialValue: original?.title ?? "")
        _projectMode = State(initialValue: fromProject)
    }

    var body: some View {
        let projects = model.enabled(.projects) ? model.projects.filter { !$0.archived } : []
        let current = projects.first { $0.id == project } ?? projects.first
        let auto = original == nil && projectMode && current != nil
        let preliminary = auto ? current.map {
            CanvasProjectDraft(project: $0, work: model.enabled(.tasks) ? model.tasks : [],
                               notes: model.enabled(.library) ? model.items(Note.self) : [],
                               questions: model.enabled(.research) ? model.items(ResearchQuestion.self) : [])
        } : nil
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty && auto ? String((current?.name ?? "").prefix(100)) : trimmed
        return VStack(alignment: .leading, spacing: 15) {
            HStack {
                Text(original == nil ? "New canvas" : "Rename canvas").font(.title3.weight(.semibold))
                Spacer()
                if original == nil && !projects.isEmpty {
                    Picker("Start with", selection: $projectMode) {
                        Text("Blank").tag(false)
                        Text("From project").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().frame(width: 193)
                }
            }
            TextField(auto ? current?.name ?? "Name" : "Canvas name", text: $title)
                .textFieldStyle(.roundedBorder).controlSize(.large).focused($focused)
                .accessibilityLabel("Canvas name")
            if let draft = preliminary {
                Picker("Project", selection: Binding(get: { draft.project.id }, set: { project = $0 })) {
                    ForEach(projects) { item in Text(item.name).lineLimit(1).tag(item.id) }
                }.frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("Linked cards", systemImage: "square.on.square").font(.headline)
                        Spacer()
                        InfoTag("\(draft.tasks.count) of \(draft.total) open tasks", color: .brand)
                        if !draft.sources.isEmpty {
                            InfoTag(draft.sources.count == 1 ? "1 source" : "\(draft.sources.count) sources", color: .tide)
                        }
                    }
                    if draft.tasks.isEmpty {
                        Text("Start with the project card. Add more items when you’re ready.")
                            .foregroundStyle(.mutedInk).font(.callout)
                    } else {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 8) {
                                ForEach(draft.tasks) { task in
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark.circle").foregroundStyle(.brand)
                                        Text(task.title).lineLimit(1).help(task.title)
                                        Spacer(minLength: 4)
                                        if let link = draft.sources[task.id], let name = draft.titles[link] {
                                            InfoTag(name, symbol: link.kind.symbol, color: link.kind.tint, dense: true)
                                                .frame(maxWidth: 156, alignment: .trailing)
                                        }
                                    }.frame(height: 23)
                                }
                            }
                        }.frame(height: CGFloat(min(4, draft.tasks.count)) * 31 - 8)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
                Text("Add the project, up to six open tasks and one linked question or note per task. Moving a card leaves your schedule and task links intact.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else if original == nil {
                Text("Start with an idea, then add live cards for the work it connects to.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            CanvasFormActions(title: original == nil ? "Create canvas" : "Rename",
                              enabled: !name.isEmpty && name.count <= 100 && name != original?.title) {
                var board = original ?? preliminary?.make(title: name) ?? CanvasBoard(title: name)
                board.title = name
                save(board, nil, original == nil ? "Canvas created" : "Canvas renamed")
            }
        }.onAppear { focused = true }
    }
}

struct CanvasStickyEditor: View {
    @EnvironmentObject private var model: Workspace
    let board: CanvasBoard
    let existing: CanvasBoard.Card?
    let point: CanvasBoard.Point
    let save: CanvasSave
    @State private var text: String
    @State private var ink: CanvasBoard.Ink
    @FocusState private var focused: Bool

    init(board: CanvasBoard, card: CanvasBoard.Card?, point: CanvasBoard.Point, save: @escaping CanvasSave) {
        self.board = board
        self.existing = card
        self.point = point
        self.save = save
        _text = State(initialValue: card?.text ?? "")
        _ink = State(initialValue: card?.ink ?? .honey)
    }

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let valid = !trimmed.isEmpty && trimmed.count <= 640 && trimmed.utf8.count <= 4096 &&
            (trimmed != existing?.text || ink != existing?.ink)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(existing == nil ? "New sticky note" : "Edit sticky note").font(.title3.weight(.semibold))
                Spacer()
                ForEach(CanvasBoard.Ink.allCases, id: \.self) { tone in
                    Button { ink = tone } label: {
                        Circle().fill(tone.paper).frame(width: 26, height: 26)
                            .overlay(Circle().strokeBorder(tone.color.opacity(ink == tone ? 1 : 0.35), lineWidth: ink == tone ? 2 : 1))
                            .overlay {
                                if tone == ink { Image(systemName: "checkmark").font(.caption.bold()).foregroundStyle(tone.color) }
                            }
                    }.buttonStyle(.plain).help(tone.rawValue.capitalized).accessibilityLabel(tone.rawValue.capitalized)
                        .accessibilityAddTraits(tone == ink ? .isSelected : [])
                }
            }
            TextEditor(text: $text).scrollContentBackground(.hidden).font(.system(size: 16))
                .padding(14).frame(height: 180).focused($focused)
                .background(ink.paper, in: RoundedRectangle(cornerRadius: 14))
                .accessibilityLabel("Sticky note text")
            HStack {
                Text("\(trimmed.count) / 640").font(.caption).monospacedDigit()
                    .foregroundStyle(trimmed.count > 640 ? Color.coral : Color.mutedInk)
                CanvasFormActions(title: existing == nil ? "Add note" : "Save", enabled: valid, command: true) {
                    var updated = board
                    var item = existing ?? CanvasBoard.Card(sticky: trimmed, ink: ink, at: point)
                    item.text = trimmed
                    item.ink = ink
                    if let index = updated.cards.firstIndex(where: { $0.id == item.id }) { updated.cards[index] = item }
                    else { updated.cards.append(item) }
                    save(updated, item.id, existing == nil ? "Sticky note added" : "Sticky note updated")
                }
            }
        }.onAppear { focused = true }
    }
}
