import DaymarkCore
import SwiftUI

enum WatchForm: Identifiable {
    case add(WatchEntry?)
    case link(WatchEntry)
    case task(WatchSession, Int)
    case jump(WatchSession, Int)
    case inspect(WatchSession, Bool)
    case remove(WatchEntry)

    var noteID: UUID? {
        switch self {
        case .add(let entry): return entry?.noteID
        case .link(let entry): return entry.noteID
        case .jump(let session, _), .inspect(let session, _), .task(let session, _): return session.entry.noteID
        case .remove: return nil
        }
    }

    var id: String {
        switch self {
        case .add: return "add"
        case .link: return "link"
        case .task: return "task"
        case .jump: return "jump"
        case .inspect: return "inspect"
        case .remove: return "remove"
        }
    }
}

struct WatchlistPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var form: WatchForm?
    @State private var cache = WatchShelfCache()
    @State private var search = ""

    var body: some View {
        let shelf = cache.read(model)
        Group {
            if let id = model.selection {
                if let source = shelf.sources.first(where: { $0.id == id }) {
                    WatchReader(source: source, show: present).id(source.id)
                } else {
                    VStack(spacing: 14) {
                        EmptyPanel("Source unavailable", symbol: "lock",
                                   message: "Check Library access and private tags. You can still remove saved copies from the source list.")
                            .frame(maxHeight: 115)
                        Button("Show sources") { model.go(.watchlist) }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else if shelf.sources.isEmpty && shelf.unavailable.isEmpty {
                WatchWelcome { present(.add(nil)) }
            } else {
                WatchSourceList(shelf: shelf, search: $search, show: present)
            }
        }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            search = ""
            if visit.location.page == .watchlist, visit.location.section == .watchNew {
                model.location.section = .main
                present(.add(nil))
            }
        }
        .onChange(of: model.prefs.disabled) { _, _ in
            form = nil
            if !model.enabled(.tasks), [.watchTasks, .watchAllTasks].contains(model.location.section) {
                model.location.section = .main
            }
        }
        .onChange(of: model.revision) { _, _ in
            if let id = form?.noteID, !model.watchAllowsNote(id) { form = nil }
        }
        .sheet(item: $form) { sheet in
            switch sheet {
            case .add(let source): WatchCaptureSheet(entry: source)
            case .link(let source): WatchLinkSheet(entry: source)
            case .task(let session, let index): WatchTaskSheet(session: session, index: index)
            case .jump(let session, let index): WatchJumpSheet(session: session, selected: index)
            case .inspect(let session, let old): WatchInspectSheet(session: session, earlier: old)
            case .remove(let entry): WatchRemoveSheet(entry: entry)
            }
        }
    }

    private func present(_ next: WatchForm) { form = next }
}

private struct WatchSourceList: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let shelf: WatchShelf
    @Binding var search: String
    let show: (WatchForm) -> Void

    private var section: PageSection { model.location.section }
    private var tasks: Bool { model.enabled(.tasks) && [.watchTasks, .watchAllTasks].contains(section) }
    private var pending: Bool { section == .watchPending }

    var body: some View {
        VStack(spacing: 13) {
            ModuleToolbar {
                WatchSearch(text: $search, prompt: tasks ? "Find a task or source" : "Find a source")
                    .frame(maxWidth: 360)
                Spacer(minLength: 5)
                Button("Add source", systemImage: "plus") { show(.add(nil)) }
                    .buttonStyle(WatchPrimary()).help("Save a local baseline from a file or Library note")
            }
            HStack(spacing: 9) {
                tile("Sources", "doc.on.doc", shelf.sources.count, .watchInk, selected: !pending && !tasks, .main)
                tile("To review", "text.badge.checkmark", shelf.count, .amber, selected: pending, .watchPending)
                if model.enabled(.tasks) {
                    tile("Open tasks", "checklist", shelf.openTasks.count, .brand, selected: tasks, .watchTasks)
                }
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 13) {
                    if tasks { workTable }
                    else {
                        sourceTable
                        if !pending && !shelf.unavailable.isEmpty { unavailable }
                    }
                }.padding(.bottom, 14)
            }
        }
    }

    private func tile(_ title: String, _ icon: String, _ count: Int, _ tint: Color,
                      selected: Bool, _ target: PageSection) -> some View {
        Button { model.location.section = target; search = "" } label: {
            HStack(spacing: 9) {
                if !narrow {
                    Image(systemName: icon).foregroundStyle(tint).font(.title3)
                        .frame(width: 34, height: 34).background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                }
                Text(verbatim: title).fontWeight(.medium).foregroundStyle(.ink)
                Spacer(minLength: 2)
                Text(count.formatted()).font(.system(size: narrow ? 18 : 23, weight: .semibold))
                    .monospacedDigit().foregroundStyle(tint).fixedSize()
            }.padding(.horizontal, narrow ? 12 : 16).frame(height: narrow ? 50 : 66)
                .background(.paper, in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? tint : .line, lineWidth: selected ? 1.6 : 0.8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            .accessibilityLabel(title == "To review" ? "\(count) changes to review" : "\(count) \(title)")
    }

    @ViewBuilder private var sourceTable: some View {
        let rows = (pending ? shelf.pending : shelf.sources).filter {
            search.isEmpty || $0.title.localizedStandardContains(search)
        }
        if rows.isEmpty {
            if !search.isEmpty { noResults }
            else if pending { empty("All changes reviewed", "Open a source to compare it with a later version.") }
        } else {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 12) {
                    Text("Source").frame(maxWidth: .infinity, alignment: .leading)
                    if !narrow { Text("Last saved").frame(width: 135, alignment: .trailing) }
                    Text("Versions").frame(width: 63, alignment: .trailing)
                    Text("Pending").frame(width: 65, alignment: .trailing)
                    Color.clear.frame(width: 28, height: 1)
                }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk).padding(.bottom, 8)
                ForEach(rows) { row in
                    Divider()
                    HStack(spacing: 12) {
                        Button { model.openWatch(row.entry) } label: {
                            HStack(spacing: 12) {
                                WatchSourceLabel(row: row)
                                if !narrow {
                                    Text(row.date.formatted(.dateTime.month().day().year()))
                                        .frame(width: 135, alignment: .trailing).foregroundStyle(.mutedInk)
                                }
                                Text(row.entry.versions.count.formatted()).frame(width: 63, alignment: .trailing)
                                Text(row.entry.pending.formatted()).fontWeight(.semibold)
                                    .foregroundStyle(row.entry.pending > 0 ? .amber : .mutedInk)
                                    .frame(width: 65, alignment: .trailing)
                            }.monospacedDigit().padding(.vertical, 12).contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open \(row.title)")
                            .accessibilityLabel("\(row.title), \(row.entry.versions.count) versions, \(row.entry.pending) pending changes")
                        Menu {
                            if row.entry.versions.count < WatchEntry.versionLimit {
                                Button("Compare with a new version…", systemImage: "doc.on.doc") { show(.add(row.entry)) }
                            } else {
                                Button("Start another watch…", systemImage: "plus") { show(.add(nil)) }
                            }
                            if model.enabled(.tasks) {
                                Button("Link a task…", systemImage: "link") { show(.link(row.entry)) }
                            }
                            Divider()
                            Button("Remove saved copies…", systemImage: "trash", role: .destructive) { show(.remove(row.entry)) }
                        } label: { Image(systemName: "ellipsis").frame(width: 26, height: 24) }
                            .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
                            .accessibilityLabel("Options for \(row.title)").help("Options for \(row.title)")
                    }
                }
            }.panel(padding: 16)
            Label("Compare when you choose. Daymark never checks the original in the background.", systemImage: "hand.raised")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }

    private var workTable: some View {
        let rows = (section == .watchAllTasks ? shelf.tasks : shelf.openTasks).filter {
            search.isEmpty || $0.task.title.localizedStandardContains(search) || $0.source.title.localizedStandardContains(search)
        }
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Follow-up tasks").font(.headline)
                Spacer()
                Toggle("Include completed", isOn: Binding(
                    get: { section == .watchAllTasks },
                    set: { model.location.section = $0 ? .watchAllTasks : .watchTasks }))
            }
            if rows.isEmpty {
                if search.isEmpty { empty("No open follow-ups", "Create a task while reviewing a change to link it here.") }
                else { noResults }
            }
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    Divider()
                    HStack(spacing: 10) {
                        Button { model.go(.tasks, id: row.id) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: row.task.isDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(row.task.isDone ? .good : .mutedInk)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: row.task.title).fontWeight(.medium)
                                    Text(verbatim: row.source.title).font(.callout).foregroundStyle(.mutedInk)
                                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open \(row.task.title) in Tasks")
                        Text("Version \(row.number)").monospacedDigit().foregroundStyle(.mutedInk)
                            .frame(width: 82, alignment: .trailing)
                        Button("Change \(row.change + 1)") {
                            model.openWatch(row.source.entry, version: row.version, change: row.change)
                        }.monospacedDigit().frame(width: 112, alignment: .trailing)
                    }.padding(.vertical, 12)
                }
            }
        }.panel()
    }

    private var unavailable: some View {
        VStack(alignment: .leading, spacing: 11) {
            Label("Hidden sources", systemImage: "lock").font(.headline)
            Text("Check Library access, privacy tags or deleted notes. You can remove local copies without opening the original.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ForEach(shelf.unavailable) { item in
                Divider()
                HStack {
                    InfoTag("Watch \(item.id.uuidString.prefix(6))", color: .mutedInk)
                    if !narrow { Text("Saved \(item.versions.first?.date.formatted() ?? "")").monospacedDigit() }
                    Spacer()
                    Text(item.versions.count == 1 ? "1 version" : "\(item.versions.count) versions").monospacedDigit()
                    Button("Remove copies…") { show(.remove(item)) }
                }
            }
        }.panel()
    }

    private func empty(_ title: String, _ detail: String) -> some View {
        VStack(spacing: 10) {
            EmptyPanel(title, symbol: "checkmark.circle", message: detail).frame(height: 102)
            Button("Show sources") { model.location.section = .main }
        }.frame(maxWidth: .infinity).padding(.vertical, 16).panel()
    }

    private var noResults: some View {
        EmptyPanel("No matches", symbol: "magnifyingglass", message: "Try another name or clear the search.")
            .frame(height: 150).panel()
    }
}

struct WatchSourceLabel: View {
    let row: WatchRow
    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: row.symbol).font(.system(size: 16)).foregroundStyle(row.tint)
                .frame(width: 34, height: 34).background(row.tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: row.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(row.origin).font(.caption).foregroundStyle(.mutedInk)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WatchSearch: View {
    @Binding var text: String
    let prompt: String
    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
            TextField(prompt, text: $text).textFieldStyle(.plain)
            if !text.isEmpty { IconButton("Clear search", "xmark.circle.fill") { text = "" } }
        }.padding(.horizontal, 10).frame(height: 32).background(.paper, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.line))
    }
}

private struct WatchWelcome: View {
    let action: () -> Void
    @Environment(\.narrowPage) private var narrow

    var body: some View {
        PageScroll {
            VStack(spacing: 16) {
                WatchIllustration().frame(width: 238, height: 101)
                Text("What changed in the brief?").font(.system(size: narrow ? 21 : 25, weight: .semibold))
                Text("Save a local copy of a text file or Library note. When you have a revision, compare the wording, check its citations and turn a change into a task.")
                    .foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                    .lineSpacing(3).fixedSize(horizontal: false, vertical: true).frame(maxWidth: 420)
                Button("Add source", systemImage: "plus", action: action)
                    .buttonStyle(WatchPrimary())
                Label("Only versions you select are saved.", systemImage: "lock")
                    .foregroundStyle(.mutedInk).font(.callout)
            }.padding(.vertical, narrow ? 10 : 42).frame(maxWidth: .infinity).panel()
        }
    }
}

private struct WatchIllustration: View {
    var body: some View {
        HStack(spacing: 13) {
            page(.coral, shorter: true)
            Image(systemName: "arrow.right").font(.title3.weight(.semibold)).foregroundStyle(.mutedInk)
            page(.watchInk, shorter: false)
        }.accessibilityHidden(true)
    }

    private func page(_ tint: Color, shorter: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(0..<5) { index in
                Capsule().fill(index == 2 ? tint : .mutedInk.opacity(0.24))
                    .frame(width: index == 2 && shorter ? 31 : (index == 4 ? 42 : 57), height: 5)
                    .background {
                        if index == 2 { RoundedRectangle(cornerRadius: 3).fill(tint.opacity(0.16)).padding(-4) }
                    }
            }
        }.padding(15).background(.canvas, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.line))
    }
}
