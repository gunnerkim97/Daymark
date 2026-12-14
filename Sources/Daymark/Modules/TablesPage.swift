import SwiftUI
import DaymarkCore

struct TablesPage: View {
    @EnvironmentObject private var model: Workspace
    @State private var selected: UUID?
    @State private var creating = false

    var body: some View {
        let books = model.items(TableWorkbook.self)
        let book = books.first { $0.id == selected } ?? books.first
        VStack(alignment: .leading, spacing: 12) {
            if let book {
                TableAnalysis(book: book, all: books, change: { selected = $0 }, create: { creating = true })
                    .id(book.id)
            } else {
                VStack(spacing: 15) {
                    Image(systemName: "tablecells").font(.system(size: 36)).foregroundStyle(.tide)
                    Text("Find the rows behind a number").font(.title3.weight(.semibold))
                    Text("Choose a CSV or paste a table. Group and filter values, then open any bar to see the rows it represents.")
                        .foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(maxWidth: 350)
                    Button("Import table…", systemImage: "plus") { creating = true }.buttonStyle(.borderedProminent)
                }.frame(maxWidth: .infinity).padding(.vertical, 46).panel()
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onChange(of: model.pageVisit, initial: true) { _, visit in selected = visit.location.id }
            .sheet(isPresented: $creating) { TableImport { selected = $0 } }
    }
}

private struct TableAnalysis: View {
    @EnvironmentObject private var model: Workspace
    let book: TableWorkbook
    let all: [TableWorkbook]
    let change: (UUID) -> Void
    let create: () -> Void
    @State private var query: TableQuery
    @State private var revision: UUID
    @State private var result: TableReport?
    @State private var source: TableSource?
    @State private var pending = false
    @State private var error: String?
    @State private var group: String?
    @State private var pin: UUID?
    @State private var addVersion = false
    @State private var pinning = false
    @State private var sharing: TableFinding?
    @State private var compare = false
    @State private var deleting = false
    @State private var remove: TableFinding?

    init(book: TableWorkbook, all: [TableWorkbook], change: @escaping (UUID) -> Void, create: @escaping () -> Void) {
        self.book = book
        self.all = all
        self.change = change
        self.create = create
        _revision = State(initialValue: book.current.id)
        _query = State(initialValue: .init(group: book.current.columns.first ?? ""))
    }

    private struct Request: Equatable {
        let query: TableQuery
        let revision: UUID
    }

    private var version: TableRevision { book.all.first { $0.id == revision } ?? book.current }
    private var request: Request { Request(query: query, revision: version.id) }
    private var finding: TableFinding? { book.findings.first { $0.id == pin } }
    private var question: Binding<TableQuery> {
        Binding(get: { query }, set: { value in
            if query != value { query = value; group = nil; pin = nil }
        })
    }
    private var value: TableReport? {
        guard result?.query == query && result?.sourceID == version.id else { return nil }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            toolbar
            PageScroll {
                VStack(alignment: .leading, spacing: 13) {
                    metadata
                    TableQuestion(columns: version.columns, query: question)
                    if let finding { banner(finding) }
                    if let value, let source, value.sourceID == source.id {
                        TablePlot(report: value, selected: $group)
                        TableRows(source: source, report: value, group: group).id(queryKey(value))
                    } else if let error {
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.coral)
                            .fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading).panel()
                    } else { ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding() }
                }.padding(.bottom, 18)
            }
        }
        .task(id: request) { await calculate(version, spec: query) }
        .onChange(of: model.pageVisit, initial: true) { _, visit in
            let state = visit.location
            if state.id == book.id, case .tableFinding(let id, let key) = state.section,
               let value = book.findings.first(where: { $0.id == id }) {
                load(value, key: key)
            }
        }
        .sheet(isPresented: $addVersion) {
            TableImport(existing: book, question: query) { _ in
                if let copy = model.item(TableWorkbook.self, id: book.id) { select(copy.current.id) }
            }
        }
        .sheet(isPresented: $pinning) {
            if let value {
                TableFindingSheet(book: book, report: value, selected: group) { pin = $0 }
            }
        }
        .sheet(item: $sharing) { snapshot in TableShareSheet(book: book, finding: snapshot) }
        .confirmationDialog("Delete this table?", isPresented: $deleting) {
            Button("Delete table", role: .destructive) {
                do { try TableService(database: model.db).delete(book); model.reload() }
                catch { model.report(error) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Delete “\(book.title)” with all imported versions and findings? Library notes and original files stay in place. This cannot be undone.")
        }
        .confirmationDialog("Remove finding?", isPresented: Binding(get: { remove != nil }, set: { if !$0 { remove = nil } }), presenting: remove) { snapshot in
            Button("Remove finding", role: .destructive) { update(book.removing(snapshot.id)); pin = nil }
            Button("Cancel", role: .cancel) {}
        } message: { snapshot in
            Text("Remove “\(snapshot.title)” and revoke any table tool access to this finding? Library notes stay in place.")
        }
    }

    private func queryKey(_ report: TableReport) -> String {
        let id = (try? Database.encoder().encode(report.query))?.base64EncodedString() ?? ""
        return report.sourceID.uuidString + id
    }

    private var toolbar: some View {
        ModuleToolbar {
            Picker("Table", selection: Binding(get: { book.id }, set: change)) {
                ForEach(all) { item in Text(item.title).lineLimit(1).tag(item.id) }
            }.labelsHidden().frame(maxWidth: 188, alignment: .leading)
            if !book.findings.isEmpty {
                Menu("Findings (\(book.findings.count))") {
                    ForEach(book.findings) { item in
                        Button(item.title) { load(item, key: item.group) }
                    }
                }.fixedSize()
            }
            Spacer(minLength: 3)
            Button("Pin finding…", systemImage: "pin") { pinning = true }
                .disabled(value?.total == nil || pending).buttonStyle(.borderedProminent)
            Menu {
                Button("Import table…", systemImage: "plus", action: create)
                if model.enabled(.transforms) {
                    Button("Transform all rows…", systemImage: ModuleID.transforms.symbol) {
                        model.go(.transforms, section: .transformTable(book.id, version.id))
                    }.disabled(source?.id != version.id || pending)
                }
                Button("Add version…", systemImage: "square.on.square") { addVersion = true }
                    .disabled(value == nil)
                Divider()
                Button("Delete table…", systemImage: "trash", role: .destructive) { deleting = true }
            } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).fixedSize().accessibilityLabel("Table options")
        }
    }
    private var metadata: some View {
        HStack(spacing: 9) {
            if book.all.count > 1 {
                Picker("Version", selection: Binding(get: { version.id }, set: { select($0) })) {
                    ForEach(Array(book.all.enumerated().reversed()), id: \.element.id) { index, item in
                        Text(item.id == book.current.id ? "Version \(index+1) (latest)" : "Version \(index+1)").tag(item.id)
                    }
                }.labelsHidden().fixedSize()
            }
            InfoTag("\(version.rows) rows", symbol: "tablecells", color: .tide)
            InfoTag("\(version.columns.count) columns", color: .mutedInk)
            if let value, !value.excluded.isEmpty {
                InfoTag("\(value.excluded.count) excluded", symbol: "exclamationmark.circle", color: .amber)
            }
            Spacer(minLength: 1)
            if book.all.count == 1 {
                Button("Add version…") { addVersion = true }.disabled(value == nil).controlSize(.small)
            }
        }
    }

    private func banner(_ snapshot: TableFinding) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 9) {
                Image(systemName: "pin.fill").foregroundStyle(.tide)
                Text(snapshot.title).font(.headline).lineLimit(1).help(snapshot.title)
                Spacer()
                Text(snapshot.total).font(.headline).monospacedDigit()
                if snapshot.shared { InfoTag("Shared", color: .amber, dense: true) }
                Menu {
                    if let id = snapshot.noteID, model.enabled(.library), model.item(Note.self, id: id) != nil {
                        Button("Open Library note") { model.go(.library, id: id) }
                    }
                    if snapshot.shared {
                        Button("Revoke table tool access") {
                            do { update(try book.sharing(snapshot.id, allowed: false)) }
                            catch { model.report(error) }
                        }
                    } else {
                        Button("Share with table tools…") { sharing = snapshot }
                    }
                    Divider()
                    Button("Remove finding…", role: .destructive) { remove = snapshot }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize()
                    .accessibilityLabel("Finding options")
            }
            if snapshot.sourceID != book.current.id {
                HStack {
                    Text("This finding uses an earlier version.").foregroundStyle(.mutedInk)
                    Spacer()
                    Button("Compare with latest") { compare.toggle() }.controlSize(.small)
                }
                if compare, let value { TableChanges(previous: value, latest: book.current).id(snapshot.id) }
            }
        }.panel(padding: 13)
    }

    private func load(_ item: TableFinding, key: String?) {
        revision = item.sourceID
        pin = item.id
        query = item.query
        group = key
        compare = false
    }
    private func select(_ id: UUID) { revision = id; pin = nil; group = nil; compare = false }
    private func update(_ next: TableWorkbook) {
        do { try TableService(database: model.db).update(book, to: next); model.reload() }
        catch { model.report(error) }
    }

    private func calculate(_ version: TableRevision, spec: TableQuery) async {
        let service = TableService(database: model.db)
        pending = true
        error = nil
        let cached = source?.id == version.id ? source : nil
        do {
            if cached != nil { try await Task.sleep(for: .milliseconds(125)) }
            let job = Task.detached(priority: .userInitiated) { () throws -> (TableSource, TableReport) in
                let data = try cached ?? service.load(version)
                return try (data, TableReport(source: data, query: spec))
            }
            let update = try await withTaskCancellationHandler(operation: { try await job.value }, onCancel: { job.cancel() })
            guard !Task.isCancelled else { return }
            source = update.0
            result = update.1
        } catch {
            guard !Task.isCancelled else { return }
            self.error = error.localizedDescription
            result = nil
        }
        pending = false
    }
}

private struct TableChanges: View {
    let previous: TableReport
    let latest: TableRevision
    @State private var next: TableReport?
    @State private var changes = [TableReport.Shift]()
    @State private var error: String?
    @EnvironmentObject private var model: Workspace
    var body: some View {
        Group {
            if let next { TableComparison(prior: previous, next: next, changes: changes) }
            else if let error { Text(error).foregroundStyle(.coral) }
            else { ProgressView().controlSize(.small) }
        }.task(id: latest.id) {
            let service = TableService(database: model.db)
            do {
                let result = try await Task.detached {
                    let latest = try TableReport(source: service.load(self.latest), query: previous.query)
                    return try (latest, latest.changes(from: previous))
                }.value
                if !Task.isCancelled { next = result.0; changes = result.1 }
            } catch { self.error = error.localizedDescription }
        }
    }
}
