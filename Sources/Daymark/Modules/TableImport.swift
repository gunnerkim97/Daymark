import SwiftUI
import DaymarkCore
import UniformTypeIdentifiers

struct TableImport: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let existing: TableWorkbook?
    let question: TableQuery?
    let onSave: (UUID) -> Void
    @State private var raw: Data?
    @State private var paste = ""
    @State private var separator = TableSource.Separator.comma
    @State private var name = ""
    @State private var importText = false
    @State private var preview: Preview?
    @State private var error: String?
    @State private var busy = false

    private struct Preview: Sendable {
        let source: TableSource
        let before: TableReport?
        let after: TableReport?
        let changes: [TableReport.Shift]
    }

    init(existing: TableWorkbook? = nil, question: TableQuery? = nil, sample: Data? = nil, onSave: @escaping (UUID) -> Void) {
        self.existing = existing
        self.question = question
        self.onSave = onSave
        _separator = State(initialValue: existing?.current.separator ?? .comma)
        _raw = State(initialValue: sample)
        _name = State(initialValue: existing?.title ?? (sample == nil ? "" : "Reader survey"))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text(existing == nil ? "Import table" : "Review new version").font(.title3.weight(.semibold))
                Spacer()
                if preview == nil {
                    Picker("Input", selection: $importText) {
                        Text("File").tag(false)
                        Text("Paste").tag(true)
                    }.pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            if existing == nil { TextField("Table name", text: $name) }
            else { Text(name).font(.headline).lineLimit(1) }
            HStack {
                Text("Separator").foregroundStyle(.mutedInk)
                Picker("Separator", selection: $separator) {
                    ForEach(TableSource.Separator.allCases, id: \.self) { Text($0.title).tag($0) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if busy { ProgressView().controlSize(.small) }
                else if let preview {
                    InfoTag("\(preview.source.rows.count) rows", color: .tide, dense: true)
                }
            }.disabled(busy)
            if let preview {
                review(preview)
            } else if importText {
                Text("Paste a header and rows. Choose Tab for cells copied from a spreadsheet.").font(.callout).foregroundStyle(.mutedInk)
                TextEditor(text: $paste).font(.system(size: 12, design: .monospaced)).frame(maxHeight: .infinity)
                    .scrollContentBackground(.hidden).panel(padding: 9)
            } else {
                VStack(spacing: 11) {
                    Image(systemName: "tablecells").foregroundStyle(.tide).font(.title)
                    Text("A UTF-8 text file with column names").font(.headline)
                    Text("CSV or TSV up to 3 MB, 10,000 rows and 64 columns.").foregroundStyle(.mutedInk)
                    Button("Choose file…") { choose() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            }
            if let error {
                Text(error).foregroundStyle(.coral).font(.callout).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Daymark stores a local copy of every cell in this workspace and full backups. Formulas stay as plain text.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if preview != nil { Button("Back") { preview = nil; raw = nil; error = nil } }
                else if raw != nil && !importText { Button("Try again") { parse() } }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let value = preview {
                    Button(existing == nil ? "Import table" : "Add version") { confirm(value) }
                        .buttonStyle(.borderedProminent).disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                } else if importText {
                    Button("Preview") { raw = Data(paste.utf8); parse() }.buttonStyle(.borderedProminent).disabled(paste.isEmpty)
                }
            }.disabled(busy)
        }.padding(20).frame(width: 538, height: 485).background(.canvas).foregroundStyle(.ink).tint(.brand)
            .interactiveDismissDisabled(busy)
            .onChange(of: separator) { if raw != nil && !busy { parse() } }
            .onChange(of: importText) { raw = nil; error = nil }
            .onAppear { if raw != nil && preview == nil { parse() } }
    }

    private func review(_ value: Preview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let old = value.before, let next = value.after {
                    Text(next.query.title).font(.headline).lineLimit(2)
                    TableComparison(prior: old, next: next, changes: value.changes)
                }
                HStack {
                    Text("First rows").font(.headline)
                    Spacer()
                    Text("\(value.source.columns.count) columns").foregroundStyle(.mutedInk)
                }
                if value.source.columns.count == 1 {
                    Text("Only one column. Check the separator if you expected more.").font(.callout).foregroundStyle(.amber)
                }
                let columns = TableColumnLayout(value.source, query: value.after?.query)
                ScrollView(.horizontal) {
                    Grid(alignment: .leading, horizontalSpacing: 13, verticalSpacing: 8) {
                        GridRow {
                            ForEach(value.source.columns.indices, id: \.self) { index in
                                columns.header(value.source.columns[index], at: index).font(.callout.weight(.semibold))
                            }
                        }
                        ForEach(Array(value.source.rows.prefix(5).indices), id: \.self) { offset in
                            GridRow {
                                ForEach(value.source.columns.indices, id: \.self) { i in
                                    columns.cell(value.source.rows[offset][i], at: i).font(.callout)
                                }
                            }
                        }
                    }.padding(.bottom, 4)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
        }.background(.paper, in: RoundedRectangle(cornerRadius: 12))
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = "Preview"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if url.pathExtension.lowercased() == "tsv" { separator = .tab }
        busy = true
        raw = nil
        Task { @MainActor in
            do {
                raw = try await Task.detached(priority: .userInitiated) { try TableSource.read(url) }.value
                parse()
            } catch { self.error = error.localizedDescription; busy = false }
        }
    }
    private func parse() {
        guard let raw else { return }
        let service = TableService(database: model.db)
        let delimiter = separator
        preview = nil
        error = nil
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                preview = try await Task.detached(priority: .userInitiated) { () throws -> Preview in
                    let source = try TableSource(data: raw, separator: delimiter)
                    if let existing {
                        _ = try existing.appending(source)
                        let query = question ?? TableQuery(group: source.columns[0])
                        let old = try TableReport(source: service.load(existing.current), query: query)
                        let next = try TableReport(source: source, query: query)
                        return try Preview(source: source, before: old, after: next, changes: next.changes(from: old))
                    }
                    return Preview(source: source, before: nil, after: nil, changes: [])
                }.value
            } catch { self.error = error.localizedDescription }
        }
    }
    private func confirm(_ value: Preview) {
        guard model.enabled(.tables), !busy else { return }
        let service = TableService(database: model.db), title = name
        busy = true
        Task { @MainActor in
            defer { busy = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try service.store(value.source, name: title, appendingTo: existing)
                }.value
                model.reload()
                onSave(result.id)
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}

struct TableComparison: View {
    let prior: TableReport
    let next: TableReport
    let changes: [TableReport.Shift]
    var body: some View {
        Grid(alignment: .trailingFirstTextBaseline, horizontalSpacing: 16, verticalSpacing: 8) {
            GridRow {
                Text("Measure").frame(maxWidth: .infinity, alignment: .leading).gridColumnAlignment(.leading)
                Text("Before").foregroundStyle(.mutedInk)
                Text("After").foregroundStyle(.tide)
            }.font(.callout.weight(.semibold))
            values("Result", prior.total.map(TableReport.string) ?? "No value",
                   next.total.map(TableReport.string) ?? "No value").fontWeight(.semibold)
            values("Contributing rows", prior.included.count.formatted(), next.included.count.formatted())
            if !prior.excluded.isEmpty || !next.excluded.isEmpty {
                values("Excluded rows", prior.excluded.count.formatted(), next.excluded.count.formatted())
                    .foregroundStyle(.amber)
            }
            Divider().gridCellUnsizedAxes(.horizontal)
            Text(changes.isEmpty ? "Group values are unchanged" : "\(changes.count) changed groups")
                .font(.headline).frame(maxWidth: .infinity, alignment: .leading)
            ForEach(changes.prefix(20)) { change in
                values(change.key, change.before.map(TableReport.string) ?? "New",
                       change.after.map(TableReport.string) ?? "Removed")
            }
            if changes.count > 20 {
                Text("Showing the first 20 groups by name.").foregroundStyle(.mutedInk)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.font(.callout).monospacedDigit()
    }

    private func values(_ name: String, _ before: String, _ after: String) -> some View {
        GridRow {
            Text(verbatim: name).lineLimit(2).help(name)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(verbatim: before).foregroundStyle(.mutedInk).lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 62, alignment: .trailing).help(before)
            Text(verbatim: after).fontWeight(.medium).lineLimit(1).minimumScaleFactor(0.7)
                .frame(minWidth: 62, alignment: .trailing).help(after)
        }.accessibilityElement(children: .ignore)
            .accessibilityLabel("\(name), before \(before), after \(after)")
    }
}
