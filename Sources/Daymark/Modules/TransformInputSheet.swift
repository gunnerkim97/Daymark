import SwiftUI
import UniformTypeIdentifiers
import DaymarkCore

struct TransformInputSheet: View {
    let request: TransformRequest
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var mode: Mode
    @State private var separator: TableSource.Separator
    @State private var file: URL?
    @State private var table: UUID?
    @State private var revision: UUID?
    @State private var reading = false
    @State private var columnPage = 0
    @State private var preview: TransformInput?
    @State private var issue: String?
    @State private var replacements = [String: String]()
    @State private var work: Task<Void, Never>?
    @FocusState private var focus: Bool

    private enum Mode: String, Hashable { case current = "Current", paste = "Paste", file = "File", table = "Table Lab" }

    init(_ initial: TransformRequest) {
        request = initial
        _text = State(initialValue: initial.selection ?? "")
        _mode = State(initialValue: initial.table == nil ? .paste : .table)
        _table = State(initialValue: initial.table?.id)
        _revision = State(initialValue: initial.revision?.id)
        _separator = State(initialValue: initial.selection.map(Self.guess) ?? .tab)
    }

    private static func guess(_ raw: String) -> TableSource.Separator {
        let first = raw.prefix(8192).prefix { !$0.isNewline }
        if first.contains("\t") { return .tab }
        if !first.contains(","), first.contains(";") { return .semicolon }
        return .comma
    }

    private var books: [TableWorkbook] { model.enabled(.tables) ? model.items(TableWorkbook.self) : [] }
    private var selectedBook: TableWorkbook? {
        if let table { return books.first { $0.id == table } }
        return books.first
    }
    private var version: TableRevision? {
        if let revision { return selectedBook?.all.first(where: { $0.id == revision }) }
        return selectedBook?.current
    }
    private var ready: Bool {
        guard !reading else { return false }
        switch mode {
        case .current: return model.transformSession.input != nil
        case .paste: return !text.isEmpty && text.utf8.count <= TableSource.byteLimit
        case .file: return file != nil
        case .table: return version != nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(request.rule == nil ? "Choose your rows" : "Use a saved rule").font(.title3.weight(.semibold))
                Spacer(minLength: 8)
                if let rule = request.rule { InfoTag(rule.name, symbol: "wand.and.rays", color: .iris).help(rule.name) }
            }
            if let rule = request.rule {
                ScrollView(.horizontal) {
                    TransformTokens(pattern: rule.pattern).fixedSize().padding(.bottom, 4)
                }.frame(height: 33)
            }
            if let preview { review(preview) } else { picker }
            if let issue { Text(issue).font(.callout).foregroundStyle(.coral).lineLimit(3).help(issue) }
            else if mode == .current {
                Text("Applying a new rule keeps the current rows and their one-time edits.")
                    .font(.callout).foregroundStyle(.mutedInk)
            } else if model.transformSession.input != nil {
                Text("Continuing will replace the current session, including any one-time edits.")
                    .font(.callout).foregroundStyle(.amber)
            } else {
                Text("Input and one-time edits stay in memory until cleared or you quit Daymark.")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            HStack {
                if preview != nil {
                    Button("Back", systemImage: "chevron.left") { preview = nil; columnPage = 0; replacements = [:]; issue = nil }
                } else if reading { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { work?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                if let preview {
                    Button(request.rule == nil ? "Use rows" : "Apply rule") { accept(preview) }
                        .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                        .disabled(!missing(preview).allSatisfy { replacements[$0] != nil })
                } else {
                    Button("Preview") { read() }.keyboardShortcut(.return, modifiers: .command)
                        .buttonStyle(.borderedProminent).disabled(!ready)
                }
            }
        }.padding(20).frame(width: 532, height: 498).foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onAppear {
                if request.selection != nil || request.table != nil { read() }
                else { focus = true }
            }
            .onDisappear { work?.cancel() }
            .onChange(of: model.prefs.disabled) { _, disabled in
                if disabled.contains(.transforms) || (mode == .table && disabled.contains(.tables)) {
                    work?.cancel()
                    dismiss()
                }
            }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker("From", selection: $mode) {
                    if request.rule != nil && model.transformSession.input != nil {
                        Text(Mode.current.rawValue).tag(Mode.current)
                    }
                    Text(Mode.paste.rawValue).tag(Mode.paste)
                    Text(Mode.file.rawValue).tag(Mode.file)
                    if model.enabled(.tables) { Text(Mode.table.rawValue).tag(Mode.table) }
                }.pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                if mode == .paste || mode == .file {
                    Picker("Separator", selection: $separator) {
                        ForEach(TableSource.Separator.allCases, id: \.self) { separator in
                            Text(separator.title).tag(separator)
                        }
                    }.frame(maxWidth: 184)
                }
            }
            switch mode {
            case .current:
                VStack(spacing: 10) {
                    Image(systemName: "tablecells").font(.title2).foregroundStyle(.iris)
                    Text(model.transformSession.input?.title ?? "No active table").font(.headline).lineLimit(2)
                    Text("Preview the same input with this saved rule.").foregroundStyle(.mutedInk)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            case .paste:
                Text("Include the heading row. Each column needs a different name.").font(.callout).foregroundStyle(.mutedInk)
                TextEditor(text: $text).focused($focus).font(.system(size: 12.5, design: .monospaced))
                    .disableAutocorrection(true).scrollContentBackground(.hidden)
                    .accessibilityLabel("Delimited data with headings")
                    .panel(padding: 10)
                    .onChange(of: text) { old, new in
                        if old.isEmpty && new.contains(where: \.isNewline) { separator = Self.guess(new) }
                        issue = new.utf8.count > TableSource.byteLimit ? "Keep the selection under 3 MB." : nil
                    }
            case .file:
                VStack(spacing: 10) {
                    Image(systemName: "doc.text").font(.title2).foregroundStyle(.iris)
                    Text(file?.lastPathComponent ?? "Choose a CSV or TSV file").font(.headline).lineLimit(2)
                    Text("UTF-8 text with a header, up to 3 MB.").font(.callout).foregroundStyle(.mutedInk)
                    Button(file == nil ? "Choose file…" : "Change file…") { openFile() }
                }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
            case .table:
                if books.isEmpty {
                    EmptyPanel("No tables yet", symbol: "tablecells", message: "Paste rows or open a file here. You can also import a table in Table Lab.").panel()
                } else {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("Table", selection: Binding(get: { selectedBook?.id }, set: { table = $0; revision = nil })) {
                            if selectedBook == nil { Text("Choose a table").tag(nil as UUID?) }
                            ForEach(books) { book in Text(book.title).tag(Optional(book.id)) }
                        }
                        if let book = selectedBook {
                            Picker("Version", selection: Binding(get: { version?.id }, set: { revision = $0 })) {
                                if version == nil { Text("Choose a version").tag(nil as UUID?) }
                                ForEach(Array(book.all.enumerated()), id: \.element.id) { i, item in
                                    Text("Version \(i + 1)    \(item.added.formatted(date: .abbreviated, time: .shortened))").tag(Optional(item.id))
                                }
                            }
                        }
                        Divider()
                        Text("Use every row from this saved version, including rows outside the chart’s current filter. The table stays unchanged.")
                            .lineSpacing(2).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading).panel()
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).disabled(reading)
            .onChange(of: mode) { issue = nil }
    }

    private func missing(_ input: TransformInput) -> [String] {
        let names = request.rule?.pattern.fields.map(\.column) ?? []
        return Set(names).subtracting(input.source.columns).sorted()
    }

    private func review(_ input: TransformInput) -> some View {
        let source = input.source
        let unknown = missing(input)
        return VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(input.title).font(.headline).lineLimit(1).help(input.title)
                Spacer(minLength: 4)
                InfoTag(source.rows.count == 1 ? "1 row" : "\(source.rows.count) rows", color: .tide).fixedSize()
                InfoTag(source.columns.count == 1 ? "1 column" : "\(source.columns.count) columns", color: .iris).fixedSize()
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !unknown.isEmpty {
                        Label("Choose a replacement for each missing heading", systemImage: "exclamationmark.circle")
                            .foregroundStyle(.amber).font(.headline)
                        ForEach(unknown, id: \.self) { column in
                            HStack {
                                Text(verbatim: column).lineLimit(1).help(column)
                                Spacer()
                                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                                Picker("Use instead of \(column)", selection: Binding(get: { replacements[column] }, set: { replacements[column] = $0 })) {
                                    Text("Choose a column").tag(nil as String?)
                                    ForEach(source.columns, id: \.self) { name in Text(verbatim: name).tag(Optional(name)) }
                                }.labelsHidden().frame(width: 199)
                            }
                        }
                        Text("These replacements apply only to this session.").font(.callout).foregroundStyle(.mutedInk)
                        Divider()
                    }
                    HStack {
                        Text("Preview").font(.headline)
                        Spacer()
                        if source.columns.count > 4 {
                            Text("Columns").font(.callout).foregroundStyle(.mutedInk)
                            TransformPager(page: $columnPage, count: source.columns.count, size: 4)
                        }
                    }
                    HStack(alignment: .top, spacing: 12) {
                        ForEach(source.columns.indices.dropFirst(columnPage * 4).prefix(4), id: \.self) { column in
                            VStack(alignment: .leading, spacing: 8) {
                                Text(verbatim: source.columns[column]).fontWeight(.medium).foregroundStyle(.mutedInk)
                                    .lineLimit(1).help(source.columns[column])
                                ForEach(source.rows.prefix(5).indices, id: \.self) { index in
                                    let value = source.rows[index][column]
                                    Text(verbatim: value.isEmpty ? "—" : String(value.prefix(100)))
                                        .monospacedDigit().lineLimit(1).help(String(value.prefix(500)))
                                }
                            }.frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }.padding(.bottom, 5)
                }.padding(.trailing, 5)
            }.panel(padding: 12)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func openFile() {
        guard !model.isPreview else { return }
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.commaSeparatedText, .tabSeparatedText, .plainText]
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return }
        file = url
        separator = url.pathExtension.lowercased() == "tsv" ? .tab : .comma
        issue = nil
    }

    private func read() {
        guard ready else {
            if mode == .table { issue = "This table version is unavailable. Choose another source." }
            return
        }
        issue = nil
        if mode == .current {
            preview = model.transformSession.input
            return
        }
        reading = true
        let mode = mode, raw = text, file = file, separator = separator
        let version = version, book = selectedBook, db = model.db
        let fromSelection = request.selection == raw
        work = Task {
            defer { reading = false }
            do {
                let worker = Task.detached(priority: .userInitiated) { () throws -> TransformInput in
                    switch mode {
                    case .current: throw DaymarkError("The current input is unavailable.")
                    case .paste:
                        return TransformInput(source: try TableSource(data: Data(raw.utf8), separator: separator),
                                              title: fromSelection ? "Selection" : "Pasted rows")
                    case .file:
                        guard let file else { throw DaymarkError("Choose a local file.") }
                        return TransformInput(source: try TableSource(data: TableSource.read(file), separator: separator),
                                              title: file.lastPathComponent)
                    case .table:
                        guard let book, let version, let position = book.all.firstIndex(of: version),
                              let current = try db.get(TableWorkbook.self, id: book.id), current.all.contains(version) else {
                            throw DaymarkError("This table version changed or is no longer available.")
                        }
                        return TransformInput(source: try TableService(database: db).load(version),
                                              title: "\(book.title)  v\(position + 1)", tableID: book.id)
                    }
                }
                let input = try await withTaskCancellationHandler { try await worker.value } onCancel: { worker.cancel() }
                guard !Task.isCancelled, model.enabled(.transforms), mode != .table || model.enabled(.tables) else { return }
                preview = input
            } catch { if !Task.isCancelled { issue = error.localizedDescription } }
        }
    }

    private func accept(_ input: TransformInput) {
        guard model.enabled(.transforms), input.tableID == nil || model.enabled(.tables) else { return }
        if let bookID = input.tableID {
            guard let live = try? model.db.get(TableWorkbook.self, id: bookID),
                  let version = live.all.first(where: { $0.id == input.source.id }),
                  TableRevision(input.source, now: version.added) == version else {
                issue = "The selected table is no longer available. Choose another source."
                return
            }
        }
        var pattern = request.rule?.pattern
        if let rule = request.rule {
            guard let live = try? model.db.get(TransformRule.self, id: rule.id), live.pattern == rule.pattern else {
                issue = "The saved rule changed. Open it again."
                return
            }
            pattern?.fields = rule.pattern.fields.map { field in
                var copy = field
                copy.column = replacements[field.column] ?? field.column
                return copy
            }
        }
        dismiss()
        if mode == .current, let pattern, model.transformSession.input?.source.id == input.source.id {
            model.transformSession.request = nil
            model.transformSession.resetExample()
            model.transformSession.use(pattern)
        } else { model.transformSession.load(input, applying: pattern) }
    }
}
