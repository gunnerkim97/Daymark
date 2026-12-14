import SwiftUI
import DaymarkCore

struct PlaybookLauncher: View {
    let taskID: UUID?
    @State private var draft: AgentRequest?

    var body: some View {
        if let draft {
            AgentComposer(draft: draft)
        } else {
            PlaybookShelf(draft: AgentRequest(prompt: "", taskID: taskID)) { draft = $0 }
        }
    }
}

struct PlaybookShelf: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let draft: AgentRequest
    let apply: (AgentRequest) -> Void
    @State private var term = ""
    @State private var selection: Playbook?
    @State private var answers: [UUID: [String: String]]
    @State private var edit: PlaybookEdit?
    @State private var issue: String?
    @State private var confirming = false

    init(draft: AgentRequest, example: Playbook? = nil, inputs: [String: String] = [:],
         apply: @escaping (AgentRequest) -> Void) {
        self.draft = draft
        self.apply = apply
        _selection = State(initialValue: example)
        _answers = State(initialValue: example.map { [$0.id: inputs] } ?? [:])
    }

    private var library: [Playbook] {
        let saved = model.items(Playbook.self).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        let query = term.trimmingCharacters(in: .whitespacesAndNewlines)
        return (saved + Playbook.examples).filter {
            query.isEmpty || $0.title.localizedStandardContains(query) || $0.role.label.localizedStandardContains(query)
        }
    }

    var body: some View {
        let books = library
        let current = selection.flatMap { chosen in books.contains { $0.id == chosen.id } ? chosen : nil } ?? books.first
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "text.book.closed.fill").foregroundStyle(.iris).font(.title2)
                Text("Playbooks").font(.title2.bold())
                Spacer()
                if !draft.prompt.isEmpty {
                    Button("Save draft as…") { edit = .init(draft: Playbook(role: draft.role, body: draft.prompt)) }
                        .help("Save the instructions and role. Attachments stay in the draft.")
                }
                Button("New playbook", systemImage: "plus") { edit = .init(draft: Playbook(role: draft.role)) }
            }.padding(.horizontal, 22).frame(height: 62)
            Divider()
            HStack(alignment: .top, spacing: 0) {
                list(books, current: current)
                Divider()
                if let current, let template = try? PromptTemplate(current.body) {
                    PlaybookForm(book: current, template: template,
                                 values: Binding(get: { answers[current.id] ?? [:] },
                                                 set: { answers[current.id] = $0; issue = nil }),
                                 edit: { edit = .init(original: current) },
                                 copy: { edit = .init(draft: Playbook(title: current.title, role: current.role, body: current.body)) },
                                 delete: { confirming = true })
                        .id(current.id)
                } else {
                    VStack(spacing: 12) {
                        Image(systemName: "magnifyingglass").font(.largeTitle)
                        Text(books.isEmpty ? "No matching playbooks" : "Check this playbook’s inputs").font(.headline)
                        if books.isEmpty { Button("Clear search") { term = "" } }
                    }.foregroundStyle(.mutedInk).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Divider()
            footer(current)
        }.frame(width: 720, height: 512)
            .background(.canvas)
            .onChange(of: books, initial: true) {
                if selection == nil { selection = books.first }
                if let selected = selection, !books.contains(where: { $0.id == selected.id }) {
                    answers[selected.id] = nil
                    selection = books.first
                }
            }
            .sheet(item: $edit) { value in
                PlaybookEditor(edit: value) { saved in
                    term = ""
                    selection = saved
                    answers[saved.id] = nil
                    issue = nil
                }
            }
            .confirmationDialog("Delete this playbook?", isPresented: $confirming, presenting: current) { book in
                Button("Delete playbook", role: .destructive) { remove(book) }
            } message: { book in
                Text("“\(book.title)” will be removed. Past runs keep their original prompts.")
            }
    }

    private func list(_ books: [Playbook], current: Playbook?) -> some View {
        VStack(spacing: 10) {
            TextField("Find a title or role", text: Binding(get: { term }, set: { value in
                term = value
                selection = nil
                issue = nil
            })).textFieldStyle(.roundedBorder).padding(.horizontal, 14)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach([false, true], id: \.self) { starters in
                        let group = books.filter { $0.isExample == starters }
                        if !group.isEmpty {
                            Text(starters ? "Starters" : "Saved").font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.mutedInk).padding(.leading, 8).padding(.top, starters && !books[0].isExample ? 9 : 2)
                            ForEach(group) { book in
                                let selected = current?.id == book.id
                                Button {
                                    if selection?.id == book.id && selection != book { answers[book.id] = nil }
                                    selection = book
                                    issue = nil
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: book.role.symbol).font(.system(size: 14))
                                            .foregroundStyle(selected ? .brand : .mutedInk).frame(width: 18)
                                        Text(book.title).font(.system(size: 13, weight: selected ? .semibold : .medium))
                                            .lineLimit(2).multilineTextAlignment(.leading)
                                        Spacer(minLength: 0)
                                    }.padding(.horizontal, 10).frame(minHeight: 40)
                                        .background(selected ? Color.brand.opacity(0.12) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                        .contentShape(Rectangle())
                                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : []).help(book.title)
                            }
                        }
                    }
                }.padding(.horizontal, 10)
            }
        }.padding(.vertical, 15).frame(width: 228).background(.paper)
    }

    private func footer(_ current: Playbook?) -> some View {
        let enabled = model.enabled(.agents)
        let ready = current.map { book in
            (try? book.request(values: answers[book.id] ?? [:], replacing: draft)) != nil
        } ?? false
        return HStack(spacing: 12) {
            if let issue {
                Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                    .font(.callout).lineLimit(2).help(issue)
            } else {
                Label(enabled ? "Review before sending" : "Enable Agents to use playbooks",
                      systemImage: enabled ? "pencil" : "pause.circle")
                    .foregroundStyle(.mutedInk).font(.callout)
            }
            Spacer(minLength: 0)
            Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(draft.prompt.isEmpty ? "Use in draft" : "Replace prompt") {
                guard let current, model.enabled(.agents) else { return }
                do {
                    guard try PlaybookStore(database: model.db).get(current.id) == current else {
                        throw DaymarkError("This playbook changed. Select it again to review it.")
                    }
                    apply(try current.request(values: answers[current.id] ?? [:], replacing: draft))
                } catch { issue = error.localizedDescription; model.reload() }
            }.keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                .disabled(!ready || !enabled).help("Prepare an editable request (⌘↩)")
        }.padding(.horizontal, 22).frame(height: 58)
    }

    private func remove(_ book: Playbook) {
        guard model.enabled(.agents) else { return }
        do {
            try PlaybookStore(database: model.db).delete(book)
            model.reload()
            selection = nil
            answers[book.id] = nil
            issue = nil
        } catch { issue = error.localizedDescription }
    }
}
