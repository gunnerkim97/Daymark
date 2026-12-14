import DaymarkCore
import SwiftUI

private struct WatchReaderKey: Equatable {
    let entry: UUID
    let version: UUID?
    let revision: Int
    let disabled: Set<ModuleID>
}

private struct WatchInspection: Sendable {
    let session: WatchSession
    let references: WatchReferences
}

struct WatchReader: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let source: WatchRow
    let show: (WatchForm) -> Void
    @State private var loaded: (WatchReaderKey, WatchInspection)?
    @State private var failure: String?
    @State private var saving = false

    private var selection: (version: UUID?, index: Int) {
        if case .watchChange(let version, let index) = model.location.section { return (version, index) }
        return (source.entry.nextVersion?.id, source.entry.nextVersion?.nextIndex ?? 0)
    }

    var body: some View {
        let key = WatchReaderKey(entry: source.entry.revision, version: selection.version,
                                 revision: model.revision, disabled: model.prefs.disabled)
        VStack(spacing: 13) {
            toolbar
            if let (stamp, data) = loaded, stamp == key {
                ScrollViewReader { proxy in
                    PageScroll {
                        VStack(alignment: .leading, spacing: 13) {
                            if data.session.drifted { drift }
                            if data.session.before == nil {
                                baseline(data.session)
                            } else if data.session.changes.indices.contains(selection.index) {
                                WatchChangePanel(session: data.session, index: selection.index,
                                                 saving: saving, show: show) {
                                    review(data.session, index: selection.index)
                                }
                            } else {
                                Text("That change is unavailable. Choose another saved version.").panel()
                            }
                            WatchConnections(session: data.session, links: data.references, index: selection.index,
                                             show: show)
                        }.padding(.bottom, 14).id("watchStart")
                    }.onChange(of: selection.index) { _, _ in proxy.scrollTo("watchStart", anchor: .top) }
                }
            } else if let failure {
                VStack(spacing: 12) {
                    EmptyPanel("Couldn’t open the comparison", symbol: "doc.badge.ellipsis", message: failure)
                        .frame(height: 128)
                    Button("Reload") { model.reload() }
                }.frame(maxWidth: .infinity).panel()
            } else { ProgressView("Opening saved copies").frame(maxWidth: .infinity, maxHeight: .infinity) }
        }
        .task(id: key) {
            failure = nil
            let expected = source.entry
            do {
                let data = try await model.watchJob { service in
                    let session = try service.open(expected, version: key.version)
                    return WatchInspection(session: session, references: try service.references(session))
                }
                try Task.checkCancellation()
                loaded = (key, data)
            } catch {
                if !Task.isCancelled { failure = error.localizedDescription }
            }
        }
    }

    private var toolbar: some View {
        ModuleToolbar {
            if narrow {
                IconButton("All sources", "chevron.left") { model.go(.watchlist) }
            } else {
                Button("Sources", systemImage: "chevron.left") { model.go(.watchlist) }
                Divider().frame(height: 21)
            }
            Text(verbatim: source.title).font(.system(size: 15, weight: .semibold)).help(source.title)
                .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            versionMenu
            if source.entry.versions.count < WatchEntry.versionLimit {
                Button("Compare…", systemImage: "doc.on.doc") { show(.add(source.entry)) }
                    .help(source.file ? "Choose another file to compare" : "Compare with the current Library text")
            } else {
                Button("New watch…") { show(.add(nil)) }.help("24 versions saved. Start a new watch to keep this history.")
            }
            Menu {
                if let id = source.entry.noteID, model.enabled(.library) {
                    Button("Open in Library", systemImage: "books.vertical") { model.go(.library, id: id) }
                }
                if model.enabled(.tasks) {
                    Button("Link a task…", systemImage: "link") { show(.link(source.entry)) }
                }
                Divider()
                Button("Remove saved copies…", systemImage: "trash", role: .destructive) { show(.remove(source.entry)) }
            } label: { Image(systemName: "ellipsis.circle").font(.title3) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).frame(width: 28)
                .accessibilityLabel("Source options").help("Source options")
        }.disabled(saving)
    }

    private var versionMenu: some View {
        let versions = source.entry.versions
        let current = versions.firstIndex { $0.id == selection.version } ?? 0
        return Menu {
            ForEach(versions.indices.reversed(), id: \.self) { position in
                let version = versions[position]
                let number = position == 0 ? "Baseline" : "v\(position) → v\(position + 1)"
                let date = version.date.formatted(date: .abbreviated, time: .shortened)
                let suffix = position == 0 ? "" : "   \(version.pending) pending"
                Button {
                    model.location.section = .watchChange(version.id, version.nextIndex ?? 0)
                } label: {
                    if position == current { Label("\(number)   \(date)\(suffix)", systemImage: "checkmark") }
                    else { Text("\(number)   \(date)\(suffix)") }
                }
            }
        } label: {
            Text(current == 0 ? "Baseline" : "v\(current) → v\(current + 1)").monospacedDigit()
        }.fixedSize().help("Choose a saved version or comparison")
    }

    private var drift: some View {
        Label(source.entry.versions.count >= WatchEntry.versionLimit
              ? "This watch is full. You’re reviewing saved copies of an older Library note. Start a new watch for the latest text."
              : "The Library text has changed. Compare the latest version to continue reviewing. These saved copies will stay here.",
              systemImage: "exclamationmark.triangle")
            .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
    }

    private func baseline(_ session: WatchSession) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                InfoTag("Baseline", symbol: "checkmark.circle", color: .watchInk)
                Text(session.version.date.formatted(date: .abbreviated, time: .shortened)).foregroundStyle(.mutedInk)
                Spacer()
                Button("Full copy…") { show(.inspect(session, false)) }
            }
            Text(verbatim: session.after.title).font(.title3.weight(.semibold)).textSelection(.enabled)
            if !session.after.body.isEmpty {
                Text(verbatim: String(session.after.body.prefix(2_048))).lineLimit(6).lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            Text(source.file ? "Choose Compare when you have the next file. The original path was never saved." :
                    "Choose Compare after editing the Library note. Each version is saved only after you confirm.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private func review(_ session: WatchSession, index: Int) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            do { try await model.applyWatchReview(session, index: index) }
            catch { model.report(error) }
        }
    }
}

extension Workspace {
    func applyWatchReview(_ session: WatchSession, index: Int, draft: WatchTaskDraft? = nil) async throws {
        let reviewed = draft != nil || session.version.decisions[index]?.reviewed != true
        let next = try await watchJob { service in
            try service.review(session, change: index, reviewed: reviewed, task: draft)
        }
        reload()
        guard page == .watchlist, selection == next.id else { return }
        let selected = next.versions[session.position]
        var destination = selected.id
        var target = index
        if reviewed {
            if let later = ((index + 1)..<selected.count).first(where: { selected.decisions[$0]?.reviewed != true })
                ?? selected.nextIndex { target = later }
            else if let pending = next.versions.first(where: { $0.pending > 0 }), let first = pending.nextIndex {
                target = first
                destination = pending.id
            }
        }
        location.section = .watchChange(destination, target)
        if draft != nil { toast("Follow-up task created") }
        else if !reviewed { toast("Change reopened") }
        else if next.pending == 0 { toast("All changes reviewed") }
    }
}

private struct WatchChangePanel: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    let session: WatchSession
    let index: Int
    let saving: Bool
    let show: (WatchForm) -> Void
    let submit: () -> Void
    @State private var context = false
    @State private var whitespace = false

    private var change: WatchChange { session.changes[index] }
    private var checked: Bool { session.version.decisions[index]?.reviewed == true }
    private var count: Int { session.changes.count }

    var body: some View {
        VStack(alignment: .leading, spacing: narrow ? 9 : 13) {
            navigation
            if count > 1 { progress }
            if session.position + 1 < session.entry.versions.count {
                Label("Earlier comparison. Newer versions are available in the version menu.", systemImage: "clock.arrow.circlepath")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            WatchDiffView(session: session, change: change, context: context, whitespace: whitespace, show: show)
            if change.repeated {
                Label("This line occurs more than once. Its original position is uncertain.", systemImage: "square.on.square")
                    .foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            } else if change.kind == .moved {
                Text("This exact line appears in a different order. Check the surrounding lines before drawing conclusions.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            tools
        }.panel(padding: narrow ? 14 : 18).disabled(saving)
    }

    private var navigation: some View {
        HStack(spacing: 8) {
            InfoTag(change.label, symbol: change.kind.symbol, color: change.kind.tint)
            if checked { InfoTag("Reviewed", symbol: "checkmark", color: .good) }
            else if !narrow {
                Text("\(session.version.pending) left to review").foregroundStyle(.mutedInk).monospacedDigit()
            }
            Spacer(minLength: 2)
            IconButton("Previous change", "chevron.left") { select(index - 1) }
                .keyboardShortcut(.leftArrow, modifiers: [.command, .option]).disabled(index == 0)
            Button { show(.jump(session, index)) } label: {
                HStack(spacing: 7) {
                    Image(systemName: "list.bullet")
                    Text("\(index + 1) of \(count)").monospacedDigit()
                }
            }.help("Choose a change").accessibilityLabel("Change \(index + 1) of \(count). Show all changes")
            IconButton("Next change", "chevron.right") { select(index + 1) }
                .keyboardShortcut(.rightArrow, modifiers: [.command, .option]).disabled(index + 1 == count)
        }
    }

    @ViewBuilder private var progress: some View {
        if count <= 18 {
            HStack(spacing: 4) {
                ForEach(0..<count, id: \.self) { i in
                    let done = session.version.decisions[i]?.reviewed == true
                    Button { select(i) } label: {
                        Capsule().fill(i == index ? Color.brand : (done ? .watchInk : .line))
                            .frame(height: i == index ? 6 : 4)
                            .frame(maxWidth: .infinity).frame(height: 18).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                        .accessibilityLabel("Change \(i + 1), \(done ? "reviewed" : "pending")")
                        .accessibilityAddTraits(i == index ? .isSelected : [])
                        .help("Change \(i + 1)   \(session.changes[i].label)")
                }
            }
        } else {
            ProgressView(value: Double(count - session.version.pending), total: Double(count))
                .tint(.watchInk).accessibilityLabel("Reviewed changes")
        }
    }

    private func select(_ value: Int) {
        guard session.changes.indices.contains(value) else { return }
        model.location.section = .watchChange(session.version.id, value)
    }

    private var tools: some View {
        HStack(spacing: 10) {
            if change.kind != .title && change.kind != .address {
                Button {
                    context.toggle()
                } label: {
                    if narrow { Image(systemName: "text.alignleft") }
                    else { Label(context ? "Hide context" : "Show context", systemImage: "text.alignleft") }
                }.help("Toggle surrounding lines").accessibilityLabel(context ? "Hide context" : "Show context")
                Toggle(isOn: $whitespace) { Image(systemName: "paragraphsign") }
                    .toggleStyle(.button).help("Show spaces, tabs and line endings")
                    .accessibilityLabel("Show spaces, tabs and line endings")
            }
            Spacer(minLength: 2)
            if model.enabled(.tasks) { taskAction }
            Button(checked ? "Reopen" : (session.entry.pending > 1 ? "Review and continue" : "Mark reviewed"),
                   systemImage: checked ? "arrow.uturn.backward" : "checkmark", action: submit)
                .buttonStyle(WatchPrimary()).disabled(session.requiresComparison)
                .keyboardShortcut(.return, modifiers: .command)
        }
    }

    @ViewBuilder private var taskAction: some View {
        let task = session.version.decisions[index]?.taskID.flatMap { model.item(WorkItem.self, id: $0) }
        if let task {
            if model.watchPolicy?.task(task) == true {
                Button("Open task", systemImage: "arrow.up.right") { model.go(.tasks, id: task.id) }
                    .help(task.title)
            }
        } else {
            Button("Create task…", systemImage: "plus") { show(.task(session, index)) }
                .disabled(session.requiresComparison)
        }
    }
}
