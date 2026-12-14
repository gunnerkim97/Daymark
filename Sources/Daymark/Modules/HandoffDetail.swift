import SwiftUI
import DaymarkCore

extension TaskHandoff.Target.Kind {
    var module: ModuleID {
        switch self {
        case .note: return .library
        case .question: return .research
        case .run: return .agents
        }
    }

    var symbol: String {
        switch self {
        case .note: return "doc.text"
        case .question: return "text.magnifyingglass"
        case .run: return "waveform"
        }
    }

    var tint: Color {
        switch self {
        case .note: return .tide
        case .question: return .iris
        case .run: return .brand
        }
    }
}

extension Workspace {
    func finishBookmark(_ receipt: HandoffService.Receipt) {
        reload()
        modal = nil
        toast(receipt.after == nil ? "Bookmark cleared" : "Task bookmarked") { [weak self] in
            self?.write { db in try HandoffService(database: db).undo(receipt) }
        }
    }
}

struct HandoffDetail: View {
    @EnvironmentObject private var model: Workspace
    let mark: TaskHandoff
    let back: () -> Void
    let edit: (WorkItem) -> Void
    @State private var sources: [UUID: HandoffService.Source] = [:]
    @State private var received: Read?
    @State private var problem: String?
    @State private var readError = false
    @State private var confirmingClear = false

    private struct Read: Equatable {
        let stamp: Int
        let revision: UUID
        let disabled: Set<ModuleID>
    }
    private var task: WorkItem? { model.dependencies.items[mark.taskID] }
    private var live: Read { Read(stamp: model.revision, revision: mark.revision, disabled: model.prefs.disabled) }

    var body: some View {
        let record = task
        let key = live
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button("All bookmarks", systemImage: "chevron.left", action: back)
                    .buttonStyle(.plain).foregroundStyle(.brand)
                Spacer()
                Text(mark.savedAt, format: .dateTime.month(.abbreviated).day().hour().minute())
                    .font(.callout).foregroundStyle(.mutedInk)
                    .help(mark.savedAt.formatted(date: .long, time: .shortened))
                if let record, !record.isDone {
                    Button("Edit…") { edit(record) }
                }
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 10) {
                    if let record {
                        HStack(alignment: .top, spacing: 9) {
                            Text(record.title).font(.system(size: 18, weight: .semibold))
                                .tracking(-0.25).lineLimit(2).help(record.title)
                            Spacer(minLength: 0)
                            InfoTag(record.progressLabel, color: record.isDone ? .good : .brand).fixedSize()
                        }
                    } else {
                        Label("Task unavailable", systemImage: "questionmark.circle").font(.headline).foregroundStyle(.amber)
                        Text("The original task is missing. Import it to reconnect the bookmark, or keep the next action as a reference.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    }
                    HandoffActionCard(mark: mark, task: record)
                    if !mark.links.isEmpty {
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 8) {
                                Text("Saved links").font(.headline)
                                InfoTag(String(mark.links.count), color: .mutedInk, dense: true)
                            }
                            ForEach(mark.links) { link in
                                HandoffSourceRow(link: link,
                                                 source: sources[link.id],
                                                 loaded: received == key, failed: readError)
                            }
                        }
                    } else if let record, !record.isDone, TaskHandoff.Target.Kind.allCases.contains(where: { model.enabled($0.module) }) {
                        Button("Add links…", systemImage: "link") { edit(record) }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
            }
            if let problem {
                Text(problem).foregroundStyle(.coral).font(.callout).lineLimit(3)
            }
            Divider()
            if confirmingClear {
                HStack(spacing: 10) {
                    Text("Remove the bookmark and keep the task?").font(.callout).lineLimit(2)
                    Spacer()
                    Button("Cancel") { confirmingClear = false }.keyboardShortcut(.cancelAction)
                    Button("Remove") { clear() }.buttonStyle(.borderedProminent).tint(.coral)
                }
            } else {
                HStack {
                    Button("Clear bookmark") { confirmingClear = true }
                        .help("Remove this bookmark and keep the task and linked records")
                    Spacer()
                    Button("Close") { model.modal = nil }.keyboardShortcut(.cancelAction)
                    if let record {
                        if !record.isDone, model.enabled(.focus),
                           model.currentSession == nil || model.currentSession?.taskID == record.id {
                            Button("Focus", systemImage: "timer") {
                                guard model.enabled(.tasks), model.enabled(.focus),
                                      model.currentSession == nil || model.currentSession?.taskID == record.id else { return }
                                model.go(.focus, id: record.id)
                            }.help("Open Focus without starting a new timer")
                        }
                        Button("Open task") {
                            guard model.enabled(.tasks), let fresh = model.dependencies.items[record.id] else { return }
                            model.editTask(fresh)
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }.task(id: key) {
            // Fetch only the selected records. Avoid bringing entire note
            // collections and run history into memory to display four links.
            let links = mark.links.filter { !key.disabled.contains($0.target.kind.module) }
            let service = HandoffService(database: model.db)
            let job = Task.detached(priority: .userInitiated) {
                var values: [UUID: HandoffService.Source] = [:]
                for link in links {
                    try Task.checkCancellation()
                    values[link.id] = try service.resolve(link.target, comparedTo: link)
                }
                return values
            }
            do {
                let values = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { return }
                sources = values
                readError = false
                received = key
            } catch {
                guard !Task.isCancelled else { return }
                sources = [:]
                readError = true
                received = key
            }
        }
    }

    private func clear() {
        guard model.enabled(.tasks) else { return }
        do {
            let receipt = try HandoffService(database: model.db).clear(mark)
            model.finishBookmark(receipt)
        } catch {
            model.reload()
            confirmingClear = false
            problem = error.localizedDescription
        }
    }
}

private struct HandoffActionCard: View {
    let mark: TaskHandoff
    let task: WorkItem?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "bookmark.fill").font(.system(size: 23)).foregroundStyle(.iris)
                    .padding(.top, -3).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    HandoffActionText(value: mark.nextAction)
                }
            }
            if let task {
                if let id = mark.stepID, let step = task.steps.first(where: { $0.id == id }) {
                    Divider()
                    HStack(spacing: 8) {
                        Image(systemName: step.isDone ? "checkmark.circle.fill" : "checklist")
                            .foregroundStyle(step.isDone ? Color.good : Color.mutedInk)
                        Text(step.title).font(.callout.weight(.medium)).lineLimit(2).help(step.title)
                        Spacer(minLength: 0)
                        Text("\(task.steps.filter(\.isDone).count) of \(task.steps.count) done")
                            .monospacedDigit().font(.callout).foregroundStyle(.mutedInk).fixedSize()
                    }.accessibilityElement(children: .combine)
                }
                HandoffChanges(mark: mark, task: task, changes: mark.changes(in: task))
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(13)
            .background(Color.iris.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Color.iris.opacity(0.12)))
    }
}

private struct HandoffActionText: View {
    let value: String
    @State private var expanded = false
    @State private var clipped = false

    private var paragraph: some View {
        Text(verbatim: value).font(.system(size: 16, weight: .medium)).lineSpacing(2)
    }

    var body: some View {
        HStack {
            Text("Next action").font(.callout.weight(.semibold)).foregroundStyle(.iris)
            Spacer()
            if clipped || expanded {
                Button(expanded ? "Show less" : "Show full action") { expanded.toggle() }
                    .buttonStyle(.plain).foregroundStyle(.brand).font(.callout)
            }
        }
        paragraph.lineLimit(expanded ? nil : 2)
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if !expanded {
                    GeometryReader { visible in
                        paragraph.fixedSize(horizontal: false, vertical: true)
                            .background {
                                GeometryReader { full in
                                    Color.clear.onChange(of: full.size.height > visible.size.height + 1, initial: true) {
                                        clipped = full.size.height > visible.size.height + 1
                                    }
                                }
                            }.hidden()
                    }
                }
            }
    }
}

private struct HandoffChanges: View {
    let mark: TaskHandoff
    let task: WorkItem
    let changes: [TaskHandoff.Change]

    var body: some View {
        TagFlow(gap: 7) {
            HandoffProjectTag(id: task.projectID, dense: false)
            if let date = task.day {
                InfoTag(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                        symbol: "calendar", color: .mutedInk)
                if let minute = task.minute {
                    InfoTag(Display.time(minute), symbol: "clock", color: .mutedInk)
                }
            }
            InfoTag(Display.minutes(task.duration), symbol: "timer", color: .mutedInk)
            ForEach(changes, id: \.rawValue) { change in
                InfoTag(change.label, symbol: "arrow.triangle.2.circlepath", color: .amber)
                    .help(detail(change))
            }
        }
        .accessibilityElement(children: .contain).accessibilityLabel("Schedule and changes since bookmarking")
    }

    private func detail(_ change: TaskHandoff.Change) -> String {
        let before = mark.snapshot
        func date(_ value: Date?) -> String {
            value?.formatted(date: .abbreviated, time: .omitted) ?? "None"
        }
        switch change {
        case .schedule:
            let oldTime = before.minute.map { " at \(Display.time($0))" } ?? ""
            return "Previously \(date(before.day))\(oldTime)"
        case .deadline: return "From \(date(before.deadline)) to \(date(task.deadline))"
        case .stage: return "Previously \(before.stage.label)"
        case .estimate: return "Previously \(Display.minutes(before.duration))"
        case .checklist: return "Previously \(before.completed) of \(before.total) steps done"
        default: return change.label
        }
    }
}

private struct HandoffSourceRow: View {
    @EnvironmentObject private var model: Workspace
    let link: TaskHandoff.Link
    let source: HandoffService.Source?
    let loaded: Bool
    let failed: Bool

    var body: some View {
        let kind = link.target.kind
        let visible = model.enabled(kind.module)
        let available = visible && loaded && source != nil
        if available, let source {
            Button {
                guard model.enabled(.tasks), model.enabled(kind.module) else { return }
                model.go(kind.module, id: link.id)
            } label: {
                content(kind) {
                    Text(source.title).lineLimit(1).fontWeight(.medium).help(source.title)
                    Spacer(minLength: 0)
                    if let worker = source.worker, !worker.isEmpty {
                        Text(worker).font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                            .truncationMode(.middle).frame(maxWidth: 78, alignment: .trailing).help(worker)
                    }
                    if source.changed { InfoTag("Updated", color: .amber, dense: true).fixedSize() }
                    if let status = source.status {
                        InfoTag(status.label, color: kind.tint, dense: true).fixedSize()
                    } else {
                        InfoTag(kind.label, color: kind.tint, dense: true).fixedSize()
                    }
                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.caption)
                }
            }.buttonStyle(.plain).accessibilityHint("Open original \(kind.label.lowercased())")
        } else {
            content(kind) {
                if !visible {
                    Text("\(kind.module.title) is off").foregroundStyle(.mutedInk)
                } else if !loaded {
                    Text("Checking \(kind.label.lowercased())…").foregroundStyle(.mutedInk)
                } else {
                    Text(failed ? "Couldn’t check this \(kind.label.lowercased())" : "Missing \(kind.label.lowercased())")
                        .foregroundStyle(.amber)
                }
            }
        }
    }

    private func content<C: View>(_ kind: TaskHandoff.Target.Kind, @ViewBuilder _ body: () -> C) -> some View {
        HStack(spacing: 9) {
            Image(systemName: kind.symbol).foregroundStyle(kind.tint).font(.system(size: 13, weight: .medium))
                .frame(width: 26, height: 26).background(kind.tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 8))
            body()
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 5)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10)).contentShape(Rectangle())
    }
}

struct HandoffFocusHint: View {
    @EnvironmentObject private var model: Workspace
    let bookmark: TaskHandoff

    /// Just the Focus preview changes order. The saved checklist never moves.
    static func steps(in task: WorkItem, stepID: UUID?) -> [Step] {
        var steps = task.steps.filter { !$0.isDone }
        if let stepID, let index = steps.firstIndex(where: { $0.id == stepID }) {
            let bookmarked = steps.remove(at: index)
            steps.insert(bookmarked, at: 0)
        }
        return Array(steps.prefix(3))
    }

    var body: some View {
        Button {
            guard model.enabled(.tasks) else { return }
            model.modal = .handoff(bookmark.taskID)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("Next action").font(.callout.weight(.semibold)).foregroundStyle(.iris)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.iris)
                }
                Text(bookmark.nextAction).lineLimit(2).font(.callout).fixedSize(horizontal: false, vertical: true)
            }.padding(10).frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.iris.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).multilineTextAlignment(.leading).help(bookmark.nextAction)
            .accessibilityHint("Open the task bookmark.")
    }
}
