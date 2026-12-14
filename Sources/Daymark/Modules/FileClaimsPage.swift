import DaymarkCore
import SwiftUI

struct FileClaimDialog: Identifiable {
    enum Kind {
        case repository
        case plan
        case access
        case review(FileClaimAction)
    }
    let id = UUID()
    let kind: Kind
    var board: FileClaimBoard?
    var worker: FileClaimWorker?
}

struct FileClaimsPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var dialog: FileClaimDialog?
    @State private var expanded: [UUID: UUID] = [:]
    @State private var collapsed = Set<UUID>()
    @State private var guide = false

    private var target: FileClaimDestination {
        if case .claims(let value) = model.location.section { return value }
        return .all
    }

    var body: some View {
        let indexes = model.fileClaimIndexes
        let selected = model.location.id
        let scope = indexes.filter { selected == nil || selected == $0.board.id }
        Group {
            if !model.enabled(.agents) || !model.enabled(.claims) {
                message("Enable Agents and File claims", "Both modules are needed to identify the workers.", "Open Settings") {
                    model.go(.settings, section: .modules)
                }
            } else if selected != nil && scope.isEmpty {
                message("Repository removed", "This shortcut points to a repository that is no longer here.", "All repositories") {
                    model.showClaims(.all)
                }
            } else if indexes.isEmpty {
                introduction
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    toolbar(indexes, selection: selected)
                    PageScroll {
                        VStack(alignment: .leading, spacing: 14) {
                            totals(FileClaimCounts(scope))
                            let visible = scope.filter { target == .all || !target.rows($0).isEmpty }
                            if target != .all && !visible.isEmpty { filter }
                            if visible.isEmpty {
                                message("No matching workers", "A former request may have changed. Check all workers to see the latest plans.", "Show all workers") {
                                    model.showClaims(.all, board: selected)
                                }
                            }
                            ForEach(visible, id: \.board.id) { index in
                                repository(index)
                            }
                        }.padding(.bottom, 8)
                    }.id(model.pageVisit.location.id?.uuidString ?? "all")
                }
            }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            guard visit.location.page == .claims else { return }
            expanded = [:]
            collapsed = []
            if target == .newRepository {
                model.location.section = .claims(.all)
                dialog = FileClaimDialog(kind: .repository)
            } else if case .compose(let runID) = target {
                model.location.section = .claims(.all)
                guard let board = scope.first?.board, board.id == selected,
                      let run = model.item(AgentRun.self, id: runID), FileClaimWorker.eligible(run) else {
                    model.toast("The worker or repository changed. Review current claims.")
                    return
                }
                dialog = FileClaimDialog(kind: .plan, board: board, worker: FileClaimWorker(run))
            }
        }
        .onChange(of: model.prefs.disabled) { _, value in
            if !value.isDisjoint(with: [.agents, .claims]) { dialog = nil }
        }
        .sheet(item: $dialog) { item in FileClaimEditor(dialog: item) }
    }

    private func toolbar(_ indexes: [FileClaimIndex], selection: UUID?) -> some View {
        ModuleToolbar {
            Menu {
                Button("All repositories") { model.showClaims(.all) }
                Divider()
                ForEach(indexes, id: \.board.id) { index in
                    Button(index.board.name) { model.showClaims(.all, board: index.board.id) }
                }
            } label: {
                let name = indexes.first { $0.board.id == selection }?.board.name
                Label(name ?? "All repositories", systemImage: "folder")
                    .lineLimit(1).truncationMode(.middle).help(name ?? "All repositories")
            }.frame(maxWidth: 280, alignment: .leading)
            Spacer(minLength: 2)
            IconButton("How file claims work", "questionmark.circle") { guide.toggle() }
                .popover(isPresented: $guide) { FileClaimGuide().padding(18).frame(width: 355) }
            Button("Add repository", systemImage: "plus") { dialog = FileClaimDialog(kind: .repository) }.fixedSize()
        }
    }

    private var introduction: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 17) {
                Label("Coordinate edits across branches", systemImage: ModuleID.claims.symbol)
                    .font(.system(size: 18, weight: .semibold)).foregroundStyle(.tide)
                FileClaimGuide()
                Divider()
                Button("Add repository", systemImage: "plus") { dialog = FileClaimDialog(kind: .repository) }
                    .buttonStyle(.borderedProminent)
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
        }
    }

    private func message(_ title: String, _ text: String, _ label: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            EmptyPanel(title, symbol: ModuleID.claims.symbol, message: text).frame(minHeight: 95)
            Button(label, action: action)
        }.frame(maxWidth: .infinity).panel()
    }

    private func totals(_ counts: FileClaimCounts) -> some View {
        HStack(spacing: 9) {
            ForEach(Array([FileClaimDestination.blocked, .ready, .owners, .review].enumerated()), id: \.offset) { _, value in
                FileClaimMeter(target: value, counts: counts, selected: target == value) {
                    model.showClaims(target == value ? .all : value, board: model.location.id)
                }
            }
        }
    }

    private var filter: some View {
        HStack(spacing: 9) {
            Label(target.title, systemImage: target.symbol).fontWeight(.semibold).foregroundStyle(target.color)
            if case .dispute(_, let path) = target {
                Text(verbatim: path).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle).help(path)
            }
            Spacer(minLength: 1)
            Button("All workers") { model.showClaims(.all, board: model.location.id) }.fixedSize()
        }
    }

    private func repository(_ index: FileClaimIndex) -> some View {
        let board = index.board
        let rows = target.rows(index)
        let hasWorkers = model.items(AgentRun.self).contains(where: FileClaimWorker.eligible)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.tide)
                Text(verbatim: board.name).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                    .truncationMode(.middle).help(board.name)
                if board.sharesCounts {
                    InfoTag("Counts shared", color: .iris, dense: true).fixedSize()
                }
                Spacer(minLength: 0)
                IconButton("Settings for \(board.name)", "slider.horizontal.3") {
                    dialog = FileClaimDialog(kind: .repository, board: board)
                }
                if hasWorkers {
                    Button("Claim files", systemImage: "doc.badge.plus") {
                        dialog = FileClaimDialog(kind: .plan, board: board)
                    }.fixedSize().help("Choose an agent run and enter a file plan for \(board.name)")
                } else {
                    Button("Open Agents") { model.go(.agents, section: .workerStatus) }.fixedSize()
                }
            }
            if rows.isEmpty {
                Text(hasWorkers ? "Choose a worker to claim relative paths or grant CLI access." :
                        "Start a run in Agents or register a cooperating worker with daymarkctl.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                FileClaimColumns()
                ForEach(rows) { entry in
                    let isOpen = isExpanded(index, entry)
                    Divider()
                    Button { toggle(board, entry, isOpen) } label: {
                        FileClaimColumns(entry: entry, isOpen: isOpen)
                    }.buttonStyle(.plain).help("\(isOpen ? "Hide" : "Show") plan for \(entry.label)\n\(entry.id.uuidString)")
                    if isOpen {
                        FileClaimDetail(index: index, entry: entry, target: target) { kind in
                            dialog = FileClaimDialog(kind: kind, board: board, worker: entry.slot.worker)
                        }
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func isExpanded(_ index: FileClaimIndex, _ entry: FileClaimIndex.Entry) -> Bool {
        let board = index.board.id
        guard !collapsed.contains(board) else { return false }
        if let selected = expanded[board] { return selected == entry.id }
        switch target {
        case .all: return index.blocked.first?.id == entry.id
        default: return target.rows(index).first?.id == entry.id
        }
    }

    private func toggle(_ board: FileClaimBoard, _ entry: FileClaimIndex.Entry, _ isOpen: Bool) {
        if isOpen { collapsed.insert(board.id) }
        else { collapsed.remove(board.id); expanded[board.id] = entry.id }
    }
}

private struct FileClaimColumns: View {
    @Environment(\.narrowPage) private var narrow
    var entry: FileClaimIndex.Entry?
    var isOpen = false

    var body: some View {
        HStack(spacing: 9) {
            if let entry {
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: entry.label).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(entry.reference).font(.system(size: 11, design: .monospaced))
                        if let run = entry.run, FileClaimWorker(run) == entry.slot.worker {
                            Text(verbatim: run.title).lineLimit(1)
                        }
                    }.font(.callout).foregroundStyle(.mutedInk)
                }.frame(maxWidth: .infinity, alignment: .leading)
                InfoTag(entry.state.0, color: entry.state.1).frame(width: 86, alignment: .leading)
                number(entry.slot.held, width: narrow ? 44 : 68)
                number(entry.slot.waiting, width: narrow ? 65 : 88)
                Image(systemName: isOpen ? "chevron.up" : "chevron.down")
                    .foregroundStyle(.mutedInk).font(.caption).frame(width: 17)
            } else {
                Text("Worker").frame(maxWidth: .infinity, alignment: .leading)
                Text("Status").frame(width: 86, alignment: .leading)
                Text("Held").frame(width: narrow ? 44 : 68, alignment: .trailing)
                Text("Requested").frame(width: narrow ? 65 : 88, alignment: .trailing)
                Color.clear.frame(width: 17, height: 1)
            }
        }
        .font(.system(size: 12, weight: .medium)).foregroundStyle(entry == nil ? Color.mutedInk : .ink)
        .contentShape(Rectangle())
    }

    private func number(_ plan: FileClaimPlan?, width: CGFloat) -> some View {
        Text(plan.map { $0.paths.count.formatted() } ?? "—").font(.body.weight(.medium)).monospacedDigit()
            .foregroundStyle(plan == nil ? Color.mutedInk : .ink)
            .frame(width: width, alignment: .trailing)
            .accessibilityLabel("\(plan?.paths.count ?? 0) files")
    }
}

private struct FileClaimGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            step("folder", "One name per repository", "Use the same name for every branch. Daymark never opens or scans these paths.")
            step("doc.on.doc", "Claim a complete plan", "Paste one relative path per line for an agent run. If any file is taken, the whole request waits. Current claims stay in place.")
            step("clock", "Check before handing off", "Claims are agreements among workers. They never lock files or expire. Check in after 12 hours or when a run ends.")
            step("terminal", "Optional CLI access", "Authorize a specific external run to update its own plan. Activity hooks alone cannot claim anything.")
        }
    }

    private func step(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: icon).foregroundStyle(.tide).frame(width: 19)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).fontWeight(.semibold)
                Text(text).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
