import SwiftUI
import DaymarkCore

struct CanvasPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var active: UUID?
    @State private var newBoard: CanvasRequest?

    var body: some View {
        let boards = model.items(CanvasBoard.self)
        let preferred = model.preferredCanvas(boards)
        let requested = active ?? model.location.id
        return Group {
            if let board = boards.first(where: { $0.id == requested }) ?? preferred {
                CanvasRoom(board: board, boards: boards).id(board.id)
                    .onAppear { active = board.id }
            } else {
                CanvasStart { target in newBoard = .init(target) }
            }
        }
        .onChange(of: model.location, initial: true) { _, location in
            if location.page == .canvas { active = location.id ?? preferred?.id }
        }
        .sheet(item: $newBoard) { request in
            CanvasSheet(request: request) { board, _ in model.go(.canvas, id: board.id) }
        }
    }
}

private struct CanvasStart: View {
    @EnvironmentObject private var model: Workspace
    let create: (CanvasRequest.Target) -> Void
    var body: some View {
        ZStack {
            CanvasDots(camera: CanvasCamera())
            VStack(spacing: 14) {
                CanvasIllustration()
                Text("Start a canvas").font(.system(size: 21, weight: .semibold))
                Text("Place ideas beside live tasks, notes and research. Draw an arrow to explain a connection.")
                    .foregroundStyle(.mutedInk).frame(maxWidth: 305).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    if model.enabled(.projects), model.projects.contains(where: { !$0.archived }) {
                        Button("From a project…", systemImage: "folder") { create(.create(true)) }
                    }
                    Button("New canvas", systemImage: "plus") { create(.create(false)) }.buttonStyle(.borderedProminent)
                }.padding(.top, 4)
                Button("Import .canvas file…") { create(.importJSON) }.buttonStyle(.link)
            }.padding(.vertical, 8).padding(.horizontal, 20).panel(padding: 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.mutedInk.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.line))
    }
}

struct CanvasIllustration: View {
    var body: some View {
        HStack(spacing: 3) {
            tile("note.text", .honey).rotationEffect(.degrees(-6))
            Image(systemName: "arrow.right").font(.system(size: 13, weight: .medium)).foregroundStyle(.mutedInk)
            tile("checkmark.circle", .sky).rotationEffect(.degrees(5))
        }.frame(height: 50).accessibilityHidden(true)
    }
    private func tile(_ symbol: String, _ ink: CanvasBoard.Ink) -> some View {
        Image(systemName: symbol).font(.system(size: 19, weight: .medium)).foregroundStyle(ink.color)
            .frame(width: 56, height: 42).background(ink.paper, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(ink.color.opacity(0.20)))
            .shadow(color: .black.opacity(0.045), radius: 4, y: 2)
    }
}

private struct CanvasRoom: View {
    let board: CanvasBoard
    let boards: [CanvasBoard]
    @EnvironmentObject private var model: Workspace
    @State private var mode: Mode = .board
    @State private var selected: UUID?
    @State private var connecting: UUID?
    @State private var camera: CanvasCamera?
    @State private var request: CanvasRequest?
    @State private var removal: Removal?
    private enum Mode: Hashable { case board, cards, arrows }
    private struct Removal {
        let original: CanvasBoard
        var card: UUID?
    }
    private var picked: CanvasBoard.Card? { board.cards.first { $0.id == selected } }
    private var canAdd: Bool { board.cards.count < CanvasBoard.maxCards }
    private var canLink: Bool { CanvasBoard.available.contains { model.enabled($0.module) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            if board.cards.isEmpty {
                empty
            } else {
                CanvasSourceView(board: board) { cards in
                    if mode == .board {
                        CanvasSurface(board: board, cards: cards, selected: selected, connecting: connecting,
                                      camera: $camera, action: handle)
                    } else {
                        CanvasList(cards: cards, arrows: board.arrows, edges: mode == .arrows,
                                   connecting: connecting, action: handle).id(mode)
                    }
                }
            }
        }
        .onChange(of: model.location, initial: true) { _, route in
            guard route.page == .canvas, route.id == nil || route.id == board.id else { return }
            camera = nil
            connecting = nil
            selected = nil
            switch route.section {
            case .canvasCard(let id):
                mode = .board
                locate(id)
            case .canvasItems: mode = .cards
            case .canvasArrows: mode = .arrows
            default: mode = .board
            }
        }
        .onChange(of: board.revision) {
            if picked == nil { selected = nil }
            connecting = nil
        }
        .sheet(item: $request) { form in
            CanvasSheet(request: form) { updated, card in
                if updated.id != board.id {
                    model.go(.canvas, id: updated.id)
                    return
                }
                if case .picker = form.target {
                    camera = nil
                    selected = card
                    mode = .board
                } else if case .versions = form.target {
                    camera = nil
                } else if let card, let item = updated.card(card) {
                    selected = card
                    if case .move = form.target {
                        camera = CanvasCamera(center: item.position.cg, zoom: camera?.zoom ?? 1)
                    } else if board.card(card) == nil {
                        camera = nil
                        mode = .board
                    }
                }
            }
        }
        .confirmationDialog(removal?.card != nil ? "Remove this card?" : "Delete this canvas?",
                            isPresented: Binding(get: { removal != nil }, set: { if !$0 { removal = nil } }),
                            presenting: removal) { item in
            Button(item.card == nil ? "Delete canvas" : "Remove card", role: .destructive) {
                if let id = item.card {
                    var next = item.original
                    next.remove(id)
                    if model.changeCanvas(next, replacing: item.original, message: "Card removed") {
                        selected = nil
                        connecting = nil
                    }
                } else {
                    model.changeCanvas(nil, replacing: item.original, message: "Canvas deleted")
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { item in
            if item.card != nil {
                Text("This removes the card and its attached arrows. Original records and saved versions stay intact.")
            } else {
                Text("This removes “\(item.original.title)”, including sticky notes and saved versions. Original tasks, projects, notes and questions stay intact.")
            }
        }
    }

    private var toolbar: some View {
        GeometryReader { frame in
            let compact = frame.size.width < 710
            ModuleToolbar {
                boardMenu
                Spacer(minLength: 2)
                Picker("Canvas view", selection: $mode) {
                    Image(systemName: "square.on.square").tag(Mode.board).help("Board").accessibilityLabel("Board")
                    Image(systemName: "list.bullet").tag(Mode.cards).help("Cards").accessibilityLabel("Cards")
                    Image(systemName: "arrow.right").tag(Mode.arrows).help("Arrows").accessibilityLabel("Arrows")
                }.pickerStyle(.segmented).labelsHidden().fixedSize().disabled(board.cards.isEmpty)
                    .onChange(of: mode) { if mode == .arrows { connecting = nil } }
                if compact {
                    IconButton("New sticky note", "note.text.badge.plus") { handle(.sticky(nextPoint)) }
                        .disabled(!canAdd)
                } else {
                    Button("Sticky note", systemImage: "note.text.badge.plus") { handle(.sticky(nextPoint)) }
                        .fixedSize().disabled(!canAdd)
                }
                if canLink {
                    Button("Add cards", systemImage: "plus") { handle(.add) }
                        .fixedSize().buttonStyle(.borderedProminent).disabled(!canAdd)
                }
                moreMenu
            }.frame(width: frame.size.width)
        }.frame(height: 36)
    }

    private var boardMenu: some View {
        Menu {
            Button("New canvas…", systemImage: "plus") { request = .init(.create(false)) }
            Button("Import .canvas…", systemImage: "square.and.arrow.down") { request = .init(.importJSON) }
            if model.enabled(.projects), model.projects.contains(where: { !$0.archived }) {
                Button("From a project…", systemImage: "folder") { request = .init(.create(true)) }
            }
            Divider()
            ForEach(boards) { option in
                Button(option.title, systemImage: board.id == option.id ? "checkmark" : "square.on.square") {
                    model.go(.canvas, id: option.id)
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.stack").foregroundStyle(.tide)
                Text(board.title).font(.headline).lineLimit(1).truncationMode(.tail)
            }.frame(maxWidth: 250, alignment: .leading).contentShape(Rectangle())
        }.menuStyle(.borderlessButton).menuIndicator(.visible)
            .frame(minWidth: 95, maxWidth: 250, alignment: .leading).help(board.title)
    }

    private var moreMenu: some View {
        Menu {
            Button("Rename canvas…", systemImage: "pencil") { request = .init(.rename, board) }
            Button("Duplicate canvas", systemImage: "plus.square.on.square") {
                let copy = CanvasBoard(title: String(board.title.prefix(94)) + " copy", cards: board.cards, arrows: board.arrows)
                if model.changeCanvas(copy, replacing: nil, message: "Canvas duplicated") { model.go(.canvas, id: copy.id) }
            }
            if model.prefs.canvasBoardID == board.id {
                Button("Follow recent canvas on Dashboard", systemImage: "clock") {
                    model.prefs.canvasBoardID = nil
                    model.toast("Dashboard follows the most recent canvas")
                }
            } else {
                Button("Use on Dashboard", systemImage: "square.grid.2x2") { model.useCanvasWidget(board) }
            }
            Divider()
            Button("Arrange cards", systemImage: "rectangle.3.group") {
                if model.changeCanvas(board.arranged(), replacing: board, message: "Cards arranged") {
                    camera = nil
                    mode = .board
                }
            }.disabled(board.cards.count < 2)
            Button("Fit all cards", systemImage: "arrow.up.left.and.arrow.down.right") {
                camera = nil
                mode = .board
            }
            Button("Export .canvas…", systemImage: "square.and.arrow.up") { request = .init(.exportJSON, board) }
                .disabled(board.cards.isEmpty)
            Button("Saved versions…", systemImage: "clock.arrow.circlepath") { request = .init(.versions, board) }
            Divider()
            Button("Delete canvas…", systemImage: "trash", role: .destructive) { removal = .init(original: board) }
        } label: { Image(systemName: "ellipsis.circle") }
            .menuIndicator(.hidden).fixedSize().accessibilityLabel("Canvas actions")
    }

    private var empty: some View {
        ZStack {
            CanvasDots(camera: CanvasCamera())
            VStack(spacing: 14) {
                CanvasIllustration()
                Text("Place the first card").font(.title3.weight(.semibold))
                Text(canLink ? "Link existing work or start with a sticky note." : "Use a sticky note to sketch out your idea.")
                    .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                HStack {
                    Button("Sticky note") { handle(.sticky(.origin)) }
                    if canLink {
                        Button("Add cards", systemImage: "plus") { handle(.add) }.buttonStyle(.borderedProminent)
                    }
                }
            }.padding(.horizontal, 14).panel()
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.mutedInk.opacity(0.035), in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.line))
    }

    private var nextPoint: CanvasBoard.Point {
        if let picked { return board.freePoint(near: picked.position.shifted(320, 0)) }
        return board.freePoint(near: CanvasBoard.Point(camera?.center ?? .zero, snap: 8))
    }

    private func locate(_ id: UUID) {
        guard let card = board.card(id) else { return }
        mode = .board
        selected = id
        connecting = nil
        camera = CanvasCamera(center: card.position.cg, zoom: 1)
    }

    private func handle(_ command: CanvasAction) {
        switch command {
        case .choose(let id):
            if let source = connecting, let id, source != id {
                handle(.link(source, id, board.revision))
            } else {
                selected = id
                connecting = nil
            }
        case .open(let id):
            guard let item = board.card(id) else { return }
            if let ref = item.reference { model.openCanvasRecord(ref) }
            else { request = .init(.sticky(item, item.position), board) }
        case .locate(let id): locate(id)
        case .edit(let id):
            if let item = board.card(id) { request = .init(.move(item), board) }
        case .remove(let id): removal = .init(original: board, card: id)
        case .useMap(let id):
            if let ref = board.card(id)?.reference { model.openMap(ref) }
        case .move(let id, let point, let revision):
            guard board.revision == revision else { model.toast("Canvas changed. Try the move again."); return }
            var next = board
            do {
                try next.move(id, to: point)
                if model.changeCanvas(next, replacing: board, message: "Card moved") {
                    selected = id
                    connecting = nil
                }
            } catch { model.report(error) }
        case .startArrow(let id):
            guard board.cards.count > 1 else { model.toast("Add another card first"); return }
            selected = id
            connecting = id
        case .link(let a, let b, let revision):
            connecting = nil
            guard board.revision == revision, board.card(a) != nil, board.card(b) != nil, a != b else {
                model.toast("Canvas changed. Choose the cards again.")
                return
            }
            let existing = board.arrows.first { ($0.from == a && $0.to == b) || ($0.from == b && $0.to == a) }
            request = .init(.arrow(existing ?? .init(from: a, to: b)), board)
        case .editArrow(let arrow): request = .init(.arrow(arrow), board)
        case .sticky(let point):
            guard canAdd else { model.toast("Create another canvas for more cards"); return }
            request = .init(.sticky(nil, board.freePoint(near: point)), board)
        case .add:
            if canLink && canAdd { request = .init(.picker(nextPoint), board) }
        }
    }
}
