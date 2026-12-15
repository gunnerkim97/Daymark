import SwiftUI

struct PocketTaskEditor: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @FocusState private var titleFocused: Bool
    @State private var original: WorkItem?
    @State private var initial: WorkItem
    @State private var item: WorkItem
    @State private var stepDraft = ""
    @State private var tagDraft = ""
    @State private var error: String?
    @State private var deletePresented = false
    @State private var review: String?
    @State private var discardPresented = false

    init(task: WorkItem, isNew: Bool, scheduledFor day: Date? = nil) {
        var draft = task
        if let day { draft.day = Calendar.current.startOfDay(for: day) }
        _original = State(initialValue: isNew ? nil : task)
        _initial = State(initialValue: isNew ? draft : task)
        _item = State(initialValue: draft)
    }

    private var changed: Bool {
        !stepDraft.isEmpty || !tagDraft.isEmpty || initial != item
    }

    private var invalid: Bool {
        item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
            !(1...1440).contains(item.duration) ||
            item.steps.contains { $0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Task title", text: $item.title, axis: .vertical)
                        .font(.title3.weight(.medium)).focused($titleFocused).accessibilityIdentifier("task.title")
                    TextField("Notes", text: $item.notes, axis: .vertical).lineLimit(2...8)
                }
                timing
                organization
                checklist
                tags
                if let original {
                    if !changed {
                        Section {
                            Button(original.isDone ? "Reopen task" : "Mark complete",
                                   systemImage: original.isDone ? "arrow.uturn.backward" : "checkmark.circle") {
                                store.toggle(original)
                                if let current = store.tasks.first(where: { $0.id == original.id }), current.isDone != original.isDone {
                                    dismiss()
                                } else {
                                    error = store.message ?? "The task changed. Reopen it to see the latest version."
                                    store.message = nil
                                }
                            }
                        }
                    }
                    Section {
                        Button("Delete task", role: .destructive) { deletePresented = true }
                            .confirmationDialog("Delete this task?", isPresented: $deletePresented, titleVisibility: .visible) {
                                Button("Delete task", role: .destructive) {
                                    do { try store.deleteTask(original); dismiss() }
                                    catch { self.error = error.localizedDescription }
                                }
                            }
                    }
                }
            }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(original == nil ? "New task" : "Edit task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if changed { discardPresented = true } else { dismiss() } }
                        .confirmationDialog("Discard changes?", isPresented: $discardPresented, titleVisibility: .visible) {
                            Button("Discard changes", role: .destructive) { dismiss() }
                        }
                }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.disabled(invalid) }
            }
            .onAppear { titleFocused = original == nil }
            .alert("Check the schedule", isPresented: .init(get: { review != nil }, set: { if !$0 { review = nil } })) {
                Button("Keep editing", role: .cancel) {}
                Button("Save anyway") { save(reviewed: true) }
            } message: { Text(review ?? "") }
            .alert("Couldn’t update task", isPresented: .init(get: { error != nil }, set: { if !$0 { error = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(error ?? "") }
        }
        .interactiveDismissDisabled(changed)
    }

    private var timing: some View {
        Section("Schedule") {
            date("Plan for a day", label: "Planned day", value: $item.day)
            if let day = item.day {
                Toggle("Start time", isOn: .init(get: { item.minute != nil }, set: { item.minute = $0 ? 540 : nil }))
                if let minute = item.minute {
                    let planner = Planner()
                    DatePicker("Starts", selection: .init(get: {
                        planner.date(on: day, minute: minute) ?? day
                    }, set: { item.minute = planner.minute(of: $0) }), displayedComponents: .hourAndMinute)
                    if planner.date(on: day, minute: minute) == nil {
                        Label("The clock skips this time. Choose another start.", systemImage: "clock.badge.exclamationmark")
                            .font(.footnote).foregroundStyle(.orange)
                    }
                }
            }
            PocketTaskReminderPicker(item: $item)
            HStack {
                TextField("Minutes", value: $item.duration, format: .number)
                    .keyboardType(.numberPad).monospacedDigit().frame(minWidth: 52, maxWidth: 90)
                    .accessibilityLabel("Duration in minutes")
                Stepper("min", value: $item.duration, in: 1...1440, step: 5)
                    .accessibilityValue(ScheduleStyle.duration(item.duration))
            }
            if !(1...1440).contains(item.duration) {
                Text("Enter 1 to 1,440 minutes.").font(.footnote).foregroundStyle(.red)
            }
            date("Set a deadline", label: "Deadline", value: $item.deadline)
            if item.recurrence?.isCustom == true {
                LabeledContent("Repeat", value: "Custom \(item.repetition.rawValue) schedule")
            } else {
                Picker("Repeat", selection: $item.repetition) {
                    ForEach(Repetition.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                }
                .disabled(item.nextID != nil)
            }
        }
        .onChange(of: item.day) { _, day in if day == nil { item.minute = nil } }
    }

    private func date(_ name: String, label: String, value: Binding<Date?>) -> some View {
        let today = Calendar.current.startOfDay(for: store.now)
        return Group {
            Toggle(name, isOn: .init(get: { value.wrappedValue != nil }, set: { value.wrappedValue = $0 ? today : nil }))
            if value.wrappedValue != nil {
                DatePicker(label, selection: .init(get: { value.wrappedValue ?? today },
                          set: { value.wrappedValue = Calendar.current.startOfDay(for: $0) }), displayedComponents: .date)
            }
        }
    }

    private var organization: some View {
        Section("Details") {
            Picker("Project", selection: $item.projectID) {
                Text("None").tag(UUID?.none)
                ForEach(store.projects.filter { !$0.archived || $0.id == item.projectID }) { project in
                    Text(project.name).tag(Optional(project.id))
                }
                if let id = item.projectID, !store.projects.contains(where: { $0.id == id }) {
                    Text("Unavailable project").tag(Optional(id))
                }
            }
            Picker("Priority", selection: $item.priority) {
                ForEach(ScheduleStyle.priorities.indices, id: \.self) { index in Text(ScheduleStyle.priorities[index]).tag(index) }
            }
            if !item.isDone {
                Picker("Progress", selection: $item.progress) {
                    ForEach(TaskProgress.allCases, id: \.self) { value in Text(value.label).tag(value) }
                }
            } else {
                Label("Completed", systemImage: "checkmark.circle.fill").foregroundStyle(.teal)
            }
            if !item.waitsFor.isEmpty {
                ForEach(item.waitsFor, id: \.self) { id in
                    let parent = store.tasks.first { $0.id == id }
                    HStack {
                        Label(parent?.title ?? "Missing prerequisite", systemImage: parent?.isDone == true ? "checkmark.circle" : "hourglass")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Spacer()
                        Button { item.waitsFor.removeAll { $0 == id } } label: { Image(systemName: "minus.circle") }
                            .buttonStyle(.borderless).accessibilityLabel("Remove prerequisite \(parent?.title ?? "")")
                    }
                }
            }
            NavigationLink {
                PrerequisitePicker(item: $item)
            } label: {
                Label("Add prerequisite", systemImage: "plus.circle")
            }
            .disabled(item.waitsFor.count >= TaskDependencies.limit)
        }
    }

    private var checklist: some View {
        Section("Checklist") {
            ForEach($item.steps) { $step in
                HStack {
                    Button { step.isDone.toggle() } label: {
                        Image(systemName: step.isDone ? "checkmark.circle.fill" : "circle").font(.title3)
                    }
                    .buttonStyle(.borderless).accessibilityLabel(step.isDone ? "Reopen step" : "Complete step")
                    TextField("Step", text: $step.title, axis: .vertical).strikethrough(step.isDone)
                }
            }
            .onDelete { item.steps.remove(atOffsets: $0) }
            .onMove { item.steps.move(fromOffsets: $0, toOffset: $1) }
            HStack {
                TextField("Add a step", text: $stepDraft).onSubmit(addStep)
                Button("Add step", systemImage: "plus.circle.fill", action: addStep)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(stepDraft.isEmpty)
            }
        }
    }

    private var tags: some View {
        Section("Tags") {
            if !item.tags.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(item.tags.indices, id: \.self) { index in
                            let name = item.tags[index]
                            Button { item.tags.remove(at: index) } label: {
                                HStack { Text(name); Image(systemName: "xmark") }.font(.subheadline)
                                    .padding(.horizontal, 10).padding(.vertical, 7)
                                    .background(Color.accentColor.opacity(0.10), in: Capsule())
                            }
                            .accessibilityLabel("Remove tag \(name)").buttonStyle(.borderless)
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            HStack {
                TextField("Add tags separated by commas", text: $tagDraft)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().onSubmit(addTags)
                Button("Add tags", systemImage: "plus.circle.fill", action: addTags)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).disabled(tagDraft.isEmpty)
            }
        }
    }

    private func addStep() {
        let text = stepDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty { item.steps.append(Step(title: text)) }
        stepDraft = ""
    }

    private func addTags() {
        for token in tagDraft.split(separator: ",") {
            let name = String(token.trimmingCharacters(in: .whitespacesAndNewlines).drop(while: { $0 == "#" }))
            if !name.isEmpty && !item.tags.contains(where: { $0.localizedCaseInsensitiveCompare(name) == .orderedSame }) {
                item.tags.append(name)
            }
        }
        tagDraft = ""
    }

    private func save(reviewed: Bool = false) {
        guard !invalid else { return }
        let planner = Planner()
        if let day = item.day, let minute = item.minute, planner.date(on: day, minute: minute) == nil {
            error = "Choose a time that exists on this day."
            return
        }
        if !reviewed, let day = item.day, original?.day != item.day || original?.minute != item.minute ||
            original?.duration != item.duration || original?.deadline != item.deadline {
            let combined = store.tasks.filter { $0.id != item.id } + [item]
            let conflict = planner.days(starting: day, count: 2, tasks: combined).contains { date in
                date.blocks.contains { $0.id == item.id && $0.hasConflict }
            }
            var warnings = [String]()
            if conflict { warnings.append("This time overlaps another task.") }
            if planner.isLate(item) { warnings.append("This task is scheduled past its deadline.") }
            if !warnings.isEmpty { review = warnings.joined(separator: " "); return }
        }
        addStep()
        addTags()
        item.title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            try store.saveTask(item, replacing: original)
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

private struct PrerequisitePicker: View {
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dismiss) private var dismiss
    @Binding var item: WorkItem
    @State private var search = ""
    @State private var problem: String?

    var body: some View {
        let graph = TaskDependencies(store.tasks)
        let excluded = graph.downstream(of: item.id).union(item.waitsFor).union([item.id])
        let choices = store.tasks.filter { !excluded.contains($0.id) && (search.isEmpty || $0.title.localizedCaseInsensitiveContains(search)) }
        List(choices) { task in
            Button {
                var draft = item
                draft.waitsFor.append(task.id)
                do {
                    try graph.validate(change: draft)
                    item = draft
                    dismiss()
                } catch { problem = error.localizedDescription }
            } label: {
                Label(task.title, systemImage: task.isDone ? "checkmark.circle" : "circle")
            }.buttonStyle(.plain)
        }
        .overlay {
            if choices.isEmpty {
                ContentUnavailableView("No eligible tasks", systemImage: "checklist",
                                       description: Text("Tasks already linked or waiting on this one are omitted."))
            }
        }
        .navigationTitle("Add prerequisite").searchable(text: $search, prompt: "Task title")
        .alert("Couldn’t add prerequisite", isPresented: .init(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }
}
