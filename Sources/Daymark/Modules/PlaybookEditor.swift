import SwiftUI
import DaymarkCore

struct PlaybookEdit: Identifiable {
    let original: Playbook?
    let draft: Playbook
    var id: UUID { draft.id }
    init(draft: Playbook) { original = nil; self.draft = draft }
    init(original: Playbook) { self.original = original; draft = original }
}

struct PlaybookEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let edit: PlaybookEdit
    let saved: (Playbook) -> Void
    @State private var draft: Playbook
    @State private var issue: String?
    @State private var adding = false
    @State private var name = ""
    @State private var kind = PromptTemplate.Field.Kind.text
    @FocusState private var writing: Bool

    init(edit: PlaybookEdit, saved: @escaping (Playbook) -> Void) {
        self.edit = edit
        self.saved = saved
        _draft = State(initialValue: edit.draft)
    }

    private var validation: String? {
        do {
            _ = try draft.validated()
            return nil
        } catch { return error.localizedDescription }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(edit.original == nil ? "New playbook" : "Edit playbook").font(.title2.bold())
            HStack(spacing: 10) {
                TextField("Name this playbook", text: $draft.title).textFieldStyle(.roundedBorder)
                Picker("Role", selection: $draft.role) {
                    ForEach(AgentRole.allCases, id: \.self) { role in
                        Label(role.label, systemImage: role.symbol).tag(role)
                    }
                }.labelsHidden().frame(width: 152)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Instructions").font(.headline)
                    Spacer()
                    Button("Add input", systemImage: "plus.circle") {
                        name = ""
                        kind = .text
                        adding = true
                    }.popover(isPresented: $adding) { insertControl }
                }
                TextEditor(text: $draft.body).focused($writing).scrollContentBackground(.hidden)
                    .font(.system(size: 14)).padding(9).frame(height: 158)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 10))
                    .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(writing ? Color.brand : .line))
                    .accessibilityLabel("Instructions")
                Text("Use {{Goal}}, {{Minutes:number}} or {{Due:date}} to ask for a value each time.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: "tray.and.arrow.down").foregroundStyle(.tide)
                Text("Only the role and instructions are saved. Remove any private details from the text before saving.")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(11)
                .background(.tide.opacity(0.07), in: RoundedRectangle(cornerRadius: 9))
            HStack(spacing: 10) {
                if let error = issue ?? validation {
                    Text(error).font(.callout).lineLimit(2).help(error)
                        .foregroundStyle(issue == nil && (draft.body.isEmpty || draft.title.isEmpty) ? .mutedInk : .coral)
                }
                Spacer(minLength: 0)
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save).buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(validation != nil || !model.enabled(.agents) || adding)
            }.frame(height: 36)
        }.padding(22).frame(width: 536).onChange(of: draft) { issue = nil }
    }

    private var insertControl: some View {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        let token = "{{" + trimmed + (kind == .text ? "" : ":" + kind.rawValue) + "}}"
        let newText = draft.body + (draft.body.isEmpty || draft.body.last?.isWhitespace == true ? "" : " ") + token
        let valid = !trimmed.contains(":") && !trimmed.contains("{") && !trimmed.contains("}") &&
            (try? PromptTemplate(newText)) != nil
        return VStack(alignment: .leading, spacing: 12) {
            Text("Add an input").font(.headline)
            TextField("Label, such as Audience", text: $name).textFieldStyle(.roundedBorder)
            Picker("Type", selection: $kind) {
                Text("Text").tag(PromptTemplate.Field.Kind.text)
                Text("Number").tag(PromptTemplate.Field.Kind.number)
                Text("Date").tag(PromptTemplate.Field.Kind.date)
            }.pickerStyle(.segmented).labelsHidden()
            HStack {
                if valid { InfoTag(token, dense: true) }
                Spacer(minLength: 0)
                Button("Append") { draft.body = newText; adding = false; writing = true }
                    .keyboardShortcut(.defaultAction).disabled(!valid)
            }
        }.padding(16).frame(width: 285)
    }

    private func save() {
        guard model.enabled(.agents), !adding else { return }
        do {
            let result = try PlaybookStore(database: model.db).save(draft, replacing: edit.original)
            model.reload()
            saved(result)
            dismiss()
        } catch { issue = error.localizedDescription }
    }
}
