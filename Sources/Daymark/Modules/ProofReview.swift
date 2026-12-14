import SwiftUI
import DaymarkCore

struct ProofReview: View {
    @EnvironmentObject private var model: Workspace
    let proof: VisualProof
    let issue: VisualProof.Issue
    let move: (ProofRegion) -> Void
    @State private var note = ""
    @State private var history = false
    @State private var linking = false
    @State private var removing = false

    var body: some View {
        let stage = issue.state(at: proof.current)
        let current = proof.region(for: issue, on: proof.current)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                ProofNumber(number: proof.ordinal(issue), state: stage)
                Text(issue.title).font(.headline).lineLimit(2).help(issue.title)
                Spacer(minLength: 4)
                InfoTag(stage.title, symbol: stage.glyph, color: stage.color)
                Menu {
                    if proof.current.id != issue.version, let current {
                        Button("Move pin…", systemImage: "move.3d") { move(current) }
                    }
                    if model.enabled(.tasks) {
                        Button("Link task…", systemImage: "checklist") { linking = true }
                        if issue.taskID != nil { Button("Remove task link", systemImage: "link.badge.plus") { detach() } }
                    }
                    Divider()
                    Button("Remove issue…", systemImage: "trash", role: .destructive) { removing = true }
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Issue actions")
            }
            if !issue.expected.isEmpty {
                Text(issue.expected).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            if let current {
                HStack(spacing: 7) {
                    InfoTag("X \(current.x)", color: .mutedInk, dense: true)
                    InfoTag("Y \(current.y)", color: .mutedInk, dense: true)
                    InfoTag("\(current.width) × \(current.height) px", color: .mutedInk, dense: true)
                    Spacer(minLength: 2)
                    if proof.current.id != issue.version { Button("Move pin…") { move(current) }.controlSize(.small) }
                }.monospacedDigit()
            }
            ProofCropPair(proof: proof, issue: issue)
            Divider()
            if model.enabled(.tasks) { task }
            if !issue.history.isEmpty {
                DisclosureGroup(isExpanded: $history) {
                    ForEach(issue.history.reversed()) { review in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(proof.versions.first { $0.id == review.version }?.name ?? "Unknown version").lineLimit(1)
                                Spacer()
                                Text(review.verdict.title).foregroundStyle(review.verdict == .accepted ? Color.good : Color.coral)
                                Text(review.reviewedAt, format: .dateTime.month().day().hour().minute()).foregroundStyle(.mutedInk)
                            }
                            if !review.note.isEmpty { Text(review.note).fixedSize(horizontal: false, vertical: true) }
                        }.font(.callout).padding(.vertical, 5)
                    }
                } label: { Text("Review history (\(issue.history.count))").font(.callout.weight(.medium)) }
            }
            HStack(spacing: 8) {
                TextField("Optional review note", text: $note)
                Button("Still open") { record(.unresolved) }.disabled(stage == .open && note.isEmpty)
                Button("Accept") { record(.accepted) }.buttonStyle(.borderedProminent).disabled(stage == .accepted)
            }
            if note.count > 600 { Text("Use at most 600 characters.").foregroundStyle(.coral).font(.callout) }
        }.panel()
            .sheet(isPresented: $linking) { ProofTaskChooser(proof: proof, issue: issue) }
            .confirmationDialog("Remove this issue and its reviews?", isPresented: $removing) {
                Button("Remove issue", role: .destructive) {
                    model.changeProof(proof, to: proof.removing(issue.id), notice: "Issue removed")
                }
                Button("Cancel", role: .cancel) {}
            } message: { Text("Screenshots and any linked task will stay in place.") }
    }

    @ViewBuilder private var task: some View {
        if let id = issue.taskID {
            if let item = model.item(WorkItem.self, id: id) {
                HStack {
                    Button { model.editTask(item) } label: {
                        Label(item.title, systemImage: item.isDone ? "checkmark.circle.fill" : "checklist").lineLimit(1)
                    }.buttonStyle(.plain).foregroundStyle(.brand).help("Open linked task")
                    Spacer()
                    if item.isDone { InfoTag("Complete", symbol: "checkmark", color: .good, dense: true) }
                    else { Button("Complete task") { model.toggle(item) }.controlSize(.small) }
                }
            } else {
                HStack {
                    Text("Linked task unavailable").font(.callout).foregroundStyle(.mutedInk)
                    Spacer()
                    Button("Unlink") { detach() }
                }
            }
        } else {
            Button("Link or create a task…", systemImage: "link") { linking = true }.buttonStyle(.plain).foregroundStyle(.brand)
        }
    }
    private func record(_ verdict: VisualProof.Verdict) {
        do {
            let next = try proof.reviewing(issue.id, verdict: verdict, note: note)
            if model.changeProof(proof, to: next, notice: verdict == .accepted ? "Revision accepted" : "Issue still open") { note = "" }
        } catch { model.report(error) }
    }
    private func detach() {
        do { model.changeProof(proof, to: try proof.linking(issue.id, to: nil), notice: "Task unlinked") }
        catch { model.report(error) }
    }
}

struct ProofTaskChooser: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let proof: VisualProof
    let issue: VisualProof.Issue
    @State private var title = ""
    @State private var query = ""
    @State private var choice: UUID?
    @State private var adding = false
    @State private var failure: String?

    var body: some View {
        let visible = model.tasks.filter { query.isEmpty || $0.title.localizedStandardContains(query) }
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("Link a task").font(.title3.weight(.semibold))
                Spacer()
                if issue.taskID == nil {
                    Picker("Task", selection: $adding) {
                        Text("Existing").tag(false)
                        Text("Create").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            Text(issue.title).font(.headline).lineLimit(2)
            if adding {
                TextField("Task title", text: $title)
                Text("An unscheduled task will go into your inbox. Its notes will include the expected result.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Text(issue.expected.isEmpty ? "No notes" : issue.expected)
                    .lineLimit(5).frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
            } else {
                TextField("Find a task", text: $query).onChange(of: query) { choice = nil }
                ScrollView {
                    LazyVStack(spacing: 3) {
                        ForEach(visible.prefix(200)) { task in
                            Button { choice = task.id } label: {
                                HStack {
                                    Image(systemName: choice == task.id ? "largecircle.fill.circle" : "circle")
                                        .foregroundStyle(choice == task.id ? Color.brand : Color.mutedInk)
                                    Text(task.title).lineLimit(1)
                                    Spacer()
                                    if task.isDone { InfoTag("Complete", color: .good, dense: true) }
                                }.padding(8).background(choice == task.id ? Color.brand.opacity(0.09) : .clear, in: RoundedRectangle(cornerRadius: 9))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                        }
                        if visible.isEmpty { Text("No matching tasks").foregroundStyle(.mutedInk).padding() }
                        if visible.count > 200 { Text("Search to narrow the list.").font(.callout).foregroundStyle(.mutedInk) }
                    }
                }.frame(height: 210)
            }
            if let failure { Text(failure).font(.callout).foregroundStyle(.coral) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(adding ? "Create and link" : "Link task") { save() }.buttonStyle(.borderedProminent)
                    .disabled(adding ? title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty : choice == nil)
            }
        }.padding(20).frame(width: 490).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .onAppear { title = issue.title; adding = model.tasks.isEmpty && issue.taskID == nil }
    }
    private func save() {
        guard model.enabled(.tasks), model.enabled(.proofs) else { return }
        do {
            if adding {
                let receipt = try ProofService(database: model.db).createTask(for: issue.id, on: proof, title: title)
                model.reload()
                model.toast("Task created and linked") { [weak model] in
                    model?.write { db in try ProofService(database: db).undo(receipt) }
                }
            } else if let choice {
                guard model.changeProof(proof, to: try proof.linking(issue.id, to: choice), notice: "Task linked") else {
                    failure = "The task or proof has changed. Reopen this sheet."
                    return
                }
            } else { return }
            dismiss()
        } catch { failure = error.localizedDescription }
    }
}
