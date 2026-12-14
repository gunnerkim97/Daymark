import SwiftUI
import DaymarkCore

enum UpdateAction: Identifiable {
    case add
    case entry(DecisionUpdateBoard.Row, DecisionUpdateBoard.Version)
    case privacy
    case erase
    var id: String {
        switch self {
        case .add: "add"
        case .entry(let member, let version): member.id.uuidString + version.id.uuidString
        case .privacy: "privacy"
        case .erase: "erase"
        }
    }
}

struct DecisionUpdateGrid: View {
    @EnvironmentObject private var model: Workspace
    let board: DecisionUpdateBoard
    @State private var panel: UpdateAction?
    @State private var filter = UpdateScope.all
    @State private var columnOffset = 0
    @State private var width: CGFloat = 470
    @State private var query = ""

    private var columns: Int { width >= 870 ? 6 : width >= 690 ? 4 : width >= 530 ? 3 : 2 }
    private var shown: [DecisionUpdateBoard.Version] {
        let end = max(1, board.versions.count - columnOffset)
        return Array(board.versions.prefix(end).suffix(columns))
    }
    private var rows: [DecisionUpdateBoard.Row] {
        let people: [DecisionUpdateBoard.Row]
        switch filter {
        case .all: people = board.rows
        case .pending: people = board.pending
        case .waiting: people = board.waiting
        }
        return people.filter { query.isEmpty || $0.name.localizedStandardContains(query) || $0.role.localizedStandardContains(query) }
    }
    private var statusWidth: CGFloat { width >= 530 ? 141 : 100 }
    private var cellWidth: CGFloat { width >= 690 ? 71 : 53 }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ModuleToolbar {
                Button("Decisions", systemImage: "chevron.left") { model.go(.updates) }
                Spacer(minLength: 3)
                if board.tracked {
                    Menu("Options", systemImage: "ellipsis.circle") {
                        Button("Share counts with tools…", systemImage: "number") { panel = .privacy }
                            .disabled(board.problem != nil && !board.shareCounts)
                        Button("Clear conversation log…", systemImage: "trash", role: .destructive) { panel = .erase }
                    }.labelStyle(.iconOnly).fixedSize()
                }
                if board.current != nil {
                    Button("Add person", systemImage: "person.badge.plus") { panel = .add }.buttonStyle(.borderedProminent)
                }
            }
            if let current = board.current {
                PageScroll {
                    VStack(alignment: .leading, spacing: 14) {
                        summary(current)
                        if board.rows.isEmpty {
                            EmptyPanel("Who should know?", symbol: "person.2",
                                       message: "Add people or temporary labels, then record the version each person heard. This never sends a message.")
                                .frame(minHeight: 145)
                            if !board.contactsEnabled {
                                Text("People is off. Linked participants are hidden. Temporary labels still work.")
                                    .font(.callout).foregroundStyle(.mutedInk)
                            }
                        } else {
                            filters
                            if board.rows.count > 8 { TextField("Find a person", text: $query).textFieldStyle(.roundedBorder) }
                            if rows.isEmpty {
                                Text("No matching participants").font(.callout).foregroundStyle(.mutedInk)
                                Button("Show everyone") { filter = .all; query = "" }
                            } else {
                                table(current)
                                legend
                            }
                        }
                    }.padding(.bottom, 18)
                }
            } else {
                EmptyPanel("Review the decision history", symbol: "exclamationmark.triangle",
                           message: board.problem ?? "The source changed.").frame(maxHeight: 185)
                Button("Open decision log") { model.openDecisions(board.id) }
            }
        }.onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .onChange(of: model.pageVisit, initial: true) { _, visit in
                guard visit.location.page == .updates else { return }
                filter = UpdateScope(visit.location.section)
                if case let .updatesMember(id) = visit.location.section,
                   let row = board.row(id), let version = board.current {
                    panel = .entry(row, version)
                    model.location.section = .main
                }
            }
            .sheet(item: $panel) { action in
                DecisionUpdateSheet(board: board, action: action).environmentObject(model)
            }
    }

    private func summary(_ current: DecisionUpdateBoard.Version) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(verbatim: board.topic).font(.headline).lineLimit(2)
                InfoTag("v\(current.number)", color: .noticeInk, dense: true)
                Spacer(minLength: 4)
                Button("History") { model.openDecisions(current.id) }
                if let note = model.item(Note.self, id: current.id) {
                    Button("Revise…") { model.modal = .decision(.init(replacing: note)) }
                }
            }
            Text(verbatim: current.title).font(.system(size: 19, weight: .semibold)).tracking(-0.35)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            TagFlow {
                InfoTag(current.timestamp.formatted(date: .abbreviated, time: .omitted), symbol: "calendar", color: .mutedInk)
                if !board.pending.isEmpty { InfoTag("\(board.pending.count) to tell", color: .amber) }
                if !board.waiting.isEmpty { InfoTag("\(board.waiting.count) awaiting reply", color: .tide) }
                if board.shareCounts { InfoTag("Counts shared", symbol: "number", color: .noticeInk) }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var filters: some View {
        HStack(spacing: 9) {
            Picker("Recipients", selection: $filter) {
                ForEach(UpdateScope.allCases) { Text($0.rawValue).tag($0) }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 294)
            Spacer(minLength: 2)
            if board.versions.count > columns {
                IconButton("Earlier versions", "chevron.left") {
                    columnOffset = min(board.versions.count - columns, columnOffset + columns)
                }.disabled(board.versions.count <= columnOffset + columns)
                IconButton("Later versions", "chevron.right") {
                    columnOffset = max(0, columnOffset - columns)
                }.disabled(columnOffset == 0)
            }
        }
    }

    private func table(_ latest: DecisionUpdateBoard.Version) -> some View {
        let versions = shown
        return LazyVStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text("Person").frame(maxWidth: .infinity, alignment: .leading)
                ForEach(versions) { version in
                    Button {
                        model.openDecisions(version.id)
                    } label: {
                        VStack(spacing: 2) {
                            Text("v\(version.number)").fontWeight(.semibold)
                            Text(version.timestamp, format: .dateTime.month(.abbreviated).day()).font(.caption)
                        }.frame(width: cellWidth).contentShape(Rectangle())
                    }.buttonStyle(.plain).foregroundStyle(version.id == latest.id ? Color.noticeInk : .mutedInk)
                        .help(version.title)
                }
                Text("Latest").frame(width: statusWidth, alignment: .trailing)
            }.font(.callout).foregroundStyle(.mutedInk).monospacedDigit().padding(.bottom, 7)
            ForEach(rows) { row in
                Divider()
                HStack(spacing: 5) {
                    Button { panel = .entry(row, latest) } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: row.name).fontWeight(.medium).lineLimit(1).help(row.name)
                            Text(verbatim: row.secondary).font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                                .help(row.secondary)
                        }.frame(maxWidth: .infinity, minHeight: 37, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    ForEach(versions) { version in
                        let event = row.member.event(version.id)
                        let detail = event.map { $0.state.label + " " + $0.day.formatted(date: .abbreviated, time: .omitted) } ?? "Unknown"
                        Button { panel = .entry(row, version) } label: {
                            Image(systemName: event?.state.symbol ?? "minus")
                                .foregroundStyle(event?.state.tint ?? Color.mutedInk.opacity(0.55))
                                .font(.system(size: 15, weight: .medium)).frame(width: cellWidth, height: 36)
                                .background(version.id == latest.id ? Color.noticeInk.opacity(0.065) : .clear, in: RoundedRectangle(cornerRadius: 8))
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain).help(detail)
                            .accessibilityLabel("\(row.name) \(row.secondary), version \(version.number), \(detail)")
                    }
                    Button { panel = .entry(row, latest) } label: {
                        Text(row.need.label).font(.callout.weight(.medium)).multilineTextAlignment(.trailing)
                            .lineLimit(2).foregroundStyle(row.need.tint)
                            .frame(minHeight: 36).frame(width: statusWidth, alignment: .trailing).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Review the latest version for \(row.name)")
                }.padding(.vertical, 7)
            }
        }.panel(padding: 12)
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 9) {
            TagFlow {
                ForEach(DecisionAudience.State.allCases, id: \.self) { state in
                    InfoTag(state.label, symbol: state.symbol, color: state.tint, dense: true)
                }
                InfoTag("Unknown", symbol: "minus", color: .mutedInk, dense: true)
            }
            Text("Select a cell to record an earlier conversation. Select a name to review the latest change.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }
}

extension DecisionAudience.State {
    var label: String {
        switch self {
        case .told: "Told"
        case .acknowledged: "Acknowledged"
        case .unnecessary: "No update needed"
        }
    }
    var symbol: String {
        switch self {
        case .told: "bubble.left.fill"
        case .acknowledged: "checkmark.circle.fill"
        case .unnecessary: "minus.circle"
        }
    }
    var tint: Color {
        switch self {
        case .told: .tide
        case .acknowledged: .good
        case .unnecessary: .amber
        }
    }
}
