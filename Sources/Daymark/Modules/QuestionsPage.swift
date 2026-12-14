import SwiftUI
import DaymarkCore

struct QuestionsPage: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    @State private var editing: ChoiceDraft?
    @State private var replying: QuestionIndex.Group?
    @State private var focus: UUID?
    @State private var guide = false
    @State private var deletingChoice: WorkerChoice?
    @State private var deletingPost: WorkerQuestion?
    @State private var filter = ""
    @FocusState private var searching: Bool
    @State private var fieldVisible = false

    private var shelf: QuestionShelf {
        if case .questions(let target) = model.location.section { return target }
        return .waiting
    }
    private var request: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }
    private func matches(_ text: String) -> Bool { request.isEmpty || text.localizedCaseInsensitiveContains(request) }
    private func includes(_ post: WorkerQuestion) -> Bool {
        matches(post.heading) || matches(post.agent) || matches(post.title) || matches(post.message)
    }

    var body: some View {
        let index = model.questionIndex
        return Group {
            if !model.enabled(.agents) {
                VStack(spacing: 10) {
                    EmptyPanel("Enable Agents", symbol: "bubble.left.and.bubble.right",
                               message: "Questions needs Agents to identify which local workers are waiting.").frame(height: 104)
                    Button("Open Settings") { model.go(.settings) }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            } else {
                VStack(alignment: .leading, spacing: 13) {
                    toolbar
                    ScrollViewReader { proxy in
                        PageScroll {
                            LazyVStack(alignment: .leading, spacing: 14) {
                                if shelf == .waiting && !index.waiting.isEmpty { summary(index) }
                                collection(index)
                            }.padding(.bottom, 9)
                        }
                        .onChange(of: model.location, initial: true) { _, location in
                            guard location.page == .questions else { return }
                            filter = ""
                            if location.section == .questionGuide {
                                model.location = Location(page: .questions)
                                guide = true
                                return
                            }
                            guard let id = location.id else { return }
                            if shelf == .waiting {
                                model.location = Location(page: .questions)
                                if let group = index.waiting.first(where: { $0.posts.contains { $0.id == id } }) {
                                    focus = location.section == .questionFromWorker || group.posts.count == 1 ? id : nil
                                    replying = group
                                } else { model.toast("This question is no longer waiting") }
                            } else {
                                Task { @MainActor in
                                    await Task.yield()
                                    proxy.scrollTo(id, anchor: .center)
                                }
                            }
                        }
                    }
                }
            }
        }
        .sheet(item: $editing) { QuestionChoiceEditor($0) }
        .sheet(item: $replying) { QuestionReply($0, highlight: focus) }
        .sheet(isPresented: $guide) { QuestionGuide() }
        .confirmationDialog("Remove this shared choice?",
                            isPresented: Binding(get: { deletingChoice != nil }, set: { if !$0 { deletingChoice = nil } }),
                            titleVisibility: .visible, presenting: deletingChoice) { choice in
            Button("Remove choice", role: .destructive) {
                _ = model.write { try QuestionService(database: $0).replace(choice, with: nil) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Closed questions keep their original choices. New requests cannot use this ID.") }
        .confirmationDialog("Delete this question and its reply?",
                            isPresented: Binding(get: { deletingPost != nil }, set: { if !$0 { deletingPost = nil } }),
                            titleVisibility: .visible, presenting: deletingPost) { post in
            Button("Delete history", role: .destructive) {
                _ = model.write { try QuestionService(database: $0).remove(post) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("This removes the local receipt. A worker that collected it may have its own copy.") }
    }

    private var toolbar: some View {
        ModuleToolbar {
            Picker("Questions", selection: Binding(get: { shelf }, set: { show($0) })) {
                ForEach(QuestionShelf.allCases, id: \.self) { value in
                    Text(value.rawValue).tag(value)
                }
            }.labelsHidden().pickerStyle(.segmented).frame(maxWidth: 360, alignment: .leading)
            Spacer(minLength: 0)
            if !narrow || fieldVisible || !filter.isEmpty {
                TextField("Find", text: $filter).textFieldStyle(.roundedBorder).focused($searching)
                    .frame(minWidth: 62, maxWidth: 190)
                    .onChange(of: searching) { _, hasFocus in if !hasFocus { fieldVisible = false } }
                    .overlay(alignment: .trailing) {
                        if !filter.isEmpty { IconButton("Clear filter", "xmark.circle.fill") { filter = "" } }
                    }
            }
            if narrow && filter.isEmpty && !fieldVisible {
                IconButton("Find", "magnifyingglass", action: find)
            }
            IconButton("Connect workers", "questionmark.circle") { guide = true }
            if narrow {
                IconButton("New choice", "plus") { newChoice() }
            } else {
                Button("New choice", systemImage: "plus") { newChoice() }.fixedSize()
            }
        }.background {
            Button("Find in Questions", action: find).keyboardShortcut("f").hidden()
            Button("Create a choice") { newChoice() }.keyboardShortcut("n", modifiers: [.command, .option]).hidden()
        }
    }

    private func find() {
        fieldVisible = true
        Task { @MainActor in
            await Task.yield()
            searching = true
        }
    }
    private func newChoice() {
        show(.choices)
        editing = ChoiceDraft()
    }
    private func show(_ next: QuestionShelf) {
        model.location = Location(page: .questions, section: .questions(next))
        filter = ""
    }
    private func summary(_ index: QuestionIndex) -> some View {
        HStack(spacing: 18) {
            Button { show(.waiting) } label: {
                Fact(label: "Open questions", value: "\(index.waiting.count)", symbol: "bubble.left", color: .tide)
            }.buttonStyle(.plain)
            Divider()
            Fact(label: "Waiting workers", value: "\(index.recipients)", symbol: "hourglass", color: .amber)
            Divider()
            Button { show(.outbox) } label: {
                Fact(label: "To collect", value: "\(index.outbox.count)", symbol: "tray.and.arrow.down", color: .brand)
            }.buttonStyle(.plain).help("See uncollected replies")
        }.fixedSize(horizontal: false, vertical: true).panel(padding: 15)
    }
    @ViewBuilder private func collection(_ index: QuestionIndex) -> some View {
        switch shelf {
        case .waiting:
            let values = index.waiting.filter { group in group.posts.contains(where: includes) }
            if values.isEmpty { empty }
            ForEach(values) { group in
                QuestionWaitingCard(group: group) {
                    focus = nil
                    replying = group
                }
            }
        case .choices:
            let values = model.items(WorkerChoice.self).filter { matches($0.title) || matches($0.context) }
            if values.isEmpty { empty }
            ForEach(values) { choice in
                QuestionChoiceCard(choice: choice, selected: model.selection == choice.id,
                                   edit: { editing = ChoiceDraft(existing: choice) }, remove: { deletingChoice = choice })
                    .id(choice.id)
            }
        case .outbox, .history:
            let values = (shelf == .outbox ? index.outbox : index.history).filter { includes($0.post) }
            if values.isEmpty { empty }
            ForEach(values) { row in
                QuestionDeliveryCard(row: row, selected: model.selection == row.id) { deletingPost = row.post }
                    .id(row.id)
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            if !request.isEmpty {
                EmptyPanel("No results", symbol: "magnifyingglass", message: "Try a worker name or a different question.")
                    .frame(height: 100)
                Button("Clear filter") { filter = "" }
            } else {
                switch shelf {
                case .waiting:
                    EmptyPanel("No workers waiting", symbol: ModuleID.questions.symbol,
                               message: "Local workers can ask for one detail or share a choice. You decide who gets each reply.")
                        .frame(height: 116)
                    Button("Try an example", systemImage: "play.circle") { guide = true }.buttonStyle(.borderedProminent)
                case .outbox:
                    EmptyPanel("No replies to collect", symbol: "tray",
                               message: "Replies stay here until the worker collects them or moves on.").frame(height: 104)
                    Button("View history") { show(.history) }
                case .history:
                    EmptyPanel("No past questions", symbol: "clock",
                               message: "Collected replies and requests that closed before delivery will appear here.").frame(height: 115)
                case .choices:
                    EmptyPanel("Ask about the same decision", symbol: "list.bullet",
                               message: "Give workers a shared question and two to eight possible answers. Scope it to a project if needed.")
                        .frame(height: 128)
                    Button("Create a choice", systemImage: "plus") { newChoice() }.buttonStyle(.borderedProminent)
                }
            }
        }.padding(.vertical, 40).frame(maxWidth: .infinity).panel()
    }
}
