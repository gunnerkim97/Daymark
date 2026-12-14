import DaymarkCore
import SwiftUI

private enum WorkshopFilter {
    case all, selected, skipped
}

struct WorkshopReviewPanel: View {
    @ObservedObject var session: WorkshopSession
    let plan: WorkshopPlan
    @State private var editing: WorkshopReview.Row?
    @State private var filter = WorkshopFilter.all

    var body: some View {
        let review = plan.review(session.changes)
        let shown = review.rows.filter { row in
            switch filter {
            case .all: true
            case .selected: row.state == .selected
            case .skipped: row.state != .selected
            }
        }
        if review.rows.isEmpty {
            WorkshopNoMatches(session: session)
        } else {
            VStack(alignment: .leading, spacing: 12) {
                summary(review)
                if shown.isEmpty {
                    Text(filter == .selected ? "No tasks selected. Choose All to include actions." : "No skipped actions.")
                        .foregroundStyle(.mutedInk).frame(maxWidth: .infinity).panel()
                }
                let buckets = Dictionary(grouping: shown) { $0.output.destination.projectID }
                ForEach(plan.catalog.projects.filter { buckets[$0.id] != nil }) { project in
                    group(buckets[project.id] ?? [], name: project.name, tint: .project(project.tint))
                }
                if let unassigned = buckets[nil] {
                    group(unassigned, name: "No project", tint: .mutedInk)
                }
            }
            .sheet(item: $editing) { row in
                WorkshopException(row: row, catalog: plan.catalog) { output in
                    session.edit(row, output)
                }
            }
        }
    }

    private func summary(_ review: WorkshopReview) -> some View {
        let selected = review.selected.count
        let skipped = review.rows.count - selected
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Text("Review tasks").font(.system(size: 16, weight: .semibold))
                Spacer()
                Text(selected == 1 ? "1 task" : "\(selected) tasks").fontWeight(.semibold).foregroundStyle(.good)
                    .frame(width: 88, alignment: .trailing)
                Text(Display.minutes(review.minutes)).fontWeight(.semibold).frame(width: 67, alignment: .trailing)
                Color.clear.frame(width: 28, height: 1)
            }.monospacedDigit()
            if selected > WorkshopPlan.approvalLimit {
                Text("Choose up to \(WorkshopPlan.approvalLimit) tasks per batch.").foregroundStyle(.amber)
            }
            Picker("Review", selection: $filter) {
                Text("All \(review.rows.count)").tag(WorkshopFilter.all)
                Text("Selected \(selected)").tag(WorkshopFilter.selected)
                Text("Skipped \(skipped)").tag(WorkshopFilter.skipped)
            }.pickerStyle(.segmented).labelsHidden().accessibilityLabel("Filter proposed tasks")
            HStack(spacing: 8) {
                Text("Edits apply to this run only.").font(.callout).foregroundStyle(.mutedInk)
                Spacer(minLength: 0)
                Button("Select available") {
                    session.setSelection(Set(review.rows.map(\.id)), include: true)
                    filter = .all
                }.disabled(!review.rows.contains { $0.state == .excluded })
                Button("Clear") {
                    session.setSelection(Set(review.rows.map(\.id)), include: false)
                    filter = .all
                }.disabled(selected == 0)
            }
        }.panel(padding: 15)
    }

    private func group(_ rows: [WorkshopReview.Row], name: String, tint: Color) -> some View {
        let chosen = rows.filter { $0.state == .selected }
        let minutes = chosen.reduce(0) { $0 + $1.output.destination.minutes }
        return VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                Image(systemName: "folder.fill").foregroundStyle(tint).frame(width: 19)
                Text(name).font(.headline).lineLimit(1).help(name)
                Spacer(minLength: 0)
                Text("\(chosen.count) selected").foregroundStyle(.mutedInk).font(.callout)
                    .frame(width: 88, alignment: .trailing)
                Text(Display.minutes(minutes)).font(.callout.weight(.semibold))
                    .frame(width: 67, alignment: .trailing)
                Color.clear.frame(width: 28, height: 1)
            }.monospacedDigit()
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(rows) { row in
                    Divider()
                    WorkshopReviewRow(row: row, include: { value in session.setSelection([row.id], include: value) },
                                      edit: { editing = row })
                }
            }
        }.panel(padding: 15)
    }
}

private struct WorkshopReviewRow: View {
    let row: WorkshopReview.Row
    let include: (Bool) -> Void
    let edit: () -> Void

    var body: some View {
        let output = row.output
        let proposal = row.proposal
        let selected = row.state == .selected
        HStack(alignment: .top, spacing: 9) {
            if row.selectable {
                Toggle("Include \(output.title)", isOn: Binding(get: { selected }, set: include))
                    .labelsHidden().toggleStyle(.checkbox).accessibilityLabel("Include \(output.title)").frame(width: 19)
            } else {
                Image(systemName: "minus.circle").foregroundStyle(.mutedInk).frame(width: 19, height: 17)
                    .accessibilityLabel(message)
            }
            VStack(alignment: .leading, spacing: 5) {
                Text(output.title).font(.body.weight(.medium)).lineLimit(3).help(output.title)
                HStack(spacing: 6) {
                    Text(proposal.source.title).lineLimit(1).help(proposal.source.title)
                    InfoTag(proposal.position, color: .mutedInk, dense: true).monospacedDigit().fixedSize()
                }.font(.callout).foregroundStyle(.mutedInk)
                if !selected || output != proposal.original || output.destination.priority > 0
                    || !proposal.tags.isEmpty || output.deadline != nil || !proposal.owner.isEmpty {
                    TagFlow(gap: 5) {
                        if !selected { InfoTag(message, color: row.editable ? .amber : .mutedInk, dense: true) }
                        if output != proposal.original { InfoTag("Edited", color: .brand, dense: true) }
                        if let day = output.deadline {
                            InfoTag(day.formatted(date: .abbreviated, time: .omitted),
                                    symbol: "calendar", color: .amber, dense: true)
                        }
                        if !proposal.owner.isEmpty {
                            InfoTag(proposal.owner, symbol: "person", color: .iris, dense: true)
                        }
                        if output.destination.priority > 0 {
                            InfoTag(WorkshopDestinationPicker.priority(output.destination.priority),
                                    symbol: "flag.fill", color: output.destination.priority == 3 ? .coral :
                                        output.destination.priority == 2 ? .amber : .mutedInk, dense: true)
                        }
                        ForEach(Array(proposal.tags.enumerated()), id: \.offset) { _, tag in
                            InfoTag(tag, symbol: "number", color: .tide, dense: true)
                        }
                    }
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(Display.minutes(output.destination.minutes))
                .font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
                .frame(width: 67, alignment: .trailing)
            if row.editable {
                IconButton("Edit \(output.title)", "pencil", action: edit).padding(.top, -5)
            } else { Color.clear.frame(width: 28, height: 1) }
        }.padding(.vertical, 11)
    }

    private var message: String {
        switch row.state {
        case .selected: "Selected"
        case .excluded: "Excluded"
        case .previous: "Already approved"
        case .unmatched: "No matching rule"
        case .repeated: "Repeated in this note"
        case .existing: "Matches open task"
        case .duplicate: "Same title in batch"
        case .invalid: "Check task fields"
        }
    }
}

private struct WorkshopException: View {
    @Environment(\.dismiss) private var dismiss
    let row: WorkshopReview.Row
    let catalog: WorkshopCatalog
    let commit: (WorkshopProposal.Output) -> Void
    @State private var output: WorkshopProposal.Output

    init(row: WorkshopReview.Row, catalog: WorkshopCatalog, commit: @escaping (WorkshopProposal.Output) -> Void) {
        self.row = row
        self.catalog = catalog
        self.commit = commit
        _output = State(initialValue: row.output)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Text("Edit this task").font(.system(size: 18, weight: .semibold))
            VStack(alignment: .leading, spacing: 5) {
                Text(row.proposal.source.title).foregroundStyle(.mutedInk).font(.callout).lineLimit(1)
                Text(row.proposal.original.title).lineLimit(3).help(row.proposal.original.title)
            }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
            TextField("Task title", text: $output.title, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...3).accessibilityLabel("Task title")
            WorkshopDestinationPicker(destination: $output.destination, catalog: catalog)
            HStack {
                Toggle("Deadline", isOn: Binding(get: { output.deadline != nil }, set: {
                    output.deadline = $0 ? row.proposal.original.deadline ?? Date() : nil
                }))
                if let day = output.deadline {
                    DatePicker("Due", selection: Binding(get: { day }, set: { output.deadline = $0 }),
                               displayedComponents: .date).labelsHidden().accessibilityLabel("Deadline")
                }
            }
            Text("Only this preview changes. Use a distinct title to resolve duplicate tasks.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                Button("Reset to rule") { output = row.proposal.original }
                    .disabled(output == row.proposal.original)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Update preview") { commit(output); dismiss() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(output.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
                              output.title.utf8.count > 8192 || output.title.contains(where: \.isNewline) ||
                              !(1...1440).contains(output.destination.minutes))
            }
        }.padding(22).frame(width: 470)
    }
}
