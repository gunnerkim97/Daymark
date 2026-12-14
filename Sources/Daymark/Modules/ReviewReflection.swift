import SwiftUI
import DaymarkCore

struct ReviewReflection: View {
    let record: DailyRecord
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            if !record.win.isEmpty { paragraph("What went well", "sun.max", .good, record.win) }
            if !record.next.isEmpty { paragraph("Next step", "arrow.right", .brand, record.next) }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func paragraph(_ heading: String, _ symbol: String, _ tint: Color, _ body: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Label(heading, systemImage: symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(tint)
            Text(verbatim: body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct ReviewHighlights: View {
    let records: [DailyRecord]
    let select: (Date) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Daily reflections").font(.system(size: 15, weight: .semibold))
            ForEach(records) { record in
                Button { select(record.day) } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(record.day, format: .dateTime.weekday().month().day()).foregroundStyle(.mutedInk)
                            .frame(width: 103, alignment: .leading)
                        Text(verbatim: record.win.isEmpty ? record.next : record.win)
                            .lineLimit(2).multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").foregroundStyle(.mutedInk).imageScale(.small)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open reflection")
            }
        }.panel()
    }
}

struct ReflectionEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    private let original: DailyRecord?
    private let examples: ReviewDay?
    @State private var record: DailyRecord
    @State private var create = false
    @State private var deleting = false
    @State private var issue: String?
    @FocusState private var writing: Bool

    init(day: Date, original: DailyRecord?, examples: ReviewDay? = nil) {
        self.examples = examples
        self.original = original
        _record = State(initialValue: original ?? DailyRecord(day: day))
    }

    private var canCreate: Bool {
        model.enabled(.tasks) && !record.next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(record.day, format: .dateTime.weekday(.wide).month(.wide).day()).font(.system(size: 18, weight: .semibold))
            HStack {
                Label("What went well?", systemImage: "sun.max").fontWeight(.medium)
                Spacer()
                if let examples, !examples.completed.isEmpty, model.enabled(.tasks) {
                    Menu("From completed tasks") {
                        ForEach(examples.completed.prefix(20)) { task in
                            Button(String(task.title.prefix(90))) { record.win = task.title }
                        }
                    }.fixedSize().disabled(!record.win.isEmpty).help("Fill an empty highlight with a completed task")
                }
            }
            TextField("One thing worth remembering", text: $record.win, axis: .vertical).lineLimit(3...6).focused($writing)
            HStack {
                Label("What comes next?", systemImage: "arrow.right").fontWeight(.medium)
                Spacer()
                if let examples, model.enabled(.focus) {
                    let sessions = examples.sessions.filter { $0.cue != nil }
                    if !sessions.isEmpty {
                        Menu("From session notes") {
                            ForEach(sessions.prefix(20)) { session in
                                if let cue = session.cue {
                                    Button(String(cue.prefix(90))) { record.next = cue }
                                }
                            }
                        }.fixedSize().disabled(!record.next.isEmpty).help("Fill an empty next step with a session note")
                    }
                }
            }
            TextField("A first step", text: $record.next, axis: .vertical).lineLimit(2...5)
            if canCreate {
                Toggle("Also add the next step as a task for tomorrow", isOn: $create)
                    .toggleStyle(.checkbox)
            }
            if let issue { Text(verbatim: issue).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                if original != nil { Button("Delete…", role: .destructive) { deleting = true } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { save() }.keyboardShortcut(.defaultAction)
                    .disabled(record.win.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
                              record.next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 465).foregroundStyle(.ink)
            .onAppear { writing = true }
            .onChange(of: canCreate) { if !canCreate { create = false } }
            .alert("Delete this reflection?", isPresented: $deleting) {
                Button("Cancel", role: .cancel) {}
                Button("Delete reflection", role: .destructive) { save(delete: true) }
            } message: { Text("Tasks you created from it will stay in your plan.") }
    }

    private func save(delete: Bool = false) {
        let task = canCreate && create
        do {
            if delete { try original?.deleteReflection(in: model.db) }
            else { try record.saveReflection(replacing: original, in: model.db, createTask: task) }
            model.reload()
            dismiss()
            model.toast(delete ? "Reflection deleted" : task ? "Reflection saved and task added for tomorrow" : "Reflection saved")
        } catch {
            issue = error.localizedDescription
            model.reload()
        }
    }
}

extension ReviewData {
    /// A plain-text draft only. The Library editor owns confirmation and saving.
    func note(range: String, metrics: [ReviewMetric]) -> Note {
        func excerpt(_ text: String, limit: Int) -> String {
            let prefix = text.prefix(limit)
            return prefix.endIndex == text.endIndex ? text : String(prefix) + "…"
        }
        var body = [String]()
        if let selected { body.append(label(selected).name + "\n") }
        body += metrics.map { $0.spoken($0.value(week.totals)) }
        for day in week.days {
            guard day.reflection != nil || !day.completed.isEmpty || !day.unfinished.isEmpty || !day.sessions.isEmpty else { continue }
            body.append("\n## " + day.day.formatted(.dateTime.weekday(.wide).month(.wide).day()))
            if let reflection = day.reflection {
                if !reflection.win.isEmpty { body.append(excerpt(reflection.win, limit: 2000)) }
                if !reflection.next.isEmpty { body.append("Next step\n" + excerpt(reflection.next, limit: 2000)) }
            }
            if !day.sessions.isEmpty { body.append("\(Display.minutes(day.minutes)) of recorded focus") }
            for tasks in [day.completed, day.unfinished] where !tasks.isEmpty {
                body.append(tasks.first?.isDone == true ? "Completed" : "Still open")
                for task in tasks.prefix(12) { body.append("- " + excerpt(task.title, limit: 250)) }
                if tasks.count > 12 { body.append("And \(tasks.count - 12) more") }
            }
        }
        var note = Note(title: "Week in review, " + range, body: body.joined(separator: "\n"))
        note.origin = "Review"
        note.tags = ["weekly-review"]
        return note
    }
}
