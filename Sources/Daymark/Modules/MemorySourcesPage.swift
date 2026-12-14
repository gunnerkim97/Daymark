import SwiftUI
import DaymarkCore

private enum MemorySourceTab: String, CaseIterable {
    case indexed = "Indexed", folders = "Folders", privateItems = "Private choices", exclusions = "Excluded"
}

extension MemorySourceKey {
    var label: String {
        switch kind {
        case Note.kind: "Note"
        case Project.kind: "Project"
        case WorkItem.kind: "Task"
        case OutcomeGoal.kind: "Goal"
        case MemoryEntry.kind: "Entry"
        case DiaryEntry.kind: "Diary"
        case MemoryFile.kind: "File"
        case AgentRun.kind: "Agent run"
        case DailyRecord.kind: "Reflection"
        case ResearchQuestion.kind: "Question"
        case FocusSession.kind: "Focus"
        case BriefPlan.kind: "Priority"
        case Playbook.kind: "Playbook"
        case RoutineRun.kind: "Routine run"
        case Routine.kind: "Routine"
        default: "Record"
        }
    }
}

struct MemorySourcesPage: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @EnvironmentObject private var shelf: MemoryShelf
    @State private var tab: MemorySourceTab = .indexed
    @State private var search = ""
    @State private var offset = 0
    @State private var values: [MemorySourceSummary]?
    @State private var error: String?
    @State private var change: MemoryAccessChange?
    @State private var pending = false
    private let length = 30

    init(folders: Bool = false) {
        _tab = State(initialValue: folders ? .folders : .indexed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack { tabs; Spacer(minLength: 12); controls }
                VStack(alignment: .leading, spacing: 10) { tabs; controls }
            }
            if let error { MemoryNotice(error) }
            switch tab {
            case .indexed: indexed
            case .folders: MemoryCollectionPane()
            case .privateItems:
                MemoryPrivatePicker(change: $change)
            case .exclusions:
                exclusions
            }
        }
        .disabled(pending)
        .onChange(of: search) { offset = 0 }
        .onChange(of: desk.project) {
            offset = 0
            if tab != .folders { tab = .indexed }
        }
        .modifier(MemoryAccessConfirmation(change: $change, busy: $pending, error: $error))
    }

    private var tabs: some View {
        Picker("Sources", selection: $tab) {
            ForEach(MemorySourceTab.allCases, id: \.self) { item in Text(item.rawValue).tag(item) }
        }.pickerStyle(.segmented).labelsHidden().fixedSize()
    }
    private var controls: some View {
        HStack {
            Button("Settings", systemImage: "slider.horizontal.3") { desk.panel = .settings }
            Button("Import files", systemImage: "folder.badge.plus") { desk.panel = .files }
        }.fixedSize()
    }

    private var indexed: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.mutedInk)
                TextField("Filter by title", text: $search).textFieldStyle(.plain)
                if !search.isEmpty {
                    Button("Clear", systemImage: "xmark.circle.fill") { search = "" }
                        .labelStyle(.iconOnly).buttonStyle(.plain)
                }
                if let values { MemoryPager(offset: $offset, rows: values.count, page: length) }
            }.frame(minHeight: 26)
            Divider()
            if let values {
                if values.isEmpty {
                    EmptyPanel("No matching sources", symbol: "books.vertical",
                               message: "Choose categories in Settings, add a memory or check the current project filter.")
                        .frame(minHeight: 170)
                } else {
                    HStack {
                        Text("Source")
                        Spacer()
                        Text("Excerpts").padding(.trailing, 23)
                    }.font(.caption).foregroundStyle(.mutedInk)
                    ForEach(values.prefix(length)) { source in
                        Button {
                            desk.panel = .source(source.key)
                        } label: {
                            HStack(spacing: 12) {
                                InfoTag(source.key.label, color: .memoryInk, dense: true)
                                    .frame(width: 78, alignment: .leading)
                                Text(source.title).lineLimit(2).multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(source.count.formatted()).monospacedDigit().fontWeight(.medium)
                                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                    .frame(width: 11)
                            }.frame(minHeight: 31).contentShape(Rectangle())
                        }.buttonStyle(.plain).help(source.title)
                        Divider()
                    }
                }
            } else if error == nil { ProgressView().frame(maxWidth: .infinity, minHeight: 140) }
        }.panel()
        .task(id: "\(desk.project?.uuidString ?? "")-\(shelf.revision)-\(offset)-\(search)") {
            values = nil
            error = nil
            let project = desk.project, term = search, start = offset, count = length + 1
            do {
                if !term.isEmpty { try await Task.sleep(for: .milliseconds(165)) }
                let rows = try await model.memoryJob { try $0.sources(project: project, search: term, limit: count, offset: start) }
                values = rows
                if rows.isEmpty && start > 0 { offset = 0 }
            } catch { if !Task.isCancelled { self.error = error.localizedDescription } }
        }
    }

    @ViewBuilder private var exclusions: some View {
        if let policy = model.memoryPolicy {
            VStack(alignment: .leading, spacing: 12) {
                Text("Excluded across the workspace").font(.headline)
                Text("Excluded sources are identified by type and ID so their text stays out of memory. Allowing a private record still requires selection of an exact version.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if policy.exclusions.isEmpty {
                    EmptyPanel("No exclusions", symbol: "hand.raised", message: "Open an indexed source to exclude it.")
                        .frame(minHeight: 124)
                } else {
                    ForEach(policy.exclusions.sorted { $0.key < $1.key }, id: \.key) { key in
                        Divider()
                        HStack {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(key.label).fontWeight(.medium)
                                Text(key.id.uuidString).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                    .foregroundStyle(.mutedInk)
                            }
                            Spacer()
                            IconButton("Find saved copies linked to this source", "externaldrive") {
                                desk.panel = .copies(key)
                            }
                            Button("Remove exclusion") {
                                var next = policy
                                next.exclusions.remove(key)
                                change = .init(title: "Remove this exclusion?", detail: "The record can return to memory under the active source settings.", policy: next)
                            }
                        }
                    }
                }
            }.panel()
        }
    }
}

struct MemoryAccessChange: Identifiable {
    let id = UUID()
    let title: String
    let detail: String
    let policy: MemoryPolicy
}

struct MemoryAccessConfirmation: ViewModifier {
    @EnvironmentObject private var model: Workspace
    @Binding var change: MemoryAccessChange?
    @Binding var busy: Bool
    @Binding var error: String?
    var completion: (() -> Void)?

    func body(content: Content) -> some View {
        content.alert(change?.title ?? "Update access?",
                      isPresented: Binding(get: { change != nil }, set: { if !$0 { change = nil } }),
                      presenting: change) { item in
            Button("Cancel", role: .cancel) {}
            Button("Update access") { apply(item.policy) }
        } message: { item in
            Text(item.detail + "\n\nThe index will be rebuilt and retrieval history cleared. Already exported or sent copies will remain outside Daymark.")
        }
    }
    private func apply(_ policy: MemoryPolicy) {
        error = nil
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.memoryJob { try $0.configure(policy) }
                model.reload()
                completion?()
                model.toast("Memory access updated")
            } catch let problem { error = problem.localizedDescription }
        }
    }
}
