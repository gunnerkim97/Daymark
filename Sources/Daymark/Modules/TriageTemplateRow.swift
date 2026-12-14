import SwiftUI
import DaymarkCore

struct TemplateRowEditor: View {
    let row: TriageRow
    let start: Date?
    let cancel: () -> Void
    let commit: (TriageRow) -> Void

    @State private var title = ""
    @State private var duration = ""
    @State private var priority = 0
    @State private var planned = false
    @State private var due = false
    @State private var plannedDay = "0"
    @State private var deadline = "0"
    @State private var steps = ""
    @State private var tags = ""
    @State private var notes = ""
    @State private var issue: String?
    @FocusState private var titleFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(row.title.isEmpty ? "Add a task" : "Task details")
                .font(.title2.weight(.semibold)).foregroundStyle(.ink)
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("Task title", text: $title).focused($titleFocused).font(.headline)
                    HStack(spacing: 10) {
                        Text("Estimate")
                        number("Estimate in minutes", $duration, range: 1...1440)
                        Text("min").foregroundStyle(.mutedInk)
                        Spacer()
                        Picker("Priority", selection: $priority) {
                            Text("None").tag(0)
                            Text("Low").tag(1)
                            Text("Medium").tag(2)
                            Text("High").tag(3)
                        }.frame(width: 185)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        offset("Plan on", enabled: $planned, value: $plannedDay, placeholder: "Inbox")
                        offset("Due by", enabled: $due, value: $deadline, placeholder: "No deadline")
                            .onChange(of: due) { _, enabled in
                                if enabled && row.deadlineOffset == nil && planned && deadline == "0" { deadline = plannedDay }
                            }
                    }.panel(padding: 12)
                    TextField("Tags, separated by commas", text: $tags)
                    multiline("Checklist", prompt: "One step per line", text: $steps)
                    multiline("Notes", prompt: "Optional context", text: $notes)
                }.textFieldStyle(.roundedBorder).padding(4)
            }
            if let issue { Text(issue).font(.callout).foregroundStyle(.coral).lineLimit(3) }
            HStack {
                Button("Cancel", action: cancel).keyboardShortcut(.cancelAction)
                Spacer()
                Button(row.title.isEmpty ? "Add task" : "Update task") { save() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.onAppear {
            title = row.title
            duration = String(row.duration)
            priority = row.priority
            planned = row.dayOffset != nil
            due = row.deadlineOffset != nil
            plannedDay = String(row.dayOffset ?? 0)
            deadline = String(row.deadlineOffset ?? 0)
            steps = row.steps.joined(separator: "\n")
            tags = row.tags.joined(separator: ", ")
            notes = row.notes
            titleFocused = true
            if !row.title.isEmpty {
                do { _ = try row.validated() }
                catch { issue = error.localizedDescription }
            }
        }
    }

    private func number(_ label: String, _ text: Binding<String>, range: ClosedRange<Int>) -> some View {
        HStack(spacing: 4) {
            TextField(label, text: text).frame(width: 56).multilineTextAlignment(.trailing)
                .monospacedDigit().accessibilityLabel(label)
            Stepper(label, value: Binding(get: {
                min(range.upperBound, max(range.lowerBound, Int(text.wrappedValue) ?? range.lowerBound))
            }, set: { text.wrappedValue = String($0) }), in: range).labelsHidden()
        }
    }

    private func offset(_ label: String, enabled: Binding<Bool>, value: Binding<String>, placeholder: String) -> some View {
        HStack {
            Toggle(label, isOn: enabled).frame(width: 92, alignment: .leading)
            if enabled.wrappedValue {
                Text("Day")
                number("\(label) day", value, range: TriageTemplate.offsets)
                Spacer()
                if let start, let date = row.date(for: Int(value.wrappedValue), from: start) {
                    Text(date.formatted(date: .abbreviated, time: .omitted)).foregroundStyle(.brand)
                } else if let days = Int(value.wrappedValue), TriageTemplate.offsets.contains(days) {
                    Text(days == 0 ? "Start date" : days == 1 ? "1 day after start" : "\(days) days after start")
                        .foregroundStyle(.mutedInk)
                }
            } else {
                Spacer()
                Text(placeholder).foregroundStyle(.mutedInk)
            }
        }.frame(minHeight: 24)
    }

    private func multiline(_ label: String, prompt: String, text: Binding<String>) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(label).frame(width: 74, alignment: .leading).padding(.top, 3)
            TextEditor(text: text).font(.body).scrollContentBackground(.hidden)
                .padding(.vertical, 5).frame(height: 56)
                .background(.paper, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.line).allowsHitTesting(false))
                .overlay(alignment: .topLeading) {
                    if text.wrappedValue.isEmpty {
                        Text(prompt).padding(6).foregroundStyle(.mutedInk)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
                .accessibilityLabel(label).accessibilityHint(prompt)
        }
    }

    private func save() {
        var edited = row
        edited.title = title
        edited.duration = Int(duration) ?? 0
        edited.priority = priority
        edited.dayOffset = planned ? (Int(plannedDay) ?? -1) : nil
        edited.deadlineOffset = due ? (Int(deadline) ?? -1) : nil
        if steps != row.steps.joined(separator: "\n") { edited.steps = steps.components(separatedBy: .newlines) }
        if tags != row.tags.joined(separator: ", ") { edited.tags = tags.components(separatedBy: ",") }
        edited.notes = notes
        do { commit(try edited.validated()) }
        catch { issue = error.localizedDescription }
    }
}
