import SwiftUI
import DaymarkCore

/// Each exercise uses local, disposable values and has no access to a database
/// or a transport. Opening live work is handled by FieldGuideTopic.
struct GuideBoard: View {
    @State private var stage = TaskProgress.doing

    private var suggested: Bool {
        let day = Calendar.current.startOfDay(for: Date())
        var task = WorkItem(title: "Edit cover")
        task.day = day
        task.progress = stage
        let request = PlannerRequest(day: day, now: day, start: 540, end: 660)
        return !Planner().preview(tasks: [task], request: request).changes.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Picker("Example stage", selection: $stage) {
                ForEach(TaskProgress.allCases, id: \.self) { step in Text(step.label).tag(step) }
            }.pickerStyle(.segmented).labelsHidden()
            HStack(spacing: 7) {
                Label("Edit cover", systemImage: stage.symbol).fontWeight(.medium)
                Spacer()
                InfoTag(stage.label, color: stage.tint, dense: true)
                InfoTag("Today", symbol: "calendar", dense: true)
            }.padding(.horizontal, 10).frame(height: 35)
                .background(.canvas, in: RoundedRectangle(cornerRadius: 8))
            Text(suggested ? "An automatic plan can schedule this task." : "On hold keeps the day and skips automatic plans.")
                .font(.callout).foregroundStyle(.mutedInk)
        }
    }
}

struct GuideMeetings: View {
    @State private var selection = 1
    private let examples = ["Read the proof together.", "Which image should open the book?", "Who will request the print sample?"]
    private let labels = ["Reading", "Question", "Actions"]
    private let minutes = [5, 20, 5]

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GuideCaption("Explore a 30-minute agenda", "person.2")
                Spacer()
                InfoTag("\(minutes[selection]) min", symbol: "timer", color: .iris, dense: true)
            }
            Picker("Example agenda section", selection: $selection) {
                ForEach(labels.indices, id: \.self) { index in Text(labels[index]).tag(index) }
            }.pickerStyle(.segmented).labelsHidden()
            Text(examples[selection]).fontWeight(.medium).lineLimit(2)
        }
    }
}

struct GuidePlaybooks: View {
    @State private var minutes = 25

    private var prompt: String {
        let template = try? PromptTemplate("Plan {{Minutes:number}} minutes for proofreading.")
        return (try? template?.fill(["Minutes": String(minutes)])) ?? ""
    }

    var body: some View {
        let line = prompt
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                GuideCaption("Minutes", "timer")
                Spacer()
                Picker("Example minutes", selection: $minutes) {
                    ForEach([15, 25, 45, 60], id: \.self) { n in Text("\(n)").tag(n) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 194)
            }
            HStack(spacing: 6) {
                InfoTag("Planner", symbol: "checklist", color: .iris, dense: true)
                InfoTag("Draft", symbol: "pencil", color: .tide, dense: true)
            }
            Text(guideHighlight(line, ranges: line.ranges(of: String(minutes))))
                .font(.system(size: 14, weight: .medium))
        }
    }
}

struct GuideCompare: View {
    @State private var query = "ferry"
    private static let answers: [AnswerComparison.Answer] = {
        let request = AgentRequest(prompt: "How should we open?", taskID: UUID())
        let responses = ["Open with the first ferry.", "Save the ferry for the last page."]
        let runs = responses.map { text in
            var run = AgentRun(title: "Opening", agent: "Example", provider: .external, request: request)
            run.status = .completed
            run.output = text
            return run
        }
        return (try? AnswerComparison.compare(runs).answers) ?? []
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                GuideCaption("Find a word", "magnifyingglass")
                Spacer()
                TextField("Try ferry or page", text: $query).textFieldStyle(.roundedBorder).frame(width: 172)
                    .accessibilityLabel("Search example answers")
            }
            ForEach(Self.answers) { answer in
                HStack(spacing: 9) {
                    InfoTag(answer.reference.label, color: answer.reference.label == "A" ? .tide : .iris)
                    Text(guideHighlight(answer.text, ranges: answer.matches(query)))
                }.accessibilityElement(children: .combine)
            }
        }
    }
}

private func guideHighlight(_ text: String, ranges: [Range<String.Index>]) -> AttributedString {
    var line = AttributedString(text)
    for range in ranges {
        guard let span = Range(range, in: line) else { continue }
        line[span].backgroundColor = Color.amber.opacity(0.2)
        line[span].font = .system(size: 13.5, weight: .semibold)
    }
    return line
}

struct GuideReading: View {
    @State private var read = false
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            GuideCaption("How paper changes a photograph", "doc.text")
            HStack(spacing: 7) {
                InfoTag(read ? "Read" : "Unread", symbol: read ? "checkmark" : nil, color: read ? .mutedInk : .brand)
                if saved { InfoTag("In Library", symbol: "bookmark.fill", color: .good) }
            }
            HStack {
                Button(read ? "Mark unread" : "Mark read") { read.toggle() }
                Button("Save to Library") { saved = true }.disabled(saved)
                Spacer()
                Button("Reset") { read = false; saved = false }.buttonStyle(.plain)
                    .foregroundStyle(.brand).disabled(!read && !saved)
            }
        }
    }
}
