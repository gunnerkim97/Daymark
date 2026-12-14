import SwiftUI
import DaymarkCore

enum WaitReportScope: String, CaseIterable {
    case incoming = "New reports"
    case stale = "Stale receipts"
    case outstanding = "Open tickets"

    func items(_ view: WaitAnalysis) -> [WaitItem] {
        view.board.items.filter { row in
            switch self {
            case .incoming: row.report != nil
            case .stale: view.stale.contains(row.id)
            case .outstanding: row.acceptingReports
            }
        }
    }
}

extension WaitState {
    var ink: Color {
        switch self {
        case .loop: .coral
        case .behind, .unknown: .amber
        case .outside: .iris
        case .ready: .tide
        case .later: .brand
        case .received: .good
        }
    }
    var symbol: String {
        switch self {
        case .loop: "arrow.triangle.2.circlepath"
        case .behind: "lock"
        case .outside: "tray.and.arrow.down"
        case .unknown: "questionmark.circle"
        case .ready: "play.circle"
        case .later: "clock"
        case .received: "checkmark.circle"
        }
    }
}

extension Workspace {
    var waitBoards: [WaitBoard] { enabled(.waits) ? items(WaitBoard.self) : [] }
    var waitLinks: [AgentRun] {
        guard enabled(.agents) else { return [] }
        let hidden = memoryPolicy?.exclusions ?? []
        return items(AgentRun.self).filter { run in
            !run.reviewedMemoryRun && run.diaryAssist != true && run.maskedDraft != true &&
            run.memoryReceiptID == nil && !hidden.contains(.init(run))
        }
    }
    func waitBoard(reports: Bool) -> WaitBoard? {
        let boards = waitBoards
        if reports {
            return boards.first(where: { $0.items.contains { $0.report != nil } }) ??
                boards.first(where: { $0.items.contains { $0.acceptingReports } }) ??
                boards.first(where: { (try? $0.analysis().stale.isEmpty) == false }) ?? boards.first
        }
        return boards.first
    }
    func openWaitBoard(reports: Bool) {
        let board = waitBoard(reports: reports)
        go(.waits, id: board?.id, section: reports && board != nil ? .waitReports : .main)
    }
}

enum WaitPanel: Identifiable {
    case create, rename(WaitBoard), delete(WaitBoard)
    case edit(WaitBoard, WaitItem?)
    case review(WaitBoard, WaitItem, WaitChange, String)
    case trial(WaitBoard, WaitItem)
    case permit(WaitBoard, WaitItem)
    var id: String {
        switch self {
        case .create: "new"
        case .rename: "rename"
        case .delete: "delete"
        case .edit: "edit"
        case .review: "review"
        case .trial: "trial"
        case .permit: "report"
        }
    }
}

struct WaitPage: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    @State private var panel: WaitPanel?
    private var board: WaitBoard? {
        if let id = model.selection { return model.waitBoards.first { $0.id == id } }
        return model.waitBoards.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let board, let view = try? board.analysis() {
                controls(board)
                PageScroll {
                    WaitOverview(view: view, panel: $panel)
                        .padding(.bottom, 18)
                }.id(String(describing: model.location.section) + board.id.uuidString)
            } else {
                empty
            }
        }
        .onChange(of: model.location, initial: true) {
            if model.location.section == .waitNew { panel = .create }
        }
        .sheet(item: $panel) { sheet in
            WaitSheet(panel: sheet).environmentObject(model)
        }
    }

    private func controls(_ board: WaitBoard) -> some View {
        ModuleToolbar {
            Menu {
                ForEach(model.waitBoards) { row in
                    Button(row.title) { model.go(.waits, id: row.id) }
                }
                Divider()
                Button("New board…", systemImage: "plus") { panel = .create }
            } label: {
                Label(board.title, systemImage: "square.stack").fontWeight(.medium).lineLimit(1)
            }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: narrow ? 168 : 235, alignment: .leading)
            Spacer(minLength: 0)
            Button {
                model.go(.waits, id: board.id, section: .waitReports)
            } label: {
                Label("Reports \(board.items.filter { $0.report != nil }.count)", systemImage: "tray")
                    .labelStyle(WaitToolbarLabel(short: narrow)).monospacedDigit()
            }.help("Reports and outstanding tickets")
            Menu {
                Button("New board…") { panel = .create }
                Button("Rename…") { panel = .rename(board) }
                Divider()
                Button("Delete board…", role: .destructive) { panel = .delete(board) }
            } label: { Image(systemName: "ellipsis.circle").font(.system(size: 16)) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel("Board actions")
            Button("Add delivery", systemImage: "plus") { panel = .edit(board, nil) }
                .controlSize(.large).buttonStyle(.borderedProminent).disabled(board.items.count >= WaitBoard.limit)
        }
    }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 14) {
            if !model.waitBoards.isEmpty {
                Text("This board is unavailable.").font(.headline)
                ForEach(model.waitBoards) { row in
                    Button(row.title) { model.go(.waits, id: row.id) }
                }
            } else {
                Label("Team handoffs", systemImage: "arrow.triangle.2.circlepath")
                    .font(.headline).foregroundStyle(.tide)
                Text("What would let work resume?").font(.system(size: 21, weight: .semibold))
                Text("List the deliveries people need from each other. Try an alternative to see who could start first.")
                    .foregroundStyle(.mutedInk).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Button("New board", systemImage: "plus") { panel = .create }
                        .buttonStyle(.borderedProminent).controlSize(.large)
                    Button("Add print team example") { example() }.controlSize(.large)
                }
                Divider()
                Label("Private on this Mac. Adding a board contacts nobody.", systemImage: "lock")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
        }.padding(8).frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func example() {
        do {
            let saved = try WaitService(model.db).create(title: "Print team", example: true)
            model.reload()
            model.go(.waits, id: saved.id)
        } catch { model.report(error) }
    }
}

private struct WaitToolbarLabel: LabelStyle {
    let short: Bool
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 5) {
            configuration.icon
            if !short { configuration.title }
        }
    }
}
