import SwiftUI
import DaymarkCore

@MainActor
struct ReminderCopySheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var flow: ReminderFlow
    @State private var size: CGSize

    init(projectID: UUID?) {
        _flow = State(initialValue: ReminderFlow(projectID: projectID))
        _size = State(initialValue: Self.size(in: NSApp.mainWindow?.contentView?.bounds.size ?? .zero))
    }

    static func size(in parent: CGSize) -> CGSize {
        CGSize(width: min(690, max(570, parent.width - 72)), height: min(640, max(505, parent.height - 94)))
    }

    #if DEBUG
    init(flow: ReminderFlow, parent: CGSize) {
        _flow = State(initialValue: flow)
        _size = State(initialValue: Self.size(in: parent))
    }
    #endif

    private var height: CGFloat {
        switch flow.stage {
        case .welcome: return (size.width > 620 ? 420 : 466) + (flow.issue == nil ? 0 : 39)
        case .lists(let choices): return min(size.height, max(300, CGFloat(choices.count) * 68 + 132))
        case .review(_, let review): return review.rows.isEmpty ? 330 : size.height
        case .receipt(let result): return min(size.height, max(266, CGFloat(result.tasks.count) * 56 + 203))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.enabled(.tasks) {
                Group {
                    switch flow.stage {
                    case .welcome: welcome
                    case .lists(let choices): ReminderLists(flow: flow, choices: choices)
                    case .review(let source, let review): ReminderReview(flow: flow, list: source, review: review)
                    case .receipt(let receipt): ReminderReceipt(flow: flow, receipt: receipt)
                    }
                }.disabled(flow.busy)
                if let issue = flow.issue {
                    Label(issue, systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.coral)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                EmptyPanel("Tasks is off", symbol: "checklist", message: "Turn on Tasks in Settings to copy reminders.")
            }
            footer
        }
        .padding(20)
        .frame(width: size.width, height: height)
        .foregroundStyle(.ink).background(.canvas)
        .interactiveDismissDisabled(flow.writing)
        .onDisappear { flow.cancelRead() }
        .onChange(of: flow.didUndo) { if flow.didUndo { dismiss() } }
        .onChange(of: model.enabled(.tasks)) { if !model.enabled(.tasks) { flow.cancelRead() } }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 12) {
                Image(systemName: "list.bullet.circle.fill").font(.system(size: 36)).foregroundStyle(.brand)
                VStack(alignment: .leading, spacing: 4) {
                    Text("Copy from Reminders").font(.title2.weight(.semibold))
                    Text("Bring selected reminders into Daymark as tasks.").foregroundStyle(.mutedInk)
                }
            }
            VStack(alignment: .leading, spacing: 16) {
                detail("list.bullet.rectangle", .brand, "Choose one list",
                       "macOS requests full access to Reminders. Daymark reads pending items only in the list you choose.")
                Divider()
                detail("checkmark.square", .good, "Select what to copy",
                       "Copy titles and priorities. Use due dates as deadlines or planned days, or leave dates out.")
                Divider()
                detail("lock", .iris, "Keep the originals",
                       "Notes, times, alerts and repeat rules stay in Reminders. Changes in either app stay there.")
            }.panel(padding: 17)
            Spacer(minLength: 0)
            Text("Saved copies are ordinary Daymark tasks. They’re included in task exports and available to connected tools.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func detail(_ symbol: String, _ color: Color, _ title: String, _ description: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).font(.title3).foregroundStyle(color)
                .frame(width: 32, height: 32).background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(description).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if let activity = flow.activity {
                ProgressView().controlSize(.small)
                Text(activity.rawValue).font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Cancel") { flow.cancelRead(); dismiss() }.keyboardShortcut(.cancelAction).disabled(flow.writing)
            } else if !model.enabled(.tasks) {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            } else {
                switch flow.stage {
                case .welcome:
                    Spacer()
                    cancel
                    Button("Show lists…") { flow.chooseList(model) }
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                case .lists(let choices):
                    if !choices.isEmpty {
                        Text("Choose a list to see pending reminders.").font(.callout).foregroundStyle(.mutedInk)
                    }
                    Spacer()
                    cancel
                case .review(_, let review) where review.rows.isEmpty:
                    Spacer()
                    Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
                case .review(_, let review):
                    let count = flow.selected.count
                    InfoTag("\(count) selected", symbol: "checkmark.square", color: count == 0 ? .mutedInk : .brand)
                        .monospacedDigit()
                    if review.rows.count > ReminderImport.selectionLimit {
                        Text("Up to 200 per copy").font(.caption).foregroundStyle(.mutedInk)
                    }
                    Spacer()
                    cancel
                    Button(count == 1 ? "Copy 1 task" : count > 0 ? "Copy \(count) tasks" : "Copy tasks") {
                        flow.copy(model)
                    }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.return, modifiers: .command).help("Copy selected tasks (⌘Return)")
                    .disabled(count == 0 || count > ReminderImport.selectionLimit)
                case .receipt:
                    Button("Undo copy", systemImage: "arrow.uturn.backward") { flow.undo(model) }
                        .keyboardShortcut("z", modifiers: .command)
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }.frame(minHeight: 26)
    }

    private var cancel: some View {
        Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
    }
}

private struct ReminderLists: View {
    @EnvironmentObject private var model: Workspace
    let flow: ReminderFlow
    let choices: [ReminderListChoice]
    @State private var query = ""

    var body: some View {
        let visible = choices.filter { query.isEmpty || $0.name.localizedStandardContains(query)
            || $0.account.localizedStandardContains(query) }
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Choose a list").font(.title2.weight(.semibold))
                Spacer()
                TextField("Find a list", text: $query).frame(maxWidth: 184)
                IconButton("Refresh lists", "arrow.clockwise") { flow.chooseList(model) }
            }
            if visible.isEmpty {
                EmptyPanel(choices.isEmpty ? "No lists available" : "No matching lists", symbol: "list.bullet",
                           message: choices.isEmpty ? "Add a list in Reminders, then refresh." : "Try a different list or account.")
                    .panel()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(visible) { list in
                            Button { flow.load(list, workspace: model) } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "list.bullet.circle.fill").font(.title).foregroundStyle(.brand)
                                    Text(list.name).font(.headline).lineLimit(2).multilineTextAlignment(.leading)
                                        .help(list.name)
                                    Spacer(minLength: 5)
                                    if !list.account.isEmpty {
                                        InfoTag(list.account, symbol: "person.crop.circle", color: .mutedInk)
                                            .frame(maxWidth: 178, alignment: .trailing)
                                    }
                                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                                }.panel(padding: 14).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(2)
                }
            }
        }
    }
}

private struct ReminderReceipt: View {
    @EnvironmentObject private var model: Workspace
    let flow: ReminderFlow
    let receipt: Triage.Creation

    var body: some View {
        let count = receipt.tasks.count
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.largeTitle).foregroundStyle(.good)
                VStack(alignment: .leading, spacing: 4) {
                    Text(count == 1 ? "Copied 1 task" : "Copied \(count) tasks").font(.title2.weight(.semibold))
                    Text("The originals are unchanged.").foregroundStyle(.mutedInk)
                }
                Spacer()
                if model.enabled(.projects), let id = receipt.tasks.first?.projectID, let project = model.item(Project.self, id: id) {
                    InfoTag(project.name, symbol: "folder", color: .project(project.tint))
                        .frame(maxWidth: 180, alignment: .trailing)
                }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(receipt.tasks) { item in
                        Button { flow.open(item.id, in: model) } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark").foregroundStyle(.good)
                                Text(item.title).fontWeight(.medium).lineLimit(2).help(item.title)
                                Spacer()
                                if let deadline = item.deadline {
                                    InfoTag("Due " + deadline.formatted(date: .abbreviated, time: .omitted),
                                            symbol: "flag", color: .iris, dense: true).fixedSize()
                                } else if let day = item.day {
                                    InfoTag(day.formatted(date: .abbreviated, time: .omitted), symbol: "calendar", dense: true).fixedSize()
                                } else {
                                    InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true)
                                }
                                Image(systemName: "chevron.right").foregroundStyle(.mutedInk).font(.callout)
                            }.padding(.horizontal, 14).padding(.vertical, 12).contentShape(Rectangle())
                        }.buttonStyle(.plain).multilineTextAlignment(.leading).help("Open the copied task")
                        if item.id != receipt.tasks.last?.id { Divider().padding(.leading, 39) }
                    }
                }
            }.panel(padding: 4)
            Text("Undo is available until you leave this summary. Daymark keeps the whole group if a task has changed or gained a link.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }
}
