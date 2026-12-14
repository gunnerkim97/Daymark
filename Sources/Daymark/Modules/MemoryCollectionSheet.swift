import SwiftUI
import DaymarkCore

struct MemoryCollectionSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: MemoryCollectionSession
    let chooseURL: @MainActor () -> URL?

    init(session: MemoryCollectionSession, choose: @escaping @MainActor () -> URL? = { MemoryCollectionSession.choose() }) {
        self.session = session
        chooseURL = choose
    }

    private var enabled: Bool {
        model.enabled(.memory) && model.memoryPolicy?.enabled == true &&
            model.memoryPolicy?.providers.contains(.documents) == true
    }
    private var verified: Bool { session.verifiedRevision == model.revision }
    private var current: MemoryCollection.Plan? { verified && enabled ? session.plan : nil }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            Group {
                if !enabled {
                    EmptyPanel("Folder review unavailable", symbol: "hand.raised",
                               message: "Check Memory settings and Imported files before opening this folder.")
                } else if session.busy || session.plan != nil && !verified {
                    progress
                } else if let plan = current {
                    switch session.step {
                    case .files: MemoryCollectionRows(session: session, plan: plan)
                    case .detail:
                        if let row = session.currentRow { MemoryCollectionDetail(plan: plan, row: row).id(row.id) }
                    case .confirm: confirmation(plan)
                    }
                } else { start }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            HStack(spacing: 10) { footer }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 18).frame(height: 56)
        }
        .frame(width: 536, height: 485)
        .interactiveDismissDisabled(session.applying)
        .task(id: "\(model.revision)-\(session.plan?.id.uuidString ?? "empty")") { await session.validate(model: model) }
        .onDisappear { session.stop() }
        .onChange(of: session.finished) { if session.finished { dismiss() } }
    }

    private var header: some View {
        HStack(spacing: 11) {
            Image(systemName: current == nil ? "folder" : session.step == .confirm ? "checklist" : "folder.fill")
                .font(.system(size: 18, weight: .medium)).foregroundStyle(.memoryInk)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: heading).font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).help(heading)
                if let plan = current {
                    Text(verbatim: session.step == .files ? plan.projectName ?? "No project" : plan.name)
                        .font(.callout).foregroundStyle(.mutedInk).lineLimit(1).truncationMode(.middle)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            if !session.busy, let plan = current {
                if session.currentRow != nil {
                    HStack(spacing: 6) {
                        navigate(-1)
                        navigate(1)
                    }
                } else if session.step == .files {
                    MemoryCollectionScanNote(session: session, plan: plan)
                }
            }
            IconButton("Close review", "xmark.circle.fill") {
                session.stop()
                dismiss()
            }.disabled(session.applying)
                .keyboardShortcut(session.step == .files && current != nil && !session.busy ? .cancelAction : nil)
        }.padding(.leading, 18).padding(.trailing, 13).frame(height: 61)
    }

    private var heading: String {
        guard let plan = current else { return session.previous == nil ? "Add a folder" : "Compare a folder" }
        if session.step == .confirm { return "Review selected copies" }
        return session.currentRow?.relativeName ?? plan.name
    }

    private func navigate(_ direction: Int) -> some View {
        let previous = direction < 0
        let next = session.adjacent(direction)
        return Button(previous ? "Previous file" : "Next file", systemImage: previous ? "chevron.left" : "chevron.right") {
            if let target = session.adjacent(direction) { session.step = .detail(target) }
        }
        .help(previous ? "Previous file" : "Next file")
        .labelStyle(.iconOnly).disabled(next == nil)
        .keyboardShortcut(previous ? "[" : "]", modifiers: .command)
    }

    private var start: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                if let error = session.error { MemoryNotice(error) }
                if let previous = session.previous {
                    if verified {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(verbatim: previous.name).font(.headline)
                            Text(verbatim: previous.sample).lineLimit(2).truncationMode(.middle).help(previous.sample)
                            Text(verbatim: previous.projectName ?? "No project").font(.callout).foregroundStyle(.mutedInk)
                        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                    }
                    Text("Choose the original folder to compare saved copies by exact name and location.")
                } else {
                    Text("Choose a local folder of text or code. Select the files to keep together in Memory.")
                    MemoryProjectPicker(selected: $session.project)
                }
                Divider()
                instruction("doc.text.magnifyingglass", "Check the contents", "Up to 120 UTF-8 files or 6 MB, with a 2 MB limit per file. Check for sensitive information.")
                instruction("checkmark.square", "Choose each update", "Approve a selection to save it. Missing files keep their saved copies.")
                instruction("hand.raised", "Reselect it next time", "Daymark saves folder and file names, relative paths and a folder identifier. It keeps no access and never edits the originals.")
            }.fixedSize(horizontal: false, vertical: true).padding(18)
        }
    }

    private func instruction(_ symbol: String, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: symbol).foregroundStyle(.memoryInk).frame(width: 20)
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).fontWeight(.medium)
                Text(verbatim: description).font(.callout).foregroundStyle(.mutedInk)
            }.fixedSize(horizontal: false, vertical: true)
        }
    }

    private var progress: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.small)
            Text(session.applying ? "Rechecking files and saving copies…" : "Checking the folder and current access…")
                .foregroundStyle(.mutedInk)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func confirmation(_ plan: MemoryCollection.Plan) -> some View {
        let rows = session.chosen
        let added = rows.filter { $0.status == .new }.count
        let replacements = rows.count - added
        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    if added > 0 { InfoTag("\(added) new", symbol: "plus", color: .good) }
                    if replacements > 0 { InfoTag("\(replacements) to replace", symbol: "arrow.triangle.2.circlepath", color: .tide) }
                    Spacer(minLength: 5)
                    Text(verbatim: plan.projectName ?? "No project")
                        .fontWeight(.medium).lineLimit(1).truncationMode(.middle).help(plan.projectName ?? "No project")
                }.monospacedDigit()
                Text(replacements > 0
                     ? "Replacements overwrite saved text and can invalidate citations. Keep a backup if you need the older text. Originals on disk stay unchanged."
                     : "Daymark saves these copies, including their relative names. Originals on disk stay unchanged.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if plan.incomplete {
                    MemoryNotice("Only part of this folder was checked. Files outside this selection stay unchanged.")
                }
                permissions
                HStack(spacing: 10) {
                    Text("File").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Action").frame(width: 76, alignment: .trailing)
                    Text("Bytes").frame(width: 76, alignment: .trailing)
                }.font(.caption).foregroundStyle(.mutedInk)
                ForEach(rows) { row in
                    Divider()
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(verbatim: row.relativeName).fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        InfoTag(row.status == .new ? "Add" : "Replace", color: row.status.tint, dense: true)
                            .frame(width: 76, alignment: .trailing)
                        Text(row.bytes.formatted()).monospacedDigit().frame(width: 76, alignment: .trailing)
                            .accessibilityLabel("\(row.bytes.formatted()) bytes").help("\(row.bytes.formatted()) bytes")
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(18)
        }
    }

    @ViewBuilder private var permissions: some View {
        if let policy = model.memoryPolicy, let plan = current {
            let tools = policy.allowTools && (policy.toolProjectID == nil || policy.toolProjectID == plan.projectID)
            let agents = policy.autoBrief && model.enabled(.agents)
            let server = policy.indexOnLoopback && policy.embedding.usesNetwork
            if tools || agents || server {
                VStack(alignment: .leading, spacing: 7) {
                    Label("Current access can include these copies", systemImage: "hand.raised")
                        .fontWeight(.medium).foregroundStyle(.amber)
                    HStack(spacing: 7) {
                        if tools { InfoTag("Memory tools", color: .amber, dense: true) }
                        if agents { InfoTag("Agent briefings", color: .amber, dense: true) }
                        if server { InfoTag("Embedding server", color: .amber, dense: true) }
                    }
                    if server {
                        Text(verbatim: "Automatic indexing can send passages to \(policy.embedding.service.endpoint).")
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                    .font(.callout).padding(11).background(.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    @ViewBuilder private var footer: some View {
        if session.applying {
            Text("Saving…").foregroundStyle(.mutedInk)
        } else if session.busy {
            Button("Stop") { session.stop() }.keyboardShortcut(.cancelAction)
        } else if !enabled || session.plan != nil && !verified {
            close
        } else if let plan = current {
            switch session.step {
            case .files:
                Button("Choose again…", systemImage: "folder") { choose() }
                if !session.selected.isEmpty { Button("Clear") { session.clear() }.help("Clear every selection") }
                Spacer()
                if session.selected.isEmpty {
                    Text("0 selected").font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                } else {
                    Button("\(session.selected.count) selected") { session.showSelection() }
                        .buttonStyle(.plain).font(.callout.weight(.medium)).foregroundStyle(.brand).monospacedDigit()
                        .accessibilityLabel("Show all \(session.selected.count) selected files")
                        .help("Show every selected file and clear the path filter")
                }
                Button("Review…") { session.step = .confirm }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(plan.issue(selecting: session.selected) != nil)
            case .detail:
                back
                Spacer()
                if let row = session.currentRow, row.selectable {
                    let included = session.selected.contains(row.id)
                    let next = session.adjacent(1) != nil
                    Button(included ? (next ? "Deselect and next" : "Deselect") : (next ? "Select and next" : "Select file")) {
                        session.setAndContinue()
                    }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).id(row.id)
                } else { Text("View only").font(.callout).foregroundStyle(.mutedInk) }
            case .confirm:
                back
                Spacer()
                Text("\(session.selected.count) selected").font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                Button(session.selected.count == 1 ? "Save copy" : "Save copies") { session.apply(model: model) }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(plan.issue(selecting: session.selected) != nil)
            }
        } else {
            close
            Spacer()
            Button("Choose folder…", systemImage: "folder") { choose() }
                .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }

    private var back: some View {
        Button("Back to files", systemImage: "chevron.left") { session.step = .files }.keyboardShortcut(.cancelAction)
    }

    private var close: some View {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
    }

    private func choose() {
        guard let url = chooseURL() else { return }
        session.inspectFolder(url, model: model)
    }
}
