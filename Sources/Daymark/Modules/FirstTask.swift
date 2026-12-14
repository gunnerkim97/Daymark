import SwiftUI
import DaymarkCore

/// The Today card is a quick entry point. One ordinary title saves in
/// place. Any interpretation of the user's words is reviewed first.
struct FirstTask: View {
    @EnvironmentObject private var model: Workspace
    @State private var title: String
    @FocusState private var focused: Bool

    init(initial: String = "") {
        _title = State(initialValue: initial)
    }

    private var draft: TodayDraft { TodayDraft(text: title, now: model.now, projects: model.projects) }

    var body: some View {
        let suggestion = draft
        GeometryReader { proxy in
            let wide = proxy.size.width >= 460
            HStack(spacing: wide ? 24 : 0) {
                VStack(alignment: .leading, spacing: 13) {
                    Text(model.tasks.isEmpty ? "Start with one thing" : "A clear day")
                        .font(.system(size: wide ? 22 : 18, weight: .semibold)).tracking(-0.45)
                        .lineLimit(1)
                    entry(suggestion)
                    if suggestion.review {
                        TodayCaptureTags(draft: suggestion, now: model.now)
                    }
                    controls(suggestion, wide: wide)
                    if !wide, suggestion.empty, model.tasks.isEmpty, model.items(ExamplePack.self).isEmpty {
                        Button("Try examples") { model.modal = .examples }
                            .font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                            .buttonStyle(.plain)
                    }
                }.frame(maxWidth: 460, alignment: .leading)
                if wide {
                    Spacer(minLength: 0)
                    Button {
                        if suggestion.review { submit(draft) }
                        else if model.enabled(.planner) { model.go(.planner, date: model.now) }
                        else { model.newTask(day: model.now) }
                    } label: {
                        CalendarArtwork(date: suggestion.previewDay ?? model.now)
                    }.buttonStyle(.plain)
                        .accessibilityLabel(suggestion.review ? suggestion.action : model.enabled(.planner) ? "Open today in Planner" : "Add for today")
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private func entry(_ suggestion: TodayDraft) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "circle").font(.system(size: 16)).foregroundStyle(.mutedInk)
            TextField("What’s on your mind?", text: $title, axis: .vertical)
                .lineLimit(1...2).textFieldStyle(.plain).focused($focused)
                .accessibilityLabel("Task title or list")
                .onSubmit { submit(draft) }
            if !suggestion.empty {
                Button { submit(draft) } label: {
                    Image(systemName: suggestion.review ? "arrow.right.circle.fill" : "arrow.up.circle.fill")
                        .font(.title3).foregroundStyle(.brand)
                }.buttonStyle(.plain).accessibilityLabel(suggestion.action).help(suggestion.action)
            }
        }.padding(.horizontal, 12).frame(height: 44)
            .background(.canvas, in: RoundedRectangle(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(focused ? Color.brand : .line))
    }

    private func controls(_ suggestion: TodayDraft, wide: Bool) -> some View {
        HStack(spacing: 14) {
            Button { submit(draft) } label: {
                Label(suggestion.action, systemImage: suggestion.review ? "arrow.right" : "plus")
            }.foregroundStyle(.brand)
            if suggestion.review {
                if !suggestion.list {
                    Button("Keep as title") { saveLiteral() }
                        .help("Keep every word and add it as a task for today")
                }
            } else {
                Button("Add a list…") { list() }
                    .help("Review a pasted list or checklist")
            }
            if wide, suggestion.empty, model.tasks.isEmpty, model.items(ExamplePack.self).isEmpty {
                Button("Try examples") { model.modal = .examples }
            }
        }.font(.system(size: 12, weight: .medium)).lineLimit(1)
            .buttonStyle(.plain).foregroundStyle(.mutedInk)

    }

    private func list() {
        guard model.enabled(.tasks) else { return }
        model.modal = .batch(nil, title)
        title = ""
    }

    private func submit(_ suggestion: TodayDraft) {
        guard model.enabled(.tasks) else { return }
        if suggestion.empty { model.newTask(day: model.now) }
        else if suggestion.list { list() }
        else if suggestion.review {
            model.modal = .todayCapture(title)
            title = ""
        } else { saveLiteral() }
    }

    private func saveLiteral() {
        let text = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard model.enabled(.tasks), !text.isEmpty else { return }
        var capture = TaskCapture("")
        capture.task.title = text
        capture.task.day = Calendar.current.startOfDay(for: Date())
        do {
            let receipt = try capture.save(in: model.db)
            title = ""
            model.reload()
            model.toast("Added to today") { [weak model] in
                model?.write { try Triage(database: $0).undo(receipt) }
            }
        } catch { model.report(error) }
    }
}

struct TodayDraft {
    let capture: TaskCapture
    let list: Bool
    let empty: Bool
    let lines: Int
    let problem: String?

    init(text: String, now: Date, projects: [Project]) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        empty = trimmed.isEmpty
        list = trimmed.contains(where: \.isNewline)
        lines = list ? trimmed.split(whereSeparator: \.isNewline).count : 0
        var task = TaskCapture(list ? "" : trimmed, now: now)
        if task.projectName != nil { task.assignProject(from: projects, fallback: nil) }
        problem = task.problem()
        capture = task
    }

    var review: Bool { list || capture.parsed || problem != nil }
    var previewDay: Date? { list || problem != nil ? nil : capture.task.day }
    var action: String { list ? "Review list…" : review ? "Review task…" : "Add for today" }
}

private struct TodayCaptureTags: View {
    let draft: TodayDraft
    let now: Date

    var body: some View {
        Group {
            if draft.list {
                InfoTag("\(draft.lines) lines", symbol: "checklist", color: .tide, dense: true)
            } else if let issue = draft.problem {
                Label("Check shortcuts", systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.amber).font(.callout).help(issue)
            } else {
                let item = draft.capture.task
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        schedule(item)
                        InfoTag(Display.minutes(item.duration), symbol: "timer", color: .mutedInk, dense: true)
                        if let name = draft.capture.projectName {
                            InfoTag(name, symbol: item.projectID == nil ? "folder.badge.plus" : "folder", color: .iris, dense: true)
                        }
                        if let tag = item.tags.first { InfoTag(tag, symbol: "number", color: .tide, dense: true) }
                    }.fixedSize()
                    HStack(spacing: 6) {
                        schedule(item)
                        InfoTag(Display.minutes(item.duration), symbol: "timer", color: .mutedInk, dense: true)
                    }.fixedSize()
                    HStack(spacing: 6) { schedule(item) }
                }
            }
        }.frame(height: 21, alignment: .leading)
    }

    @ViewBuilder private func schedule(_ item: WorkItem) -> some View {
        if let date = item.deadline, item.day == nil {
            InfoTag("Due " + label(date), symbol: "flag", color: .coral, dense: true)
        } else {
            InfoTag(item.day.map(label) ?? "Today", symbol: "calendar", dense: true)
        }
        if let minute = item.minute {
            InfoTag(Display.time(minute), symbol: "clock", color: .tide, dense: true)
        }
    }

    private func label(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let next = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: next) { return "Tomorrow" }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
}
