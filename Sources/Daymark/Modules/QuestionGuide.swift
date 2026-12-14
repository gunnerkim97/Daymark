import SwiftUI
import DaymarkCore

/// A complete round trip in a temporary database. The same choice, desktop
/// review and collection methods are used by real clients.
@MainActor
struct QuestionLesson {
    let workspace: Workspace
    let shared: WorkerChoice
    let folder: URL

    static func make() throws -> Self {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        do {
            let db = try Database(url: folder.appendingPathComponent("questions.sqlite"))
            let workspace = Workspace(database: db)
            let shared = try install(in: db)
            workspace.reload()
            return Self(workspace: workspace, shared: shared, folder: folder)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }

    @discardableResult
    static func install(in db: Database, projectID: UUID? = nil, taskID: UUID? = nil) throws -> WorkerChoice {
        let service = QuestionService(database: db)
        let shared = WorkerChoice(title: "Finished page size", context: "First edition of the harbour journal. Measure after trimming.",
                                  options: ["A5", "B5", "A4"], projectID: projectID)
        try service.replace(nil, with: shared)
        let paper = WorkerChoice(title: "Press sheet size", context: "Use the size of the paper loaded into the press.",
                                 options: ["A3", "SRA3", "A2"], projectID: projectID)
        try service.replace(nil, with: paper)
        let agents = AgentService(database: db)
        for (name, job, prompt, choice) in [
            ("Layout", "Set the page grid", "What size should the finished pages be?", shared),
            ("Cover", "Check the spine width", "Which trim size did you pick for the first edition?", shared),
            ("Preflight", "Verify bleed and margins", "What page size should I check?", shared),
            ("Press", "Lay out sheets for printing", "What size should the press sheet be?", paper)
        ] {
            let run = try agents.beginExternal(title: job, agent: name, taskID: taskID, acceptsQuestions: true)
            try service.ask(runID: run.id, sequence: 1, message: prompt, choiceID: choice.id, revision: choice.revision)
        }
        return shared
    }

    func collect() throws {
        let service = QuestionService(database: workspace.db)
        for row in workspace.questionIndex.outbox {
            _ = try service.poll(id: row.id, runID: row.post.runID, receive: true)
        }
        workspace.reload()
    }
}

struct QuestionGuide: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lesson: QuestionLesson?
    @State private var problem: String?
    @State private var example = true
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Local worker questions").font(.title3.weight(.semibold))
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
            Picker("Instructions", selection: $example) {
                Text("Try an example").tag(true)
                Text("Connect a worker").tag(false)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
            if example {
                if let lesson {
                    Practice(lesson: lesson, reset: load)
                        .environmentObject(lesson.workspace).id(lesson.folder)
                } else if let problem {
                    Text(problem).foregroundStyle(.coral)
                    Button("Retry", action: load)
                    Spacer()
                } else {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            } else { instructions }
        }.padding(20).frame(width: 547, height: 487).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { if lesson == nil { load() } }
            .onDisappear { clear() }
    }
    private func clear() {
        if let folder = lesson?.folder {
            lesson = nil
            try? FileManager.default.removeItem(at: folder)
        }
    }
    private func load() {
        clear()
        do { problem = nil; lesson = try .make() }
        catch { problem = error.localizedDescription }
    }

    private var instructions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("Use the daymarkctl command inside the app bundle with a trusted local client. Terminal status hooks only report activity.")
                command("1. Start a cooperating run", "daymarkctl agent begin --agent Layout --title 'Page grid' --questions true")
                command("2. Read a choice and its revision", "daymarkctl question choices")
                command("3. Pause and ask", "daymarkctl question ask --run RUN_ID --sequence 1 --message 'Trim size?' --choice CHOICE_ID --revision REVISION_ID")
                Text("Use the ID returned by step 3 for QUESTION_ID. For a direct question, omit both choice and revision.")
                command("4. Collect a reply or decline", "daymarkctl question poll --run RUN_ID --id QUESTION_ID --receive true")
                command("5. Report progress separately", "daymarkctl agent report --id RUN_ID --sequence 2 --status running --summary 'Preparing the grid'")
                Text("A newer sequence closes the earlier request. Worker labels are self-reported. Keep credentials, permissions and executable instructions out of replies.")
                    .foregroundStyle(.mutedInk)
            }.padding(.trailing, 7).fixedSize(horizontal: false, vertical: true)
        }.panel(padding: 13)
    }
    private func command(_ heading: String, _ sample: String) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(heading).font(.headline)
            Text(verbatim: sample).font(.system(.callout, design: .monospaced))
                .textSelection(.enabled).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                .padding(8).frame(maxWidth: .infinity, alignment: .leading).background(.canvas, in: RoundedRectangle(cornerRadius: 7))
        }
    }

    private struct Practice: View {
        let lesson: QuestionLesson
        let reset: () -> Void
        @EnvironmentObject private var model: Workspace
        @State private var opening: QuestionIndex.Group?
        @State private var error: String?
        var body: some View {
            let index = model.questionIndex
            return VStack(alignment: .leading, spacing: 13) {
                Text("Three workers need the finished page size. The fourth needs a different measurement. Try sending one answer to the first group.")
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Fact(label: "Waiting", value: "\(index.recipients)", symbol: "hourglass", color: .amber)
                    Fact(label: "Replied", value: "\(index.outbox.count)", symbol: "text.bubble", color: .brand)
                    Fact(label: "Collected", value: "\(index.collected)", symbol: "tray.and.arrow.down", color: .good)
                }.panel(padding: 12)
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach([lesson.shared.id] + index.waiting.compactMap(\.first.choice?.id).filter { $0 != lesson.shared.id }, id: \.self) { id in
                            if let group = index.waiting.first(where: { $0.first.choice?.id == id }) {
                                HStack {
                                    QuestionWorkers(posts: group.posts, small: true)
                                    Text(group.first.heading).font(.headline)
                                    Spacer()
                                    Button("Review") { opening = group }
                                }.panel(padding: 11)
                            }
                        }
                        ForEach(index.outbox + index.history) { entry in
                            HStack {
                                Text(entry.post.agent).fontWeight(.medium)
                                Spacer()
                                Text(entry.post.reply?.text ?? "Declined")
                                InfoTag(entry.state.label, color: entry.state.color, dense: true)
                            }.padding(.horizontal, 9)
                        }
                    }
                }
                if let error { Text(error).foregroundStyle(.coral).font(.callout) }
                HStack {
                    Button("Reset", action: reset)
                    Spacer()
                    Button("Simulate collection") {
                        do { try lesson.collect() } catch { self.error = error.localizedDescription }
                    }.disabled(index.outbox.isEmpty)
                }
                Text("This example uses temporary records and never calls a model.").font(.callout).foregroundStyle(.mutedInk)
            }.sheet(item: $opening) { QuestionReply($0) }
        }
    }
}
