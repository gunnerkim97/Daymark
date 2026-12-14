import SwiftUI
import DaymarkCore

/// Use in persistent in-page controls. Menus should ask the shell to present
/// TeamDelegation directly so that closing a menu cannot detach its sheet.
struct TeamLauncher: View {
    @EnvironmentObject private var model: Workspace
    @State private var presenting = false
    var taskID: UUID? = nil
    var memberIDs: Set<UUID> = []

    var body: some View {
        if model.enabled(.agents) && (taskID == nil || model.enabled(.tasks)) {
            Button("Delegate…", systemImage: "person.2") { presenting = true }
                .help("Choose team members and review what each receives")
                .sheet(isPresented: $presenting) { TeamDelegation(taskID: taskID, memberIDs: memberIDs) }
        }
    }
}

struct TeamDelegation: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<UUID>
    @State private var recipients: Set<UUID> = []
    @State private var context: AgentRequest
    @State private var choosingTask = false
    @State private var choosingNote = false
    @State private var addingMember = false
    @State private var editing: TeamMember?
    @State private var issue: String?
    @State private var preview: TeamPreview?
    @State private var submitted = false

    init(taskID: UUID? = nil, memberIDs: Set<UUID> = []) {
        _selection = State(initialValue: memberIDs)
        _context = State(initialValue: AgentRequest(prompt: "", taskID: taskID))
    }

    private var members: [TeamMember] {
        model.items(TeamMember.self).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var draft: TeamDraft {
        TeamDraft(memberIDs: members.filter { selection.contains($0.id) }.map(\.id), taskID: context.taskID,
                  noteIDs: context.noteIDs, noteRecipients: recipients, request: context.prompt)
    }
    private var missingContext: Bool {
        !model.enabled(.agents) || (context.taskID != nil && !model.enabled(.tasks)) ||
            (!context.noteIDs.isEmpty && !model.enabled(.library))
    }
    private var remaining: Int { TeamService.recipientLimit - selection.count }
    private var canReview: Bool {
        !missingContext && !selection.isEmpty && !submitted && (context.noteIDs.isEmpty || !recipients.isEmpty)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let preview {
                TeamReview(preview: preview)
            } else {
                HStack {
                    Text("Delegate").font(.title2.bold())
                    Spacer()
                    Button("New member…", systemImage: "plus") { addingMember = true }
                }
                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        contextPicker
                        TextField("Shared request for this assignment (optional)", text: $context.prompt, axis: .vertical)
                            .lineLimit(2...6).textFieldStyle(.roundedBorder).accessibilityLabel("Shared request")
                        memberPicker
                    }.padding(4)
                }
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.coral)
                    .font(.system(size: 12)).lineLimit(3)
            }
            Divider()
            HStack(spacing: 10) {
                if preview != nil {
                    Button("Back", systemImage: "chevron.left") { preview = nil; issue = nil }
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let preview {
                    Button(preview.recipients.count == 1 ? "Run 1 request" : "Run \(preview.recipients.count) requests") {
                        send(preview)
                    }.buttonStyle(.borderedProminent).disabled(submitted || missingContext)
                } else {
                    Button("Review requests", systemImage: "arrow.right") { review() }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!canReview)
                }
            }
        }.padding(22).frame(width: 560, height: 484)
            .sheet(isPresented: $addingMember) {
                TeamMemberEditor { member in
                    if remaining > 0 { selection.insert(member.id) }
                }
            }
            .sheet(item: $editing) { member in TeamMemberEditor(member: member) }
            .onChange(of: context.noteIDs) { if context.noteIDs.isEmpty { recipients = [] } }
            .onChange(of: members.map(\.id)) {
                if preview == nil {
                    selection.formIntersection(members.map(\.id))
                    recipients.formIntersection(selection)
                }
            }
    }

    private var contextPicker: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Shared context").font(.headline)
                Spacer()
                if model.enabled(.tasks) {
                    Button(context.taskID == nil ? "Add task" : "Change task", systemImage: "checklist") { choosingTask = true }
                        .popover(isPresented: $choosingTask) { AgentContextList(draft: $context, notes: false) }
                }
                if model.enabled(.library) {
                    Button("Choose notes", systemImage: "books.vertical") { choosingNote = true }
                        .popover(isPresented: $choosingNote) { AgentContextList(draft: $context, notes: true) }
                }
            }
            if let taskID = context.taskID {
                let task = model.enabled(.tasks) ? model.item(WorkItem.self, id: taskID) : nil
                attachment(title: task?.title, icon: "checklist") { context.taskID = nil }
                Text("Each selected member receives the task and its details.").font(.system(size: 12)).foregroundStyle(.mutedInk)
            }
            if !context.noteIDs.isEmpty {
                TagFlow {
                    ForEach(context.noteIDs, id: \.self) { id in
                        let note = model.enabled(.library) ? model.item(Note.self, id: id) : nil
                        Button { context.noteIDs.removeAll { $0 == id } } label: {
                            InfoTag(note?.title ?? "Missing note", symbol: "xmark", color: note == nil ? .coral : .tide)
                        }.buttonStyle(.plain).accessibilityLabel("Remove " + (note?.title ?? "missing note"))
                    }
                }
            }
        }
    }

    private func attachment(title: String?, icon: String, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Label(title ?? "Unavailable task", systemImage: icon).foregroundStyle(title == nil ? Color.coral : .ink).lineLimit(1)
            Spacer()
            IconButton("Remove task", "xmark", action: remove)
        }.padding(.leading, 10).padding(.trailing, 2).padding(.vertical, 2)
            .background(.paper, in: RoundedRectangle(cornerRadius: 8))
    }

    private var memberPicker: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Members").font(.headline)
                Spacer()
                Text("\(selection.count) of \(TeamService.recipientLimit) selected")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.mutedInk)
            }
            if !context.noteIDs.isEmpty {
                Text("Choose who can read the selected notes.").font(.system(size: 12, weight: .medium)).foregroundStyle(.tide)
            }
            if members.isEmpty {
                VStack(spacing: 12) {
                    Text("A member pairs a connection with a reusable request.").foregroundStyle(.mutedInk)
                    Button("Create first member") { addingMember = true }
                }.frame(maxWidth: .infinity).panel()
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
                    ForEach(members) { member in memberOption(member) }
                }
            }
        }
    }

    private func memberOption(_ member: TeamMember) -> some View {
        let selected = selection.contains(member.id)
        let profile = model.item(AgentProfile.self, id: member.profileID)
        let description = [member.name, member.role.label, profile?.name ?? "connection missing"].joined(separator: ", ")
        return VStack(alignment: .leading, spacing: 9) {
            Button {
                if selected {
                    selection.remove(member.id)
                    recipients.remove(member.id)
                } else if remaining > 0 && profile != nil {
                    selection.insert(member.id)
                }
            } label: {
                TeamRecipientLabel(member: member, selected: selected, profile: profile)
            }.buttonStyle(.plain).disabled(!selected && (remaining == 0 || profile == nil))
                .accessibilityLabel(description)
                .accessibilityValue(selected ? "Selected" : "Unselected").help(member.brief)
            if profile == nil {
                Button("Replace missing connection…") { editing = member }
                    .buttonStyle(.plain).foregroundStyle(.brand).font(.system(size: 12))
            }
            if !context.noteIDs.isEmpty {
                Toggle("Include notes", isOn: Binding(get: { recipients.contains(member.id) }, set: { on in
                    if on { recipients.insert(member.id) } else { recipients.remove(member.id) }
                })).disabled(!selected || profile == nil).toggleStyle(.checkbox)
                    .accessibilityLabel("Share notes with " + member.name)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(.paper, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Color.brand : .line, lineWidth: selected ? 1.5 : 1)
                .allowsHitTesting(false))
    }

    private func review() {
        guard canReview else { return }
        do {
            guard draft.memberIDs.count == selection.count else { throw DaymarkError("Review the updated member list.") }
            preview = try TeamService(database: model.db).preview(draft)
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func send(_ reviewed: TeamPreview) {
        guard !submitted, !missingContext else { return }
        submitted = true
        do {
            let service = TeamService(database: model.db)
            let batch = try service.prepare(reviewed)
            model.reload()
            dismiss()
            model.go(.agents, id: batch.id)
            Task { @MainActor in
                do {
                    let results = try await service.execute(batch)
                    model.reload()
                    if model.page != .agents {
                        let done = results.filter { $0.status == .completed }.count
                        model.toast("Team completed \(done) of \(batch.runIDs.count) requests.")
                    }
                } catch { model.reload(); model.report(error) }
            }
        } catch {
            model.reload()
            preview = nil
            submitted = false
            issue = error.localizedDescription
        }
    }
}

private struct TeamRecipientLabel: View {
    let member: TeamMember
    let selected: Bool
    let profile: AgentProfile?

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                TeamSymbol(role: member.role, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(member.name).fontWeight(.semibold).lineLimit(1)
                    Text(member.role.label).font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle").font(.system(size: 16))
                    .foregroundStyle(selected ? Color.brand : .mutedInk)
            }
            Text(member.brief).lineLimit(2, reservesSpace: true)
                .font(.system(size: 12)).foregroundStyle(.mutedInk).multilineTextAlignment(.leading)
            if let profile {
                InfoTag(profile.name, symbol: profile.provider.teamIcon, color: .mutedInk, dense: true)
            }
        }.contentShape(Rectangle())
    }
}

struct TeamReview: View {
    let preview: TeamPreview
    @State private var expanded = Set<UUID>()

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Review requests").font(.title2.bold())
            Text("Each member runs independently. Your provider may charge for each request.")
                .font(.system(size: 12)).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(preview.recipients) { recipient in
                        VStack(alignment: .leading, spacing: 9) {
                            HStack(spacing: 10) {
                                TeamSymbol(role: recipient.member.role)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(recipient.member.name).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                                    Text(recipient.profile.name).font(.system(size: 12)).foregroundStyle(.mutedInk)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                Spacer(minLength: 0)
                                InfoTag(recipient.member.role.label, color: .iris, dense: true)
                            }
                            VStack(alignment: .leading, spacing: 5) {
                                Label(recipient.profile.modelLabel, systemImage: "cpu")
                                Label(recipient.profile.provider.isCLI ? recipient.profile.destination : recipient.profile.endpoint,
                                      systemImage: recipient.profile.provider.teamIcon)
                            }.font(.system(size: 12)).foregroundStyle(.mutedInk).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                            if recipient.profile.provider.isCLI && recipient.profile.provider.executableURL == nil {
                                Label("CLI not found on this Mac. This request will fail.", systemImage: "exclamationmark.triangle")
                                    .foregroundStyle(.amber).font(.system(size: 12))
                            }
                            TagFlow {
                                if recipient.request.taskID != nil { InfoTag("Task", symbol: "checklist", dense: true) }
                                let count = recipient.request.noteIDs.count
                                InfoTag(count == 0 ? "No notes" : count == 1 ? "1 note" : "\(count) notes",
                                        symbol: "books.vertical", color: count == 0 ? .mutedInk : .tide, dense: true)
                            }
                            DisclosureGroup("Full message", isExpanded: Binding(get: { expanded.contains(recipient.id) }, set: { show in
                                if show { expanded.insert(recipient.id) } else { expanded.remove(recipient.id) }
                            })) {
                                Text(verbatim: recipient.message).textSelection(.enabled).lineSpacing(3)
                                    .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                                    .padding(10).background(.wash, in: RoundedRectangle(cornerRadius: 9)).padding(.top, 6)
                            }.accessibilityLabel("Full message for " + recipient.member.name)
                        }.panel(padding: 14)
                    }
                }
            }
        }
    }
}
