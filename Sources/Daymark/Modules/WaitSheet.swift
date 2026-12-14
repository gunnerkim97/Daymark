import SwiftUI
import DaymarkCore

struct WaitSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let panel: WaitPanel
    var body: some View {
        Group {
            switch panel {
            case .create: WaitBoardForm()
            case .rename(let board): WaitBoardForm(existing: board)
            case .edit(let board, let row): WaitEditor(board: board, row: row)
            case .trial(let board, let row): WaitAlternative(board: board, item: row)
            case .permit(let board, let row): WaitInvitation(board: board, item: row)
            case .review(let board, let row, let change, let action):
                WaitReview(board: board, item: row, change: change, action: action)
            case .delete(let board): WaitDelete(board: board)
            }
        }.frame(width: 526, height: 472)
            .onChange(of: model.revision) { if !model.enabled(.waits) { dismiss() } }
    }
}

struct WaitFrame<Content: View>: View {
    @Environment(\.dismiss) private var dismiss
    let title: String
    var failure: String?
    var disabled = false
    var destructive = false
    let action: String
    let save: () -> Void
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.system(size: 17, weight: .semibold)).padding(.horizontal, 20).frame(height: 52)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 13, content: content)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(20)
            }
            if let failure {
                Label(failure, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 18).padding(.bottom, 8)
            }
            Divider()
            HStack {
                Spacer()
                Button(action == "Done" ? "Close" : "Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if destructive {
                    Button(action, role: .destructive, action: save).disabled(disabled)
                } else {
                    Button(action, action: save).buttonStyle(.borderedProminent)
                        .keyboardShortcut(.return, modifiers: .command).disabled(disabled)
                }
            }.padding(.horizontal, 20).padding(.vertical, 13)
        }.background(.canvas).foregroundStyle(.ink).tint(.brand)
    }
}

private struct WaitBoardForm: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    var existing: WaitBoard?
    @State private var title = ""
    @State private var input = ""
    @State private var error: String?

    var body: some View {
        WaitFrame(title: existing == nil ? "New board" : "Rename board", failure: error,
                  disabled: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  action: existing == nil ? "Create board" : "Save name", save: save) {
            Text("Board name").font(.headline)
            TextField("Print team", text: $title).textFieldStyle(.roundedBorder).onSubmit(save)
            if existing == nil {
                Text("Deliveries").font(.headline)
                Text("Optional. Paste one name per line, up to 48. Set the inputs after creating the board.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: $input).font(.body).frame(height: 114).padding(6)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 8)).accessibilityLabel("Delivery names")
                Text("No one will be contacted.").font(.callout).foregroundStyle(.mutedInk)
            }
        }.onAppear { title = existing?.title ?? "" }
    }

    private func save() {
        do {
            let service = WaitService(model.db)
            let board: WaitBoard
            if let existing { board = try service.apply(.rename(title), to: existing) }
            else {
                let names = input.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }
                board = try service.create(title: title, deliveries: names.filter { !$0.isEmpty })
            }
            model.reload()
            dismiss()
            model.go(.waits, id: board.id)
        } catch { self.error = error.localizedDescription }
    }
}

private struct WaitDelete: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let board: WaitBoard
    @State private var error: String?
    var body: some View {
        WaitFrame(title: "Delete board?", failure: error, destructive: true, action: "Delete board") {
            do {
                try WaitService(model.db).delete(board)
                model.reload()
                dismiss()
                model.go(.waits)
            } catch { self.error = error.localizedDescription }
        } content: {
            Text(verbatim: board.title).font(.headline)
            Text("Permanently remove all \(board.items.count) deliveries, their receipts, reports and tickets from this workspace. Existing workers and their runs stay in place.")
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct WaitImpact: View {
    let board: WaitBoard
    let change: WaitChange
    var body: some View {
        if let old = try? board.analysis(), let preview = try? board.applying(change).analysis() {
            let stale = old.invalidated(by: preview)
            let ready = preview.rows(.ready).filter { old.states[$0.id] != .ready }
            let later = preview.rows(.later).filter { old.states[$0.id] != .later }
            VStack(alignment: .leading, spacing: 9) {
                affected("Ready next", ready, .tide)
                Divider()
                affected("Possible later", later, .brand)
                Divider()
                affected("New stale receipts", stale, .coral)
            }.panel()
        }
    }

    private func affected(_ label: String, _ items: [WaitItem], _ color: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(label).font(.callout.weight(.medium)).foregroundStyle(color).frame(width: 122, alignment: .leading)
            Text(verbatim: items.map(\.title).joined(separator: ", ")).lineLimit(4)
                .frame(maxWidth: .infinity, alignment: .leading).help(items.map(\.title).joined(separator: "\n"))
            Text("\(items.count)").monospacedDigit().fontWeight(.medium).frame(width: 24, alignment: .trailing)
        }
    }
}

private struct WaitReview: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let board: WaitBoard
    let item: WaitItem
    let change: WaitChange
    let action: String
    @State private var error: String?
    private var statement: String {
        switch change {
        case .remove: "Remove this delivery, its receipt and any outstanding report or ticket. This cannot be undone."
        case .withdraw: "Withdraw this receipt and clear any open ticket or report. Later work can require fresh checks."
        case .dismiss: "Discard the report. The delivery keeps its current receipt, if any."
        case .revoke: "The current ticket will stop working immediately."
        default: "Record a new receipt for work you checked. Any open report or ticket for this item will close. No worker starts automatically."
        }
    }
    private var destructive: Bool {
        switch change { case .remove, .withdraw, .dismiss: true; default: false }
    }
    var body: some View {
        WaitFrame(title: action, failure: error, destructive: destructive, action: action, save: save) {
            Text(verbatim: item.title).font(.headline)
            Text(statement).fixedSize(horizontal: false, vertical: true)
            if case .record(_, let keys) = change, let keys, !keys.isEmpty {
                Text("Inputs used").fontWeight(.medium)
                ForEach(keys, id: \.self) { id in
                    if let input = board.item(id) { Label(input.title, systemImage: "checkmark.circle").foregroundStyle(.tide) }
                }
            }
            WaitImpact(board: board, change: change)
        }
    }
    private func save() {
        do {
            let updated = try WaitService(model.db).apply(change, to: board)
            model.reload()
            dismiss()
            model.go(.waits, id: updated.id, section: updated.item(item.id) == nil ? .main : .waitDelivery(item.id))
        } catch { self.error = error.localizedDescription }
    }
}
