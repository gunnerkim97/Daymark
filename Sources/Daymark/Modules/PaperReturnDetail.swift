import DaymarkCore
import SwiftUI

struct PaperReturnDetail: View {
    @EnvironmentObject private var model: Workspace
    let id: UUID
    let form: (PaperReturnSheet) -> Void
    let scan: () -> Void
    @State private var review: PaperReturnReview?
    @State private var failure: String?
    @State private var history = false

    var body: some View {
        VStack(spacing: 12) {
            ModuleToolbar {
                Button("Pages", systemImage: "chevron.left") { model.go(.paperReturn) }
                if let review {
                    Text(review.page.label).font(.system(.callout, design: .monospaced)).foregroundStyle(.mutedInk)
                    Spacer(minLength: 0)
                    if let proof = review.printable {
                        Button("Print or save", systemImage: "printer") { form(.preview(proof)) }
                    }
                    if review.page.waiting && review.rows.contains(where: { $0.status == .ready }) {
                        Button("Read scan…", systemImage: "doc.viewfinder", action: scan)
                            .buttonStyle(.borderedProminent).disabled(model.isPreview)
                            .help("Use only a sheet with this page code")
                    }
                    Menu {
                        if review.page.closed || review.page.waiting {
                            Button(review.page.closed ? "Reopen page" : "Close page") { close(review) }
                        }
                        Button("Delete page…", role: .destructive) { form(.removal(review)) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .accessibilityLabel("Page options")
                } else { Spacer() }
            }
            if let review {
                summary(review)
                PageScroll {
                    VStack(alignment: .leading, spacing: 11) {
                        if history { batches(review) }
                        else { rows(review) }
                        if !history, review.printable == nil && review.page.waiting {
                            let more = review.rows.contains { $0.status == .ready }
                            Label(more ? "You can still review marks for the open rows." :
                                    "No rows on this page can be confirmed. Choose Close page in Page options to keep its history and remove it from Waiting.",
                                  systemImage: "info.circle")
                                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        }
                    }.padding(.bottom, 15)
                }
            } else if let failure {
                EmptyPanel("Page unavailable", symbol: "questionmark.folder", message: failure)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .onChange(of: model.revision, initial: true) { _, _ in reload() }
        .onChange(of: model.pageVisit, initial: true) { _, _ in
            if case .paperBatch = model.location.section { history = true } else { history = false }
        }
    }

    private func reload() {
        do {
            review = try model.paperService.review(id)
            failure = nil
        } catch {
            review = nil
            failure = error.localizedDescription
        }
    }

    private func close(_ review: PaperReturnReview) {
        if model.write({ db in try PaperReturnService(database: db).setClosed(!review.page.closed, on: review) }) {
            model.toast(review.page.closed ? "Reopened page" : "Closed page without changing tasks")
        }
    }

    private func summary(_ review: PaperReturnReview) -> some View {
        let page = review.page
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(page.day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day().year()))
                    .font(.system(size: 18, weight: .semibold)).tracking(-0.4)
                HStack(spacing: 7) {
                    InfoTag("\(page.confirmed.count) of \(page.slots.count) confirmed", color: .tide)
                    InfoTag(page.stock.rawValue, color: .mutedInk)
                    if page.closed { InfoTag("Closed", color: .mutedInk) }
                }
            }
            Spacer(minLength: 0)
            Picker("Page view", selection: $history) {
                Text("Tasks").tag(false)
                Text("History").tag(true)
            }.pickerStyle(.segmented).labelsHidden().fixedSize()
        }.panel(padding: 14)
    }

    private func rows(_ review: PaperReturnReview) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(review.rows) { row in
                HStack(spacing: 10) {
                    Text("\(row.index + 1)").monospacedDigit().foregroundStyle(.mutedInk)
                        .frame(width: 19, alignment: .trailing)
                    Button {
                        guard let latest = try? model.paperService.review(id),
                              let task = latest.rows.first(where: { $0.id == row.id })?.task else { reload(); return }
                        model.editTask(task)
                    } label: {
                        Text(verbatim: row.title).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                    }.buttonStyle(.plain).disabled(row.task == nil).help(row.title)
                    Text(row.status.rawValue).font(.callout.weight(.medium)).foregroundStyle(row.color)
                        .frame(width: 134, alignment: .trailing)
                }.frame(minHeight: 40).padding(.vertical, 3)
                if row.index + 1 < review.rows.count { Divider() }
            }
        }.panel(padding: 14)
    }

    @ViewBuilder private func batches(_ review: PaperReturnReview) -> some View {
        let values = ordered(review.page.batches)
        if values.isEmpty {
            EmptyPanel("No confirmed work yet", symbol: "clock",
                       message: "Each group you confirm will appear here with its completion time.").frame(height: 150)
        }
        ForEach(values) { batch in
            VStack(alignment: .leading, spacing: 11) {
                HStack {
                    Text(batch.completed.formatted(date: .abbreviated, time: .shortened)).font(.headline)
                    Spacer()
                    if batch.undone == nil {
                        Button("Undo group…") { form(.revert(review, batch)) }
                    } else {
                        InfoTag("Undone", symbol: "arrow.uturn.backward", color: .mutedInk)
                    }
                }
                ForEach(batch.changes) { change in
                    if let row = review.rows.first(where: { $0.id == change.id }) {
                        HStack(spacing: 9) {
                            Text("\(row.index + 1)").monospacedDigit().foregroundStyle(.mutedInk)
                                .frame(width: 18, alignment: .trailing)
                            Text(verbatim: row.title).lineLimit(2).help(row.title)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if change.createdRepeat { InfoTag("Repeat", symbol: "repeat", color: .tide, dense: true) }
                        }
                    }
                }
                Text("Recorded " + batch.submitted.formatted(date: .abbreviated, time: .shortened))
                    .font(.caption).foregroundStyle(.mutedInk)
            }.panel(padding: 14)
                .overlay {
                    if model.location.section == .paperBatch(batch.id) {
                        RoundedRectangle(cornerRadius: 17).strokeBorder(Color.tide, lineWidth: 1.5)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private func ordered(_ batches: [PaperChecklist.Batch]) -> [PaperChecklist.Batch] {
        var values = Array(batches.reversed())
        if case .paperBatch(let selected) = model.location.section,
           let index = values.firstIndex(where: { $0.id == selected }) {
            let picked = values.remove(at: index)
            values.insert(picked, at: 0)
        }
        return values
    }
}

extension PaperReturnReview.Row {
    var color: Color {
        switch status {
        case .confirmed: .tide
        case .changed: .amber
        case .complete, .unavailable: .mutedInk
        case .ready: .brand
        }
    }
}

struct PaperReturnSharing: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var original: PaperReturnAccess?
    @State private var error: String?

    var body: some View {
        let totals = PaperReturnTotals(model.paperPages)
        let active = original?.shareTotals == true
        VStack(alignment: .leading, spacing: 14) {
            Text(active ? "Sharing with tools" : "Share checklist totals?").font(.title3.weight(.semibold))
            Text("Local CLI and MCP clients with read access can see these two live totals until you turn sharing off. Page codes, titles and scanned images stay private.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            VStack(spacing: 10) {
                HStack { Text("Waiting pages"); Spacer(); Text(totals.waitingPages.formatted()).bold() }
                Divider()
                HStack { Text("Tasks confirmed"); Spacer(); Text(totals.confirmedTasks.formatted()).bold() }
            }.monospacedDigit().panel(padding: 14)
            if let error { Text(error).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Close") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(active ? "Stop sharing" : "Share totals") {
                    do {
                        try model.paperService.setSharing(!active, replacing: original)
                        model.reload()
                        dismiss()
                    } catch { self.error = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 446).background(.canvas).onAppear { original = model.paperAccess }
    }
}

struct PaperReturnRemoval: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let review: PaperReturnReview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Delete page \(review.page.label)?").font(.headline)
            Text("Daymark will forget this code and its undo history. The paper will no longer work. Saved tasks, printed copies and exported PDFs stay as they are.")
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Delete page", role: .destructive) {
                    if model.write({ db in try PaperReturnService(database: db).remove(review) }) {
                        dismiss()
                        model.go(.paperReturn)
                    } else { dismiss() }
                }
            }
        }.padding(20).frame(width: 434).background(.canvas)
    }
}

struct PaperReturnRevert: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let review: PaperReturnReview
    let batch: PaperChecklist.Batch
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text(batch.changes.count == 1 ? "Reopen one task?" : "Reopen \(batch.changes.count) tasks?")
                .font(.title3.weight(.semibold))
            Text("This undoes the whole group recorded on " + batch.submitted.formatted(date: .abbreviated, time: .shortened) + ".")
                .fixedSize(horizontal: false, vertical: true)
            if batch.repeats > 0 {
                Label(batch.repeats == 1 ? "Removes one generated occurrence" : "Removes \(batch.repeats) generated occurrences",
                      systemImage: "repeat").foregroundStyle(.amber)
            }
            Text("If anything changed or a new link depends on a generated task, the group stays as it is.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            if let failure { Text(failure).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Undo group") {
                    do {
                        try model.paperService.undo(batch, on: review)
                        model.reload()
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }.disabled(failure != nil)
            }
        }.padding(20).frame(width: 454).background(.canvas)
    }
}
