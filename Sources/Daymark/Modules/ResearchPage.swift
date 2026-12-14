import SwiftUI
import DaymarkCore

private struct QuestionSeed: Identifiable {
    let id = UUID()
    var original: ResearchQuestion?
    var task: WorkItem?
    var note: Note?
}

struct ResearchPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var seed: QuestionSeed?
    @State private var startTitle = ""
    @State private var query = ""
    @State private var showQuestion = false
    @State private var deleting: ResearchQuestion?

    var body: some View {
        let questions = model.items(ResearchQuestion.self)
        let notes = Dictionary(uniqueKeysWithValues: model.items(Note.self).map { ($0.id, $0) })
        let matches = query.isEmpty ? questions : questions.filter { question in
            question.title.localizedStandardContains(query) ||
                question.sourceIDs.contains { notes[$0]?.title.localizedStandardContains(query) == true }
        }
        let selected = matches.first { $0.id == model.selection } ?? matches.first
        GeometryReader { proxy in
            let compact = proxy.size.width < 710
            let detail = compact && showQuestion && selected != nil
            VStack(alignment: .leading, spacing: 14) {
                if !questions.isEmpty { ModuleToolbar {
                    if detail {
                        Button("Questions", systemImage: "chevron.left") { showQuestion = false }
                            .buttonStyle(.plain).foregroundStyle(.brand)
                    } else if !questions.isEmpty {
                        TextField("Find questions or sources", text: $query)
                            .textFieldStyle(.roundedBorder).frame(maxWidth: 285)
                    }
                    Spacer()
                    Button("New question", systemImage: "plus") { seed = QuestionSeed() }
                        .buttonStyle(.borderedProminent)
                } }
                if questions.isEmpty {
                    landing
                } else if let selected {
                    HStack(spacing: 14) {
                        if !detail {
                            questionList(matches, notes: notes, selected: selected.id, compact: compact)
                                .frame(width: compact ? nil : min(286, max(212, proxy.size.width * 0.3)))
                        }
                        if detail || !compact {
                            ResearchDesk(question: selected, notes: notes,
                                         edit: { seed = QuestionSeed(original: selected) },
                                         delete: { deleting = selected })
                                .id(selected.id)
                        }
                    }
                } else {
                    VStack(spacing: 14) {
                        EmptyPanel("No matching questions", symbol: "magnifyingglass",
                                   message: "Try a different title or clear your search.")
                            .fixedSize(horizontal: false, vertical: true)
                        Button("Clear search") { query = "" }
                    }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
                }
            }
        }
        .sheet(item: $seed) { seed in
            ResearchQuestionEditor(original: seed.original, task: seed.task, note: seed.note) { id in
                query = ""
                model.go(.research, id: id)
                showQuestion = true
            }
        }
        .onChange(of: model.selection, initial: true) { _, id in
            guard let id else { showQuestion = false; return }
            if questions.contains(where: { $0.id == id }) { showQuestion = true }
            else if model.enabled(.tasks), let task = model.item(WorkItem.self, id: id) {
                seed = QuestionSeed(task: task)
            } else if model.enabled(.library), let note = model.item(Note.self, id: id) {
                seed = QuestionSeed(note: note)
            }
        }
        .confirmationDialog("Delete this question and its highlights?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { question in
            Button("Delete question", role: .destructive) {
                if model.write({ try ResearchService(database: $0).delete(question) }) {
                    model.go(.research)
                    model.toast("Question deleted") { [weak model] in model?.save(question) }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("All source and answer notes will stay in your Library.") }
    }

    private var landing: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label("What would you like to find out?", systemImage: "text.magnifyingglass")
                    .font(.system(size: 20, weight: .semibold)).tracking(-0.3)
                Text("Gather notes, articles or PDF passages around one question. Highlight the evidence and save an answer with references.")
                    .foregroundStyle(.mutedInk).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 12) {
                    TextField("Type a question", text: $startTitle)
                        .textFieldStyle(.plain).font(.system(size: 15))
                        .onSubmit(createQuestion)
                    Button("Create", action: createQuestion)
                        .buttonStyle(.borderedProminent)
                        .disabled(startTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }.padding(10).background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.line))
                HStack(spacing: 14) {
                    Label("Web articles", systemImage: "globe")
                    Label("PDFs", systemImage: "doc.text")
                    Label("Crossref", systemImage: "books.vertical")
                    Label("Notes", systemImage: "square.and.pencil")
                }.font(.system(size: 12)).foregroundStyle(.mutedInk)
                if model.enabled(.tasks) && model.tasks.contains(where: { !$0.isDone }) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Or start from a task").font(.system(size: 14, weight: .semibold))
                        ForEach(model.tasks.filter { !$0.isDone }.prefix(3)) { item in
                            Button { seed = QuestionSeed(task: item) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: "checklist").foregroundStyle(.mutedInk)
                                    Text(item.title).lineLimit(1)
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }.frame(minHeight: 28).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }.padding(.top, 7)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 24)
        }
    }

    private func createQuestion() {
        guard !startTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        do {
            let id = try ResearchService(database: model.db).saveQuestion(title: startTitle, taskID: nil)
            startTitle = ""
            model.reload()
            model.go(.research, id: id)
            showQuestion = true
        } catch { model.report(error) }
    }

    private func questionList(_ questions: [ResearchQuestion], notes: [UUID: Note], selected: UUID, compact: Bool) -> some View {
        ScrollView {
            LazyVStack(spacing: 4) {
                ForEach(questions) { question in
                    let active = !compact && selected == question.id
                    Button {
                        model.go(.research, id: question.id)
                        showQuestion = true
                    } label: {
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .firstTextBaseline) {
                                Text(question.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                                    .multilineTextAlignment(.leading)
                                if compact {
                                    Spacer(minLength: 4)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }
                            }
                            HStack(spacing: 6) {
                                if let id = question.synthesisID, notes[id] != nil {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.good)
                                        .accessibilityLabel("Answer saved")
                                }
                                Text(question.sourceIDs.isEmpty ? "No sources" :
                                     "\(question.reviewedCount(in: notes)) of \(question.sourceIDs.count) read")
                                Spacer()
                                Text(question.updatedAt, format: .dateTime.month(.abbreviated).day())
                            }.font(.system(size: 12)).foregroundStyle(.mutedInk)
                        }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .background(active ? Color.brand.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 11))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
                        .contextMenu {
                            PinToBoard(item: BoardItem(.research, question.id))
                            CopyRecordLink(.question, question.id)
                            OpenWorkspaceMap(.question, question.id)
                            Button("Edit question…") { seed = QuestionSeed(original: question) }
                            Button("Delete question…", role: .destructive) { deleting = question }
                        }
                }
            }.padding(7)
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 0)
    }
}

struct ResearchQuestionEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let original: ResearchQuestion?
    let note: Note?
    let saved: (UUID) -> Void
    @State private var title: String
    @State private var taskID: UUID?
    @State private var problem: String?
    @FocusState private var focus: Bool

    init(original: ResearchQuestion?, task: WorkItem?, note: Note?, saved: @escaping (UUID) -> Void) {
        self.original = original
        self.note = note
        self.saved = saved
        _taskID = State(initialValue: original?.taskID ?? task?.id)
        _title = State(initialValue: original?.title ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            Text(original == nil ? "New question" : "Edit question").font(.title2.bold())
            TextField("What would you like to find out?", text: $title, axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 17, weight: .medium))
                .lineLimit(2...4).focused($focus)
            Divider()
            if model.enabled(.tasks) {
                Picker("Related task", selection: $taskID) {
                    Text("None").tag(UUID?.none)
                    ForEach(model.tasks.sorted(by: WorkItem.plannedOrder)) { task in
                        Text(task.title).lineLimit(1).tag(Optional(task.id))
                    }
                }
            }
            if let note { Label(note.title, systemImage: "doc.text").lineLimit(2) }
            if let problem { Text(problem).foregroundStyle(.coral) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(original == nil ? "Create" : "Save") {
                    do {
                        let id = try ResearchService(database: model.db).saveQuestion(title: title, taskID: taskID,
                                                                                     sourceID: note?.id, replacing: original)
                        model.reload()
                        dismiss()
                        saved(id)
                    } catch { problem = error.localizedDescription }
                }.keyboardShortcut(.defaultAction).disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(24).frame(width: 494)
            .onAppear {
                if let id = taskID, model.item(WorkItem.self, id: id) == nil { taskID = nil }
                focus = true
            }
    }
}

struct ResearchWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var adding = false
    private struct Reading: Identifiable {
        let questionID: UUID
        let source: Note
        var id: UUID { source.id }
    }
    @State private var reading: Reading?

    var body: some View {
        let recent = Array(model.items(ResearchQuestion.self).prefix(3))
        let notes = Dictionary(uniqueKeysWithValues: model.items(Note.self).map { ($0.id, $0) })
        VStack(alignment: .leading, spacing: 0) {
            if recent.isEmpty {
                EmptyPanel("Follow a question", symbol: "text.magnifyingglass",
                           message: "Collect sources and keep the quotes that helped you decide.")
            } else {
                ForEach(recent) { question in
                    let total = question.sourceIDs.count
                    let reviewed = question.reviewedCount(in: notes)
                    let answered = question.synthesisID.flatMap { notes[$0] } != nil
                    Button { model.go(.research, id: question.id) } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                Circle().stroke(.wash, lineWidth: 3)
                                if total > 0 {
                                    Circle().trim(from: 0, to: CGFloat(reviewed) / CGFloat(total))
                                        .stroke(handledColor(answered), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                                        .rotationEffect(.degrees(-90))
                                }
                                if answered {
                                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.good)
                                }
                            }.frame(width: 24, height: 24).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(question.title).font(.system(size: 13, weight: .medium)).lineLimit(2).multilineTextAlignment(.leading)
                                HStack(spacing: 7) {
                                    Text(total == 0 ? "No sources" : "\(reviewed) of \(total) read")
                                        .font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                                    if answered { InfoTag("Saved", symbol: "checkmark", color: .good, dense: true) }
                                }
                            }
                            Spacer(minLength: 0)
                        }.frame(height: 57).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(question.title)
                }
                if recent.count == 1, let question = recent.first {
                    let unread = question.sourceIDs.filter { !question.reviewedIDs.contains($0) }.compactMap { notes[$0] }
                    if !unread.isEmpty {
                        Divider().padding(.vertical, 7)
                        Text("Still to read").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk).padding(.bottom, 4)
                        ForEach(unread.prefix(2)) { note in
                            Button { reading = Reading(questionID: question.id, source: note) } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: "doc.text").foregroundStyle(.tide)
                                    Text(note.title).lineLimit(1)
                                    Spacer(minLength: 0)
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }.frame(height: 27).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            Button("New question", systemImage: "plus") { adding = true }
                .buttonStyle(.plain).font(.system(size: 12, weight: .medium)).foregroundStyle(.brand)
                .frame(height: 24)
        }
        .sheet(item: $reading) { request in
            ResearchReader(questionID: request.questionID, source: request.source, isSource: true)
        }
        .sheet(isPresented: $adding) {
            ResearchQuestionEditor(original: nil, task: nil, note: nil) { model.go(.research, id: $0) }
        }
    }
    private func handledColor(_ answered: Bool) -> Color { answered ? .good : .amber }
}
