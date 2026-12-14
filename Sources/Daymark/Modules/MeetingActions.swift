import SwiftUI
import DaymarkCore

struct MeetingActions: View {
    @Binding var meeting: MeetingRecord
    @Binding var title: String
    @FocusState private var focused: Bool

    private var clean: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var full: Bool { meeting.actions.count >= MeetingRecord.maximumActions }

    var body: some View {
        ScrollViewReader { scroll in
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField("Add an action…", text: $title)
                        .textFieldStyle(.plain).focused($focused)
                        .onSubmit { add(scroll) }.accessibilityLabel("New action")
                    Button("Add", systemImage: "plus") { add(scroll) }
                        .disabled(clean.isEmpty || full)
                }.panel(padding: 10)
                if full { Text("This meeting has \(MeetingRecord.maximumActions) actions.").foregroundStyle(.mutedInk) }
                if meeting.actions.isEmpty {
                    EmptyPanel("What happens next?", symbol: "checklist",
                               message: "Add one commitment at a time. Save it as a note or review it for Tasks.")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach($meeting.actions) { $action in
                                if action.taskID == nil {
                                    let id = action.id
                                    MeetingCommitment(action: $action) { meeting.actions.removeAll { $0.id == id } }
                                        .id(id)
                                } else {
                                    HStack {
                                        Image(systemName: "link").foregroundStyle(.tide)
                                        Text(action.title).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                                        InfoTag("Saved link", color: .tide)
                                    }.panel(padding: 10).help("Change this link from the saved meeting")
                                }
                            }
                        }.padding(1)
                    }.scrollIndicators(.never).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }.onAppear { focused = true }
    }

    private func add(_ proxy: ScrollViewProxy) {
        guard !clean.isEmpty, !full else { return }
        let next = MeetingAction(title: clean)
        meeting.actions.append(next)
        title = ""
        focused = true
        DispatchQueue.main.async { proxy.scrollTo(next.id, anchor: .bottom) }
    }
}

private struct MeetingCommitment: View {
    @Binding var action: MeetingAction
    let remove: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 9) {
                Image(systemName: "circle.dashed").foregroundStyle(.tide)
                TextField("Action title", text: $action.title).fontWeight(.medium).textFieldStyle(.plain)
                IconButton("Remove action", "xmark", action: remove)
            }
            HStack(spacing: 9) {
                Image(systemName: "person").foregroundStyle(.mutedInk)
                TextField("Owner (optional)", text: $action.owner).textFieldStyle(.plain)
                    .help("A label for your notes. No messages will be sent.")
                Spacer(minLength: 6)
                Toggle("Deadline", isOn: Binding(
                    get: { action.deadline != nil },
                    set: { action.deadline = $0 ? Calendar.current.startOfDay(for: Date()) : nil }
                )).fixedSize()
                if action.deadline != nil {
                    DatePicker("Action deadline", selection: Binding(
                        get: { action.deadline ?? Date() },
                        set: { action.deadline = Calendar.current.startOfDay(for: $0) }
                    ), displayedComponents: .date).labelsHidden().fixedSize()
                }
            }.font(.system(size: 12)).foregroundStyle(.mutedInk)
        }.panel(padding: 10)
    }
}
