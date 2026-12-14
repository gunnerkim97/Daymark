import AppKit
import DaymarkCore
import SwiftUI

struct DecisionUpdateSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var board: DecisionUpdateBoard
    let action: UpdateAction
    @State private var label = ""
    @State private var linked = false
    @State private var contact: UpdateContact?
    @State private var choice: DecisionAudience.State?
    @State private var day = Date()
    @State private var reason = ""
    @State private var error: String?
    @State private var removing = false
    @State private var copied = false
    @State private var saving = false
    @State private var stale = false
    @FocusState private var focused: Bool

    init(board: DecisionUpdateBoard, action: UpdateAction) {
        _board = State(initialValue: board)
        self.action = action
        if case let .entry(row, version) = action, let prior = row.member.event(version.id) {
            _choice = State(initialValue: prior.state)
            _day = State(initialValue: prior.day)
            _reason = State(initialValue: prior.reason)
        }
    }

    private var title: String {
        switch action {
        case .add: "Add a participant"
        case .entry: "Record a conversation"
        case .privacy: "Tool access"
        case .erase: "Clear the conversation log?"
        }
    }

    var body: some View {
        MemorySheetFrame(title, busy: saving, error: error) {
            if stale {
                EmptyPanel("The information changed", symbol: "exclamationmark.triangle",
                           message: "Reopen the decision to see the latest records.")
            } else {
                switch action {
                case .add: add
                case .entry(let row, let version): entry(row, version)
                case .privacy:
                    Label(board.shareCounts ? "Counts are shared" : "Counts are private", systemImage: "number")
                        .font(.headline)
                    Text("Authorized tools can read the total number of shared decisions, outstanding updates, first conversations and pending replies. They receive no names, decision text, dates or individual status.")
                    Text("Even a total can identify a person in a small group. The setting applies to future revisions of this topic.")
                        .foregroundStyle(.mutedInk).font(.callout)
                case .erase:
                    Text("This removes every participant, including hidden links, and their conversation records for this topic. The decisions in Library and profiles in People remain.")
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } actions: {
            if stale { Button("Close") { dismiss() } }
            else { actions }
        }.frame(width: 512, height: 452).background(.canvas)
            .onAppear { if case .add = action { focused = true } }
            .onChange(of: model.revision) {
                if !saving { stale = (try? DecisionUpdateService(database: model.db).board(board.id)) != board }
            }
            .confirmationDialog("Remove this person and their conversation record from this decision?", isPresented: $removing) {
                if case let .entry(row, _) = action {
                    Button("Remove participant", role: .destructive) { commit(.remove(row.id), "Removed participant") }
                }
            }
    }

    @ViewBuilder private var add: some View {
        Text(verbatim: board.topic).font(.headline).lineLimit(2)
        if board.contactsEnabled {
            Picker("Participant", selection: $linked) {
                Text("Temporary label").tag(false)
                Text("From People").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
        }
        if linked && board.contactsEnabled {
            let existing = Set(board.rows.compactMap(\.member.personID))
            let available = model.items(PersonRecord.self).filter { !existing.contains($0.id) }
                .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            if available.isEmpty {
                Text("No other profiles are available. Use a temporary label or add a profile in People.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                ForEach(available) { person in
                    Button { contact = UpdateContact(person) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: contact?.id == person.id ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(contact?.id == person.id ? Color.brand : .mutedInk)
                            Text(verbatim: person.name).font(.headline).lineLimit(2)
                            Spacer()
                            Text(verbatim: person.role).foregroundStyle(.mutedInk).lineLimit(2)
                            Text(String(person.id.uuidString.prefix(5))).font(.system(.caption, design: .monospaced))
                                .foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle()).panel(padding: 11)
                    }.buttonStyle(.plain)
                }
            }
        } else {
            TextField("Name or role", text: $label).textFieldStyle(.roundedBorder).focused($focused)
            Text("This label stays with this decision. You can remove it later without changing People.")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }

    @ViewBuilder private func entry(_ row: DecisionUpdateBoard.Row, _ version: DecisionUpdateBoard.Version) -> some View {
        let old = row.member.events.last { $0.communicated && $0.version < version.number }
        HStack {
            Text(verbatim: row.name).font(.headline).lineLimit(2)
            if !row.role.isEmpty { Text(verbatim: row.role).font(.callout).foregroundStyle(.mutedInk).lineLimit(2) }
            if let code = row.shortCode {
                Text(code).font(.system(.caption, design: .monospaced)).foregroundStyle(.mutedInk)
                    .fixedSize().help("Profile identifier")
            }
            Spacer()
            InfoTag("v\(version.number)", color: .noticeInk)
        }
        VStack(alignment: .leading, spacing: 9) {
            if let prior = old, let note = board.version(prior.id) {
                words(note, heading: "Previously told", color: .mutedInk)
                Divider()
            }
            words(version, heading: board.current?.id == version.id ? "Current decision" : "Selected version", color: .noticeInk)
            if board.current?.id == version.id, board.correction(for: row.id) != nil {
                Button(copied ? "Copied" : old == nil ? "Copy decision" : "Copy update", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    copy(row.id)
                }.disabled(model.isPreview).help("Copy only the decision wording. The status stays unchanged.")
            }
        }.panel(padding: 12)
        Picker("What happened?", selection: $choice) {
            Text("Unknown").tag(nil as DecisionAudience.State?)
            ForEach(DecisionAudience.State.allCases, id: \.self) { value in
                if value != .unnecessary || old != nil { Text(value.label).tag(Optional(value)) }
            }
        }.labelsHidden().pickerStyle(.segmented)
        if let choice {
            DatePicker(choice == .unnecessary ? "Reviewed on" : "Conversation date", selection: $day, in: ...Date(), displayedComponents: .date)
            if choice == .unnecessary {
                TextField("Why is no update needed?", text: $reason, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(1...3)
            }
        } else if row.member.event(version.id) != nil {
            Text("Saving Unknown removes this version’s conversation record.").font(.callout).foregroundStyle(.amber)
        } else {
            Text("Choose the status yourself. Copying text never records a conversation.")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }

    private func words(_ version: DecisionUpdateBoard.Version, heading: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(heading).fontWeight(.medium)
                Spacer()
                Text("v\(version.number)").monospacedDigit()
                Text(version.timestamp, format: .dateTime.month().day()).monospacedDigit()
            }.font(.callout).foregroundStyle(color)
            Text(verbatim: version.title).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    @ViewBuilder private var actions: some View {
        switch action {
        case .add:
            Button("Add person") {
                if linked, let contact { commit(.link(contact), "Added person") }
                else { commit(.include(label), "Added participant") }
            }.disabled(linked ? contact == nil : label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
        case .entry(let row, let version):
            Button("Remove…", role: .destructive) { removing = true }
            Spacer()
            Button("Cancel") { dismiss() }
            Button("Save") {
                commit(.record(member: row.id, version: version.id, state: choice, day: day, reason: reason), "Conversation updated")
            }.disabled(choice == nil && row.member.event(version.id) == nil ||
                        choice == .unnecessary && reason.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .keyboardShortcut(.defaultAction)
        case .privacy:
            Button("Cancel") { dismiss() }
            Button(board.shareCounts ? "Revoke access" : "Share counts") {
                commit(.shareCounts(!board.shareCounts), board.shareCounts ? "Access revoked" : "Count sharing enabled")
            }
        case .erase:
            Button("Cancel") { dismiss() }
            Button("Clear conversation log", role: .destructive) { commit(.clear, "Conversation log cleared") }
        }
    }

    private func copy(_ member: UUID) {
        guard !model.isPreview else { return }
        do {
            let text = try DecisionUpdateService(database: model.db).correction(board, member: member)
            NSPasteboard.general.clearContents()
            copied = NSPasteboard.general.setString(text, forType: .string)
            if !copied { error = "The clipboard wasn’t available." }
        } catch { self.error = error.localizedDescription }
    }

    private func commit(_ change: DecisionUpdateService.Change, _ message: String) {
        guard !saving else { return }
        saving = true
        do {
            let service = DecisionUpdateService(database: model.db)
            let receipt = try service.apply(change, to: board)
            dismiss()
            model.reload()
            model.toast(message) { [weak model] in
                model?.write { try DecisionUpdateService(database: $0).undo(receipt) }
            }
        } catch { self.error = error.localizedDescription; saving = false }
    }
}
