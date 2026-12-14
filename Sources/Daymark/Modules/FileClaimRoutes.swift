import DaymarkCore
import SwiftUI

enum FileClaimDestination: Equatable {
    case all, blocked, ready, owners, review, newRepository
    case worker(UUID), compose(UUID)
    case dispute(owner: UUID, path: String)

    var title: String {
        switch self {
        case .all: "All workers"
        case .newRepository: "Add repository"
        case .blocked: "Blocked"
        case .ready: "Ready to retry"
        case .owners: "Files held"
        case .review: "Review"
        case .worker, .compose: "Worker"
        case .dispute: "Competing requests"
        }
    }

    var color: Color {
        switch self {
        case .blocked, .dispute: .amber
        case .ready: .good
        case .owners: .tide
        case .review: .iris
        default: .brand
        }
    }

    var symbol: String {
        switch self {
        case .blocked, .dispute: "arrow.triangle.merge"
        case .ready: "arrow.clockwise.circle"
        case .owners: "doc.on.doc"
        case .review: "clock.badge.exclamationmark"
        default: "person.2"
        }
    }

    func amount(_ counts: FileClaimCounts) -> Int {
        switch self {
        case .blocked: counts.blocked
        case .ready: counts.ready
        case .owners: counts.files
        case .review: counts.review
        default: 0
        }
    }

    var shortLabel: String {
        switch self {
        case .blocked: "Blocked requests"
        case .ready: "Ready requests"
        case .review: "Workers to review"
        default: title
        }
    }

    var unit: String {
        switch self {
        case .blocked: "blocked requests"
        case .ready: "requests ready to retry"
        case .owners: "files held"
        case .review: "workers to review"
        default: "workers"
        }
    }

    func rows(_ index: FileClaimIndex) -> [FileClaimIndex.Entry] {
        switch self {
        case .all, .compose, .newRepository: index.entries.sorted { $0.priority < $1.priority }
        case .blocked: index.blocked
        case .ready: index.ready
        case .owners: index.owners
        case .review: index.review
        case .worker(let id): index.entries.filter { $0.id == id }
        case .dispute(let owner, let path):
            index.blocked.filter { entry in
                entry.conflicts.contains { $0.ownerID == owner && $0.held.utf8.elementsEqual(path.utf8) }
            }
        }
    }
}

extension FileClaimIndex.Entry {
    var priority: Int {
        if !conflicts.isEmpty { return 0 }
        if review != nil { return 1 }
        if ready { return 2 }
        if slot.held != nil { return 3 }
        return 4
    }

    var state: (String, Color) {
        switch priority {
        case 0: ("Blocked", .amber)
        case 1: ("Review", .iris)
        case 2: ("Ready", .good)
        case 3: ("Holding", .tide)
        default: ("CLI access", .mutedInk)
        }
    }

    var reference: String { String(id.uuidString.prefix(8)) }
}

extension Workspace {
    var fileClaimIndexes: [FileClaimIndex] {
        guard enabled(.claims), enabled(.agents) else { return [] }
        let boards = items(FileClaimBoard.self)
        guard !boards.isEmpty else { return [] }
        let runs = Dictionary(uniqueKeysWithValues: items(AgentRun.self).map { ($0.id, $0) })
        return boards.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            .map { FileClaimIndex(board: $0, runsByID: runs, now: now) }
    }

    func showClaims(_ target: FileClaimDestination, board: UUID? = nil) {
        guard enabled(.agents) else { go(.settings, section: .modules); return }
        go(.claims, id: board, section: .claims(target))
    }
}

/// Stay out of an unrelated worker's way. The person explicitly named the
/// repository for this run, or another active worker on the same task.
struct FileClaimWorkerLink: View {
    @EnvironmentObject private var model: Workspace
    let run: AgentRun

    var body: some View {
        let boards = model.items(FileClaimBoard.self).filter { board in
            if board.slot(run.id)?.worker == FileClaimWorker(run) { return board.slots.count > 1 }
            guard model.enabled(.tasks), let taskID = run.taskID, FileClaimWorker.eligible(run) else { return false }
            return board.slots.contains { slot in
                slot.worker.taskID == taskID && slot.worker.matches(model.item(AgentRun.self, id: slot.id))
            }
        }
        if let board = boards.first {
            if boards.count == 1 {
                Button { open(board) } label: {
                    HStack {
                        Label(board.slot(run.id) == nil ? "Claim files" : "File claims", systemImage: ModuleID.claims.symbol)
                        Spacer(minLength: 4)
                        Text(board.name).font(.callout).lineLimit(1).foregroundStyle(.mutedInk)
                        Image(systemName: "chevron.right").imageScale(.small)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).foregroundStyle(.tide).help("Review file claims in \(board.name)")
            } else {
                Menu("File claims", systemImage: ModuleID.claims.symbol) {
                    ForEach(boards) { board in Button(board.name) { open(board) } }
                }
            }
        }
    }

    private func open(_ board: FileClaimBoard) {
        model.showClaims(board.slot(run.id) == nil ? .compose(run.id) : .worker(run.id), board: board.id)
    }
}
