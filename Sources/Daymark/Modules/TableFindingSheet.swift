import SwiftUI
import DaymarkCore

struct TableFindingSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Workspace
    let book: TableWorkbook
    let report: TableReport
    let selected: String?
    let onSave: (UUID) -> Void
    @State private var title = ""
    @State private var saveNote = false
    @State private var saving = false
    @State private var error: String?

    var body: some View {
        let result = try? TableFinding(title: "Preview", report: report, group: selected)
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Pin finding").font(.title3.weight(.semibold))
                Spacer()
                InfoTag("Private", symbol: "lock", color: .tide)
            }
            TextField("What did you find?", text: $title)
            if let result, let version = book.all.first(where: { $0.id == report.sourceID }) {
                HStack(spacing: 12) {
                    Text(result.total).font(.title.weight(.semibold)).limitTableNumber()
                    VStack(alignment: .leading, spacing: 5) {
                        Text(report.query.title).font(.headline).lineLimit(2)
                        if let selected { Text(selected).lineLimit(1).foregroundStyle(.tide) }
                    }
                    Spacer(minLength: 0)
                }.panel(padding: 12)
                if model.enabled(.library) {
                    Toggle("Save a snapshot to Library", isOn: $saveNote).toggleStyle(.checkbox)
                }
                if saveNote {
                    Text("The Library note can be read by tools with note access.").font(.callout).foregroundStyle(.amber)
                    ScrollView {
                        Text((try? result.citation(report: report, source: version)) ?? "").frame(maxWidth: .infinity, alignment: .leading)
                            .font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                    }.frame(height: 118).panel(padding: 10)
                } else {
                    Text("Keep the exact question and \(result.count) contributing records on this revision. The newest finding appears in the Table Lab widget.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("Choose a group with a shorter label and at least one row.").foregroundStyle(.coral)
            }
            if let error { Text(error).font(.callout).foregroundStyle(.coral) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Pin finding") { save() }.buttonStyle(.borderedProminent)
                    .disabled(result == nil || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }.disabled(saving)
        }.padding(20).frame(width: 505).foregroundStyle(.ink).background(.canvas).tint(.brand)
            .interactiveDismissDisabled(saving)
            .onAppear { title = String((selected ?? report.query.title).prefix(140)) }
    }
    private func save() {
        guard !saving, model.enabled(.tables), !saveNote || model.enabled(.library) else { return }
        let service = TableService(database: model.db), label = title, note = saveNote
        saving = true
        Task { @MainActor in
            defer { saving = false }
            do {
                let value = try await Task.detached(priority: .userInitiated) {
                    try service.pin(book, name: label, version: report.sourceID, query: report.query,
                                    group: selected, saveNote: note)
                }.value
                model.reload()
                if let finding = value.findings.first { onSave(finding.id) }
                model.toast(note ? "Finding pinned and note saved" : "Finding pinned")
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct TableShareSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var model: Workspace
    let book: TableWorkbook
    let finding: TableFinding
    @State private var failure: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            Text("Share with table tools?").font(.title3.weight(.semibold))
            Text("Any client with read access to Table Lab can read this snapshot until you revoke access. Group labels can identify people. Review them first.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text(finding.title).font(.headline).fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Text(finding.total).font(.headline.monospacedDigit())
                    }
                    Text(finding.query.title).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        InfoTag("\(finding.count) used", color: .tide)
                        InfoTag("\(finding.excluded) excluded", color: .amber)
                        InfoTag("\(finding.filtered) filtered", color: .mutedInk)
                    }
                    let represented = finding.marks.reduce(0) { $0 + $1.count }
                    if represented < finding.count {
                        Text("Groups below represent \(represented) of \(finding.count) rows.")
                            .font(.callout).foregroundStyle(.mutedInk)
                    }
                    Divider()
                    Grid(alignment: .trailingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 5) {
                        ForEach(finding.marks) { mark in
                            GridRow {
                                Text(verbatim: mark.key)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .gridColumnAlignment(.leading)
                                Text(mark.count == 1 ? "1 row" : "\(mark.count) rows")
                                    .monospacedDigit().foregroundStyle(.mutedInk).fixedSize()
                                Text(mark.value).monospacedDigit().fontWeight(.semibold)
                                    .lineLimit(1).minimumScaleFactor(0.8)
                                    .frame(minWidth: 44, alignment: .trailing)
                                    .help(mark.value)
                            }.accessibilityElement(children: .combine)
                        }
                    }
                }
            }.frame(height: 208).panel(padding: 12)
            Text("The tools also receive the finding and version IDs, grouping mode, filter presence and whether a group is selected. They cannot read the source rows, file location or filter text.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let failure { Text(failure).foregroundStyle(.coral).font(.callout) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Share snapshot") {
                    guard model.enabled(.tables) else { return }
                    do {
                        try TableService(database: model.db).update(book, to: book.sharing(finding.id, allowed: true))
                        model.reload()
                        dismiss()
                    } catch { failure = error.localizedDescription }
                }.buttonStyle(.borderedProminent)
            }
        }.padding(20).frame(width: 505).background(.canvas).foregroundStyle(.ink).tint(.brand)
    }
}
