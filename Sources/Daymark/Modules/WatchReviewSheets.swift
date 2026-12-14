import DaymarkCore
import SwiftUI

struct WatchTaskSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let session: WatchSession
    let index: Int
    @State private var title = ""
    @State private var projectID: UUID?
    @State private var scheduled = false
    @State private var day = Date()
    @State private var busy = false
    @State private var message: String?
    @FocusState private var focused: Bool

    var body: some View {
        let change = session.changes[index]
        let excerpt = session.text(change, earlier: false) ?? session.text(change, earlier: true)
        let suggestion = excerpt?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        VStack(alignment: .leading, spacing: 15) {
            Text("Create a follow-up task").font(.title2.weight(.semibold))
            HStack {
                InfoTag(change.label, symbol: change.kind.symbol, color: change.kind.tint)
                Text("Version \(session.position + 1)").foregroundStyle(.mutedInk).monospacedDigit()
                Spacer()
                if !suggestion.isEmpty && suggestion.count <= 200 && suggestion.utf8.count <= 1_024 {
                    Button("Use as title") { title = suggestion }.controlSize(.small)
                        .help("Copy this line into the task title")
                }
            }
            if let excerpt, !excerpt.isEmpty {
                ScrollView {
                    Text(verbatim: excerpt).textSelection(.enabled).lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(11)
                }.frame(height: 76).background(.paper, in: RoundedRectangle(cornerRadius: 10))
            }
            TextField("What needs to happen?", text: $title).textFieldStyle(.roundedBorder)
                .controlSize(.large).focused($focused).accessibilityLabel("Task title")
            if model.enabled(.projects), let policy = model.watchPolicy {
                let projects = model.projects.filter(policy.project)
                if !projects.isEmpty {
                    Picker("Project", selection: $projectID) {
                        Text("No project").tag(UUID?.none)
                        ForEach(projects) { project in Text(verbatim: project.name).tag(Optional(project.id)) }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            HStack {
                Toggle("Plan for a day", isOn: $scheduled)
                if scheduled {
                    DatePicker("Planned day", selection: $day, displayedComponents: .date)
                        .labelsHidden().accessibilityLabel("Planned day")
                }
            }
            Text("Only the title and options above go to Tasks. The link stays in Watchlist. Creating the task also marks this change reviewed.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let message { WatchWarning(message: message) }
            Divider()
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Create task") { create() }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.enabled(.tasks))
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }.padding(22).frame(width: 488).disabled(busy).interactiveDismissDisabled(busy)
            .onAppear { focused = true }
    }

    private func create() {
        guard !busy else { return }
        busy = true
        let draft = WatchTaskDraft(title: title, day: scheduled ? day : nil, projectID: projectID)
        Task {
            defer { busy = false }
            do {
                try await model.applyWatchReview(session, index: index, draft: draft)
                dismiss()
            } catch {
                message = error.localizedDescription
                model.reload()
            }
        }
    }
}

struct WatchLinkSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let entry: WatchEntry
    @State private var search = ""
    @State private var choosing = false
    @State private var inspected: WatchSession?
    @State private var selected: WatchLine?
    @State private var busy = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(choosing ? "Choose a line" : "Link an existing task").font(.title2.weight(.semibold))
            if choosing { lines }
            else {
                scope
                WatchSearch(text: $search, prompt: "Find a task")
                taskList
            }
            if let message { WatchWarning(message: message) }
            HStack {
                if choosing {
                    Button("Back to tasks", systemImage: "chevron.left") { choose(nil) }
                } else {
                    Text("\(entry.taskIDs.count) of \(WatchEntry.linkLimit) task links")
                        .foregroundStyle(.mutedInk).monospacedDigit()
                }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(22).frame(width: 514, height: 451).disabled(busy).interactiveDismissDisabled(busy)
    }

    @ViewBuilder private var scope: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                if let selected {
                    InfoTag("v\(entry.versions.count)    Line \(selected.number)", symbol: "text.quote", color: .watchInk)
                    Spacer()
                    Button("Use whole source") { choose(nil) }.controlSize(.small)
                } else {
                    InfoTag("Whole source", symbol: "doc.on.doc", color: .watchInk)
                    Spacer()
                }
                Button(selected == nil ? "Choose a line…" : "Change line…") { openLines() }.controlSize(.small)
            }
            if let selected {
                Text(verbatim: selected.text).lineLimit(2).help(selected.text)
            } else {
                Text("Link a task to the entire source or to one exact line. Only the link is saved. The task stays unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(11).background(.paper, in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private var lines: some View {
        if let inspected {
            Text("Latest copy, version \(entry.versions.count). Choose a nonblank line up to 1,200 characters.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            WatchSearch(text: $search, prompt: "Find a line in the saved text")
            let matches = inspected.newLines.filter {
                WatchTaskAnchor.supports($0) && (search.isEmpty || $0.text.localizedStandardContains(search))
            }
            if matches.isEmpty {
                EmptyPanel("No matching lines", symbol: "text.quote", message: "Clear your search or link the whole source.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(matches, id: \.number) { line in
                            Button { choose(line) } label: {
                                HStack(spacing: 10) {
                                    Text(line.number.formatted()).foregroundStyle(.mutedInk).monospacedDigit()
                                        .frame(width: 38, alignment: .trailing)
                                    Text(verbatim: line.text).lineLimit(3).multilineTextAlignment(.leading)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }.padding(.vertical, 9).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(line.text)
                            Divider()
                        }
                    }.padding(.horizontal, 4)
                }
            }
        }
    }

    private var taskList: some View {
        let policy = model.watchPolicy
        let items = model.enabled(.tasks) ? model.tasks.filter { policy?.task($0) == true } : []
        let allowed = Set(items.map(\.id))
        let rows = items.filter { search.isEmpty || $0.title.localizedStandardContains(search) }
            .sorted { a, b in
                let first = entry.taskIDs.contains(a.id)
                let second = entry.taskIDs.contains(b.id)
                if first != second { return first }
                return a.createdAt > b.createdAt
            }
        return ScrollView {
            LazyVStack(spacing: 0) {
                if search.isEmpty {
                    ForEach(entry.taskIDs.filter { !allowed.contains($0) }, id: \.self) { id in
                        row("Unavailable task", id: id)
                    }
                }
                ForEach(rows) { task in row(task.title, id: task.id) }
                if rows.isEmpty {
                    Text("No matching tasks.").foregroundStyle(.mutedInk).padding(.top, 20)
                }
            }.padding(.horizontal, 4)
        }
    }

    private func openLines() {
        busy = true
        message = nil
        let expected = entry
        Task {
            defer { busy = false }
            do {
                let session = try await model.watchJob { try $0.open(expected, version: expected.versions.last?.id) }
                if session.drifted { throw DaymarkError("Compare the latest Library text before linking a line.") }
                inspected = session
                choosing = true
                search = ""
            } catch { message = error.localizedDescription }
        }
    }

    private func choose(_ line: WatchLine?) {
        selected = line
        search = ""
        choosing = false
        message = nil
    }

    private func row(_ name: String, id: UUID) -> some View {
        let pinned = entry.taskIDs.contains(id)
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(verbatim: name).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                if let anchor = entry.taskAnchors?[id], let index = entry.versions.firstIndex(where: { $0.id == anchor.versionID }) {
                    InfoTag("v\(index + 1)    Line \(anchor.number)", color: .watchInk, dense: true)
                } else if pinned { InfoTag("Whole source", color: .mutedInk, dense: true) }
                Button(pinned ? "Unlink" : "Link") {
                    busy = true
                    let anchor = selected.flatMap { line in inspected.map { WatchTaskAnchor(version: $0.version, line: line) } }
                    Task {
                        defer { busy = false }
                        let source = entry
                        do {
                            _ = try await model.watchJob { try $0.link(source, task: id, linked: !pinned, line: anchor) }
                            dismiss()
                            model.reload()
                            model.toast(pinned ? "Task unlinked" : "Task linked")
                        } catch { message = error.localizedDescription; model.reload() }
                    }
                }.disabled(!pinned && entry.taskIDs.count >= WatchEntry.linkLimit)
                    .accessibilityLabel((pinned ? "Unlink " : "Link ") + name)
            }.padding(.vertical, 9)
            Divider()
        }
    }
}

struct WatchJumpSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let session: WatchSession
    let selected: Int
    @State private var pending = false
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Choose a change").font(.title2.weight(.semibold))
                Spacer()
                Toggle("Pending only", isOn: $pending)
            }
            WatchSearch(text: $query, prompt: "Find text in either version")
            ScrollViewReader { proxy in
                ScrollView {
                    let matching = session.changes.indices.filter { i in
                        guard !pending || session.version.decisions[i]?.reviewed != true else { return false }
                        let change = session.changes[i]
                        return query.isEmpty || change.label.localizedStandardContains(query)
                            || session.text(change, earlier: true)?.localizedStandardContains(query) == true
                            || session.text(change, earlier: false)?.localizedStandardContains(query) == true
                    }
                    LazyVStack(spacing: 2) {
                        ForEach(matching, id: \.self) { i in row(i).id(i) }
                        if matching.isEmpty { Text("No matching changes").foregroundStyle(.mutedInk).padding(.top, 20) }
                    }
                }.onAppear { proxy.scrollTo(selected, anchor: .center) }
            }
            HStack {
                Text("\(session.version.pending) left to review").monospacedDigit().foregroundStyle(.mutedInk)
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(21).frame(width: 532, height: 445)
    }

    private func row(_ value: Int) -> some View {
        let change = session.changes[value]
        let line = session.text(change, earlier: false) ?? session.text(change, earlier: true)
        let done = session.version.decisions[value]?.reviewed == true
        return Button {
            model.location.section = .watchChange(session.version.id, value)
            dismiss()
        } label: {
            HStack(spacing: 10) {
                Text((value + 1).formatted()).monospacedDigit().foregroundStyle(.mutedInk)
                    .frame(width: 38, alignment: .trailing)
                Image(systemName: change.kind.symbol).foregroundStyle(change.kind.tint).frame(width: 16)
                Text(verbatim: line?.isEmpty == false ? String((line ?? "").prefix(220)) : change.label)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(done ? .good : .mutedInk).frame(width: 20)
            }.padding(.vertical, 9).padding(.horizontal, 8)
                .background(selected == value ? Color.brand.opacity(0.10) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityValue(done ? "Reviewed" : "Pending")
    }
}

struct WatchInspectSheet: View {
    @Environment(\.dismiss) private var dismiss
    let session: WatchSession
    let earlier: Bool
    var body: some View {
        let capture = earlier ? session.before ?? session.after : session.after
        let position = earlier ? max(0, session.position - 1) : session.position
        let date = session.entry.versions[position].date
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Version \(position + 1)").font(.title2.weight(.semibold))
                Spacer()
                Text(date.formatted(date: .abbreviated, time: .standard)).foregroundStyle(.mutedInk)
            }
            Text(verbatim: capture.title).font(.headline).lineLimit(2).textSelection(.enabled)
            ScrollView {
                Text(verbatim: capture.body.isEmpty ? "Empty document" : capture.body)
                    .textSelection(.enabled).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading).padding(13)
            }.background(.paper, in: RoundedRectangle(cornerRadius: 10))
            HStack {
                Text("Text SHA-256").font(.caption).foregroundStyle(.mutedInk)
                Text(verbatim: capture.bodyHash).font(.system(size: 10, design: .monospaced)).textSelection(.enabled)
            }
            HStack {
                Text("\(capture.body.utf8.count) bytes").foregroundStyle(.mutedInk).monospacedDigit()
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(21).frame(width: 548, height: 458)
    }
}

struct WatchRemoveSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let entry: WatchEntry
    @State private var message: String?
    @State private var busy = false
    var body: some View {
        let row = WatchShelf(model).sources.first { $0.id == entry.id }
        VStack(alignment: .leading, spacing: 13) {
            Text("Remove saved copies?").font(.title2.weight(.semibold))
            if let row { WatchSourceLabel(row: row) }
            else { InfoTag("Watch \(entry.id.uuidString.prefix(6))", color: .mutedInk) }
            let amount = entry.versions.count == 1 ? "1 saved version" : "\(entry.versions.count) saved versions"
            Text("This removes \(amount) and all associated reviews and links. The original, tasks and earlier workspace backups are kept. Restoring a full backup is the only way to recover these copies.")
                .fixedSize(horizontal: false, vertical: true)
            if let message { WatchWarning(message: message) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Remove copies", role: .destructive) {
                    busy = true
                    Task {
                        let expected = entry
                        defer { busy = false }
                        do {
                            try await model.watchJob { try $0.remove(expected) }
                            dismiss()
                            model.reload()
                            if model.selection == entry.id { model.go(.watchlist) }
                            model.toast("Saved copies removed")
                        } catch { message = error.localizedDescription; model.reload() }
                    }
                }
            }
        }.padding(22).frame(width: 427).disabled(busy).interactiveDismissDisabled(busy)
    }
}
