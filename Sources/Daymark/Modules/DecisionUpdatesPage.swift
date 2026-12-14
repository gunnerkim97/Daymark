import SwiftUI
import DaymarkCore

extension ShapeStyle where Self == Color {
    static var noticeInk: Color { Color.adaptive(0x81408A, 0xD9A0E1) }
}

extension UpdateNeed {
    var tint: Color {
        switch self {
        case .introduction: .noticeInk
        case .correction: .amber
        case .waiting: .tide
        case .acknowledged: .good
        case .unnecessary: .mutedInk
        }
    }
    var symbol: String {
        switch self {
        case .introduction: "circle.dashed"
        case .correction: "arrow.triangle.2.circlepath"
        case .waiting: "bubble.left.fill"
        case .acknowledged: "checkmark.circle.fill"
        case .unnecessary: "minus.circle"
        }
    }
}

struct UpdateBoards<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    @ViewBuilder let content: ([DecisionUpdateBoard]) -> Content
    private struct Key: Equatable {
        let decisions: UUID?
        let directory: UUID?
        let people: Bool
        let saved: UUID?
    }
    var body: some View {
        let people = model.enabled(.people)
        let topics = model.decisions
        let directory = people ? model.items(PersonRecord.self) : nil
        let saved = model.items(DecisionAudience.self)
        let key = Key(decisions: model.stamp(Note.self), directory: people ? model.stamp(PersonRecord.self) : nil,
                      people: people, saved: model.stamp(DecisionAudience.self))
        WidgetProjection(key: key, compute: {
            DecisionUpdateBoard.list(index: topics, audiences: saved, contacts: directory)
        }) { values in content(values) }
    }
}

enum UpdateScope: String, CaseIterable, Identifiable {
    case all = "All", pending = "To tell", waiting = "Awaiting reply"
    var id: String { rawValue }
    var section: PageSection {
        switch self {
        case .all: .main
        case .pending: .updatesNeeded
        case .waiting: .updatesWaiting
        }
    }
    init(_ section: PageSection) {
        switch section {
        case .updatesNeeded: self = .pending
        case .updatesWaiting: self = .waiting
        default: self = .all
        }
    }
}

struct DecisionUpdatesPage: View {
    @EnvironmentObject private var model: Workspace

    var body: some View {
        if !model.enabled(.library) {
            VStack(spacing: 14) {
                EmptyPanel("Library is turned off", symbol: "books.vertical",
                           message: "Enable Library to review the decisions and conversations here.")
                    .frame(maxHeight: 140)
                Button("Open Settings") { model.go(.settings) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            UpdateBoards { boards in
                if let id = model.selection {
                    if let board = boards.first(where: { $0.id == id }) {
                        DecisionUpdateGrid(board: board).id(id)
                    } else {
                        VStack(spacing: 14) {
                            EmptyPanel("Decision unavailable", symbol: "rectangle.on.rectangle.slash",
                                       message: "The original may have been removed or retired.").frame(maxHeight: 135)
                            Button("View all decisions") { model.go(.updates) }
                        }.frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                } else if boards.isEmpty {
                    VStack(spacing: 15) {
                        Image(systemName: "megaphone").font(.system(size: 34)).foregroundStyle(.noticeInk)
                        Text("Who heard the old plan?").font(.title2.weight(.semibold))
                        Text("Record a decision in Library, then come back to note who heard it. If the plan changes, you can see whom to update. Daymark never sends messages.")
                            .multilineTextAlignment(.center).foregroundStyle(.mutedInk)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 350)
                        Button("New decision", systemImage: "plus") { model.modal = .decision(.init()) }
                            .buttonStyle(.borderedProminent)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    UpdateList(boards: boards)
                }
            }
        }
    }
}

private struct UpdateList: View {
    @EnvironmentObject private var model: Workspace
    let boards: [DecisionUpdateBoard]
    @State private var query = ""
    private var scope: UpdateScope { .init(model.location.section) }

    var body: some View {
        let rows = boards.filter { board in
            if scope == .pending && board.pending.isEmpty { return false }
            if scope == .waiting && board.waiting.isEmpty { return false }
            return query.isEmpty || board.topic.localizedStandardContains(query) ||
                board.current?.title.localizedStandardContains(query) == true
        }
        VStack(alignment: .leading, spacing: 13) {
            ModuleToolbar {
                Picker("People to contact", selection: Binding(get: { scope }, set: { model.location.section = $0.section })) {
                    ForEach(UpdateScope.allCases) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 295)
                Spacer(minLength: 4)
                Button("New decision", systemImage: "plus") { model.modal = .decision(.init()) }
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(spacing: 16) {
                        metric(boards.reduce(0) { $0 + $1.pending.count }, "To tell", .amber, .pending)
                        Divider()
                        metric(boards.reduce(0) { $0 + $1.waiting.count }, "Awaiting reply", .tide, .waiting)
                        Divider()
                        metric(boards.count, "Decisions", .noticeInk, .all)
                    }.fixedSize(horizontal: false, vertical: true).panel()
                    if boards.count > 6 { TextField("Find a decision", text: $query).textFieldStyle(.roundedBorder) }
                    if rows.isEmpty {
                        EmptyPanel("Nothing matches", symbol: "checkmark.circle",
                                   message: "Choose All or try another search.").frame(minHeight: 140)
                    } else {
                        HStack(spacing: 9) {
                            Text("Decision").frame(maxWidth: .infinity, alignment: .leading)
                            Text("Version").frame(width: 54, alignment: .trailing)
                            Text("To tell").frame(width: 54, alignment: .trailing)
                            Text("Waiting").frame(width: 62, alignment: .trailing)
                            Color.clear.frame(width: 12, height: 1)
                        }.padding(.horizontal, 15).font(.callout).foregroundStyle(.mutedInk)
                        LazyVStack(spacing: 8) {
                            ForEach(rows) { board in
                                Button { model.go(.updates, id: board.id, section: scope.section) } label: {
                                    HStack(spacing: 9) {
                                        VStack(alignment: .leading, spacing: 5) {
                                            Text(verbatim: board.topic).font(.headline).lineLimit(1).help(board.topic)
                                            Text(verbatim: board.current?.title ?? board.problem ?? "Review history")
                                                .font(.callout).foregroundStyle(.mutedInk).lineLimit(2)
                                                .fixedSize(horizontal: false, vertical: true)
                                        }.frame(maxWidth: .infinity, alignment: .leading)
                                        Text(board.current.map { "v\($0.number)" } ?? "—")
                                            .frame(width: 54, alignment: .trailing)
                                        if board.tracked {
                                            Text(board.current == nil ? "—" : board.pending.count.formatted())
                                                .foregroundStyle(board.pending.isEmpty ? Color.mutedInk : .amber)
                                                .frame(width: 54, alignment: .trailing)
                                            Text(board.current == nil ? "—" : board.waiting.count.formatted())
                                                .foregroundStyle(board.waiting.isEmpty ? Color.mutedInk : .tide)
                                                .frame(width: 62, alignment: .trailing)
                                        } else {
                                            Text("Add people").font(.callout).foregroundStyle(.brand)
                                                .frame(width: 125, alignment: .trailing)
                                        }
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                            .frame(width: 12)
                                    }.monospacedDigit().contentShape(Rectangle()).panel(padding: 15)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }.padding(.bottom, 15)
            }
        }
    }

    private func metric(_ count: Int, _ title: String, _ tint: Color, _ value: UpdateScope) -> some View {
        Button { model.location.section = value.section; query = "" } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(count.formatted()).font(.system(size: 25, weight: .semibold, design: .rounded))
                    .monospacedDigit().foregroundStyle(tint)
                Text(title).font(.callout.weight(.medium)).foregroundStyle(.mutedInk).lineLimit(1)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
