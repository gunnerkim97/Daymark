import DaymarkCore
import SwiftUI

struct PlanBEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: PlanB?
    @State private var draft: PlanB
    @State private var section: Section
    @State private var expanded: UUID?
    @State private var picking: UUID?
    @State private var query = ""
    @State private var issue: String?
    @State private var working = false
    @FocusState private var naming: Bool

    private enum Section: String, CaseIterable {
        case event = "Event", tasks = "Tasks", busy = "Busy periods"
    }

    init(original: PlanB?, draft: PlanB, selected: UUID? = nil) {
        self.original = original
        _draft = State(initialValue: draft)
        _expanded = State(initialValue: selected)
        _section = State(initialValue: selected == nil ? .event : .tasks)
    }

    private struct Key: Equatable {
        let day: Date
        let records: Int
        let zone: TimeZone
    }

    var body: some View {
        ErrandSheet(title: original == nil ? "New comparison" : "Edit comparison", error: issue, working: working) {
            VStack(alignment: .leading, spacing: 0) {
                Picker("Details", selection: $section) {
                    ForEach(Section.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }.labelsHidden().pickerStyle(.segmented).padding(.horizontal, 18).padding(.top, 12)
                switch section {
                case .event: pages { event }
                case .tasks: tasks
                case .busy: pages { busy }
                }
            }
        } actions: {
            if picking != nil {
                Button("Back to tasks") { picking = nil }
            } else if section == .event && draft.jobs.contains(where: { $0.taskID == nil && $0.title.isEmpty }) {
                Button("Choose tasks") { section = .tasks }
                    .buttonStyle(PlanBPrimary()).keyboardShortcut(.defaultAction)
            } else {
                Button("Save comparison", action: save)
                    .buttonStyle(PlanBPrimary()).keyboardShortcut(.defaultAction)
            }
        }
        .onChange(of: section) { picking = nil; issue = nil }
        .onAppear { naming = draft.title.isEmpty }
    }

    private func pages<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12, content: content).padding(16)
        }
    }

    private var event: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    TextField("Event name", text: $draft.title, prompt: Text("Call, pickup, delivery…"))
                        .textFieldStyle(.roundedBorder).focused($naming)
                    DatePicker("Date", selection: $draft.day, displayedComponents: .date)
                        .labelsHidden().datePickerStyle(.field).fixedSize().accessibilityLabel("Comparison date")
                }
                Divider()
                HStack {
                    Text("Planning window")
                    Spacer()
                    ErrandClockField("First start", $draft.start)
                    Text("to").foregroundStyle(.mutedInk)
                    ErrandClockField("Finish by", $draft.end, end: true)
                }
                HStack {
                    Text("I’ll know by")
                    Spacer()
                    ErrandClockField("Decision time", $draft.decision)
                }
            }.panel(padding: 13)
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text("Possible start times").font(.headline)
                    Spacer()
                    Text("Length").foregroundStyle(.mutedInk)
                    ErrandMinutes("Event duration", $draft.eventDuration, 1...1440)
                }
                HStack(spacing: 9) {
                    ForEach(draft.alternatives.indices, id: \.self) { index in
                        ErrandClockField("Possible start \(index + 1)", Binding(get: {
                            draft.alternatives.indices.contains(index) ? draft.alternatives[index] : 0
                        }, set: { time in
                            if draft.alternatives.indices.contains(index) { draft.alternatives[index] = time }
                        }))
                    }
                    Spacer(minLength: 0)
                    if draft.alternatives.count == 2 {
                        Button("Add third", systemImage: "plus") {
                            draft.alternatives.append(min(1439, (draft.alternatives.max() ?? 0) + max(15, draft.eventDuration)))
                        }
                    } else {
                        IconButton("Remove third time", "minus.circle") { draft.alternatives.removeLast() }
                    }
                }
                Text("Only one time will happen. Keep every alternative inside the window and at or after the decision.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }.panel(padding: 13)
            Label("Saving keeps the event and alternatives in Plan B. Reserve tasks separately after comparing.",
                  systemImage: "lock").font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tasks: some View {
        let key = Key(day: draft.day, records: model.revision, zone: .current)
        let url = model.db.url
        return WidgetProjection(key: key, compute: { () -> Result<[WorkItem], DaymarkError> in
            do { return .success(try PlanBService(database: Database(url: url)).candidates(on: key.day)) }
            catch { return .failure(.init(error.localizedDescription)) }
        }) { result in
            switch result {
            case let .failure(error): Text(error.message).padding(18)
            case let .success(rows):
                if let picking { candidates(rows, for: picking) }
                else {
                    ScrollViewReader { proxy in
                        pages { taskList(rows) }
                            .onChange(of: expanded, initial: true) { _, id in
                                if let id { proxy.scrollTo(id, anchor: .center) }
                            }
                            .onChange(of: draft.jobs.count) { old, count in
                                if count > old, let row = draft.jobs.last { proxy.scrollTo(row.id, anchor: .center) }
                            }
                    }
                }
            }
        }
    }

    @ViewBuilder private func taskList(_ rows: [WorkItem]) -> some View {
        Text("Choose up to six tasks. Each needs one continuous opening. Finish times and excluded starts apply here only.")
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        ForEach($draft.jobs) { $job in
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let id = job.taskID {
                        let task = rows.first { $0.id == id }
                        Image(systemName: "link").foregroundStyle(.planBInk)
                        Text(task?.title ?? "Task unavailable").fontWeight(.medium).lineLimit(1)
                            .foregroundStyle(task == nil ? Color.amber : .ink)
                            .frame(maxWidth: .infinity, alignment: .leading).help(task?.title ?? "Choose another task")
                        IconButton("Unlink and start a private draft", "xmark.circle") {
                            job.taskID = nil
                            job.title = ""
                        }
                    } else {
                        TextField("Private draft title", text: $job.title).textFieldStyle(.roundedBorder)
                    }
                    Button(job.taskID == nil ? "Choose task" : "Replace") {
                        query = ""
                        picking = job.id
                    }
                    IconButton("Remove task", "minus.circle") {
                        let id = job.id
                        draft.jobs.removeAll { $0.id == id }
                    }.disabled(draft.jobs.count == 1)
                }
                HStack(spacing: 8) {
                    Text("Length").foregroundStyle(.mutedInk)
                    if job.taskID == nil {
                        ErrandMinutes("Task duration", $job.minutes, 1...1440)
                    } else {
                        Text("\(job.minutes) min").monospacedDigit()
                    }
                    Spacer(minLength: 0)
                    Text("Finish by").foregroundStyle(.mutedInk)
                    ErrandClockField("Latest finish", $job.finishBy, end: true)
                }
                Button {
                    expanded = expanded == job.id ? nil : job.id
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: expanded == job.id ? "chevron.down" : "chevron.right").font(.caption)
                        Text("Exclude starts")
                        if !job.excluded.isEmpty {
                            Text(job.excluded.count.formatted()).monospacedDigit().fontWeight(.semibold)
                        }
                    }.foregroundStyle(.planBInk).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Remove or restore individual quarter-hour starts")
                if expanded == job.id {
                    starts($job)
                }
            }.panel(padding: 13).id(job.id)
        }
        if draft.jobs.count < 6 {
            Button("Add task", systemImage: "plus") {
                draft.jobs.append(.init("", finishBy: draft.end))
            }
        }
    }

    private func starts(_ job: Binding<PlanB.Job>) -> some View {
        let lower = (draft.start + 14) / 15 * 15
        let upper = min(draft.end, job.wrappedValue.finishBy) - max(1, job.wrappedValue.minutes)
        let excluded = job.wrappedValue.excluded
        let times = excluded.union(stride(from: lower, through: upper, by: 15)).sorted()
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(times.isEmpty ? "No start fits these limits." : "Choose starts to skip. Select again to restore.")
                    .font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                if !excluded.isEmpty { Button("Restore all") { job.wrappedValue.excluded = [] } }
            }
            LazyVGrid(columns: [.init(.adaptive(minimum: 70), spacing: 6)], spacing: 6) {
                ForEach(times, id: \.self) { time in
                    let skip = excluded.contains(time)
                    Button {
                        if skip { job.wrappedValue.excluded.remove(time) }
                        else { job.wrappedValue.excluded.insert(time) }
                    } label: {
                        HStack(spacing: 3) {
                            Image(systemName: skip ? "minus.circle.fill" : "circle").font(.caption)
                            Text(Display.time(time)).font(.callout).monospacedDigit()
                        }.frame(maxWidth: .infinity).frame(height: 26)
                            .foregroundStyle(skip ? Color.amber : .ink)
                            .background(skip ? Color.amber.opacity(0.12) : .wash, in: RoundedRectangle(cornerRadius: 6))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(Display.time(time)).accessibilityValue(skip ? "Excluded" : "Allowed")
                        .help(skip ? "Restore this start" : "Exclude this start")
                }
            }
        }
    }

    private func candidates(_ rows: [WorkItem], for job: UUID) -> some View {
        let linked = Set(draft.jobs.filter { $0.id != job }.compactMap(\.taskID))
        let choices = rows.filter { !linked.contains($0.id) && (query.isEmpty || $0.title.localizedCaseInsensitiveContains(query)) }
        return VStack(alignment: .leading, spacing: 10) {
            TextField("Find an untimed task", text: $query).textFieldStyle(.roundedBorder)
            Text("Open tasks for this day and undated tasks. Private, held, repeating and active Focus tasks stay out.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if choices.isEmpty {
                EmptyPanel("No matching tasks", symbol: "magnifyingglass",
                           message: "Go back to enter a private draft or change the day.")
            } else {
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(choices) { item in
                            Button {
                                guard let index = draft.jobs.firstIndex(where: { $0.id == job }) else { return }
                                draft.jobs[index].taskID = item.id
                                draft.jobs[index].title = ""
                                draft.jobs[index].minutes = item.duration
                                picking = nil
                            } label: {
                                HStack {
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                    Text("\(item.duration) min").monospacedDigit().frame(width: 75, alignment: .trailing)
                                }.frame(height: 36).contentShape(Rectangle())
                            }.buttonStyle(.plain).help(item.title)
                            Divider()
                        }
                    }
                }
            }
        }.padding(16)
    }

    @ViewBuilder private var busy: some View {
        HStack {
            Text("Buffer around tasks").fontWeight(.medium)
            Spacer()
            ErrandMinutes("Buffer", $draft.gap, 0...60)
        }.panel(padding: 13)
        VStack(alignment: .leading, spacing: 10) {
            Text("Additional busy periods").font(.headline)
            Text("Planner blocks, work hours, breaks and selected Calendar busy times already count. Add other commitments here.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            ForEach($draft.busy) { $block in
                Divider()
                HStack {
                    Text("Busy")
                    Spacer()
                    ErrandClockField("Busy from", $block.start)
                    Text("to").foregroundStyle(.mutedInk)
                    ErrandClockField("Busy until", $block.end, end: true)
                    IconButton("Remove busy period", "minus.circle") {
                        let id = block.id
                        draft.busy.removeAll { $0.id == id }
                    }
                }
            }
            if draft.busy.count < 12 {
                Button("Add busy period", systemImage: "plus") {
                    let start = min(draft.busy.last?.end ?? draft.start, 1425)
                    draft.busy.append(.init(start, min(1440, start + 30)))
                }
            }
        }.panel(padding: 13)
    }

    private func save() {
        guard !working else { return }
        let value = draft, before = original, url = model.db.url
        working = true
        Task { @MainActor in
            do {
                let saved = try await Task.detached(priority: .userInitiated) {
                    try PlanBService(database: Database(url: url)).save(value, replacing: before)
                }.value
                model.reload()
                dismiss()
                model.go(.planB, id: saved.id)
            } catch {
                model.reload()
                issue = error.localizedDescription
                working = false
            }
        }
    }
}
