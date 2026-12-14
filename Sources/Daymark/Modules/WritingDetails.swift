import SwiftUI
import DaymarkCore

struct WritingDetails: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var room: WritingSession
    let form: WritingForm
    @State private var title: String
    @State private var target: String
    @State private var first = "Opening"
    @FocusState private var editingTitle: Bool

    init(room: WritingSession, form: WritingForm) {
        self.room = room
        self.form = form
        let name: String
        switch form {
        case .details: name = room.draft?.title ?? ""
        case .rename: name = room.section?.title ?? ""
        default: name = ""
        }
        _title = State(initialValue: name)
        _target = State(initialValue: room.draft?.target.map(String.init) ?? "")
        if case .new = form { _target = State(initialValue: "") }
    }

    private var label: String {
        switch form {
        case .new, .details: "Manuscript title"
        case .section, .rename: "Section heading"
        case .version: "Version name"
        case .pin: "Source"
        }
    }

    private var submitLabel: String {
        switch form {
        case .new: "Create manuscript"
        case .section: "Add section"
        case .version: "Save version"
        default: "Save changes"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack {
                Text(form.title).font(.title2.bold())
                Spacer()
                InfoTag("Local", symbol: "lock", color: .writingInk)
            }
            field(label, value: $title, placeholder: label).focused($editingTitle)
            if case .new = form {
                field("First section", value: $first, placeholder: "Opening")
            }
            switch form {
            case .new, .details:
                field("Word target (optional)", value: $target, placeholder: "1 to 1,000,000")
                Text("The word count excludes headings and linked quotations. You can change the target later.")
                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            case .version:
                Text("Save the whole manuscript and its pinned passages. You can compare versions or restore this one later.")
                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            default: EmptyView()
            }
            if let message = room.formError {
                Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(submitLabel, action: save).buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }.padding(23).frame(width: 436).onAppear { editingTitle = true }.interactiveDismissDisabled()
    }

    private func field(_ name: String, value: Binding<String>, placeholder: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(name).font(.callout.weight(.medium))
            TextField(placeholder, text: value).textFieldStyle(.roundedBorder)
                .accessibilityLabel(name).onSubmit(save)
        }
    }

    private func save() {
        let name = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let raw = target.trimmingCharacters(in: .whitespacesAndNewlines)
        let goal = raw.isEmpty ? nil : Int(raw) ?? 0
        let success: Bool
        switch form {
        case .new: success = room.create(title: name, target: goal, first: first.trimmingCharacters(in: .whitespacesAndNewlines))
        case .details: success = room.change { $0.title = name; $0.target = goal }
        case .section: success = room.addSection(title: name)
        case .rename:
            guard let id = room.sectionID else { return }
            success = room.change { draft in try draft.change(id) { $0.title = name } }
        case .version: success = room.saveVersion(name)
        case .pin: return
        }
        if success { dismiss() }
    }
}
