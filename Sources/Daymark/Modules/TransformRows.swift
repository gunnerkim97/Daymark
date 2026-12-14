import SwiftUI
import DaymarkCore

struct TransformSourceRows: View {
    @ObservedObject var session: TransformSession
    let source: TableSource
    let width: CGFloat
    @State private var page = 0
    private let size = 10

    var body: some View {
        let columns = min(max(1, Int((width - 156) / 130)), source.columns.count)
        let visible = source.rows.indices.dropFirst(page * size).prefix(size)
        return VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Source rows").font(.system(size: 15, weight: .semibold))
                if columns < source.columns.count {
                    let hidden = source.columns.count - columns
                    InfoTag(hidden == 1 ? "+1 column" : "+\(hidden) columns", color: .mutedInk, dense: true)
                }
                Spacer()
                TransformPager(page: $page, count: source.rows.count, size: size)
            }
            Text("Select a record to start a new example. The header counts as record 1.")
                .font(.callout).foregroundStyle(.mutedInk)
            HStack(spacing: 12) {
                Text("Record").frame(width: 53, alignment: .leading)
                ForEach(source.columns.prefix(columns), id: \.self) { label in
                    Text(verbatim: label).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(label)
                }
                Color.clear.frame(width: 18, height: 1)
            }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk).padding(.horizontal, 10)
            VStack(spacing: 2) {
                ForEach(visible, id: \.self) { index in
                    let active = index + 2 == session.record
                    Button {
                        if !active { session.resetExample(record: index + 2) }
                    } label: {
                        HStack(spacing: 12) {
                            Text(verbatim: "\(index + 2)").monospacedDigit().foregroundStyle(active ? Color.brand : .mutedInk)
                                .frame(width: 53, alignment: .leading)
                            ForEach(0..<columns, id: \.self) { column in
                                let value = source.rows[index][column]
                                Text(verbatim: value.isEmpty ? "—" : String(value.prefix(160))).lineLimit(1)
                                    .monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
                                    .help(String(value.prefix(512)))
                            }
                            Image(systemName: active ? "checkmark.circle.fill" : "chevron.up.circle")
                                .foregroundStyle(active ? Color.brand : .mutedInk).frame(width: 18)
                        }.frame(height: 33).padding(.horizontal, 10)
                            .background(active ? Color.brand.opacity(0.09) : index.isMultiple(of: 2) ? .canvas : .clear,
                                        in: RoundedRectangle(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityHint("Use as the example record")
                        .accessibilityAddTraits(active ? .isSelected : [])
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }
}

struct TransformPager: View {
    @Binding var page: Int
    let count: Int
    let size: Int
    var body: some View {
        if count > size {
            HStack(spacing: 6) {
                IconButton("Previous records", "chevron.left") { page = max(0, page - 1) }.disabled(page == 0)
                Text("\(page + 1) / \((count + size - 1) / size)").font(.callout).monospacedDigit().fixedSize()
                IconButton("Next records", "chevron.right") { page += 1 }.disabled((page + 1) * size >= count)
            }.fixedSize()
        }
    }
}

struct TransformResults: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var session: TransformSession
    let source: TableSource
    let result: TransformResult
    let pattern: TransformPattern
    let width: CGFloat
    var testingPasteboard: NSPasteboard?
    @State private var taskInput: TransformTaskRequest?
    @State private var editing: TransformResult.Row?
    @State private var filter = Selection.all
    @State private var page = 0
    @State private var export = false
    @State private var writing = false
    @State private var query = ""
    private let size = 10

    enum Selection: String, CaseIterable, Hashable {
        case all = "All", caution = "Check", duplicate = "Repeated", corrected = "Edited"
    }

    private func count(_ scope: Selection) -> Int {
        switch scope {
        case .all: return result.rows.count
        case .caution: return result.warnings
        case .duplicate: return result.duplicates
        case .corrected: return result.corrections
        }
    }

    private var matching: [TransformResult.Row] {
        if filter == .all, query.isEmpty { return result.rows }
        return result.rows.filter { item in
            let matches: Bool
            switch filter {
            case .all: matches = true
            case .caution: matches = item.caution != nil
            case .duplicate: matches = item.duplicate
            case .corrected: matches = item.corrected
            }
            guard matches else { return false }
            return query.isEmpty || item.value?.localizedCaseInsensitiveContains(query) == true || String(item.record) == query
        }
    }

    var body: some View {
        let rows = matching
        let available = max(1, Int((width - 391) / 129))
        let names = pattern.fields.map(\.column).reduce(into: [String]()) { list, name in
            if !list.contains(name) { list.append(name) }
        }
        let indices = names.prefix(available).compactMap { source.columns.firstIndex(of: $0) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Text("Results").font(.system(size: 15, weight: .semibold))
                TextField("Find result or record", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 224)
                Spacer(minLength: 0)
                if writing { ProgressView().controlSize(.small) }
                Button("Export…", systemImage: "square.and.arrow.up") { export = true }.fixedSize()
                Button("Copy column", systemImage: "doc.on.doc") { copy() }
                    .buttonStyle(TransformAction()).fixedSize().disabled(result.warnings > 0 || writing)
                    .help("Copy the full result column in its original order, without a header")
            }
            if result.warnings > 0 {
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.amber)
                    Text("Check highlighted records to enable copying and CSV. JSON preserves every record and its review status.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
            }
            HStack {
                TagFlow(gap: 6) {
                    ForEach(Selection.allCases, id: \.self) { option in
                        let value = count(option)
                        if value > 0 || option == filter {
                            Button {
                                filter = option
                                page = 0
                            } label: {
                                HStack(spacing: 5) {
                                    Text(option.rawValue)
                                    Text(value.formatted()).monospacedDigit()
                                }.font(.system(size: 12, weight: option == filter ? .semibold : .medium))
                                    .foregroundStyle(option == filter ? Color.brand : option == .caution ? .amber : .mutedInk)
                                    .padding(.horizontal, 9).frame(height: 27)
                                    .background(option == filter ? Color.brand.opacity(0.10) : .canvas,
                                                in: RoundedRectangle(cornerRadius: 7))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).accessibilityAddTraits(filter == option ? .isSelected : [])
                        }
                    }
                }
                Spacer(minLength: 5)
                if model.enabled(.tasks) {
                    Button("Review tasks…", systemImage: "checklist") {
                        taskInput = TransformTaskRequest(rows: rows, total: result.rows.count)
                    }.controlSize(.small).fixedSize().disabled(!rows.contains { $0.caution == nil })
                        .help("Use matching results as literal task titles. Highlighted records stay out.")
                }
                TransformPager(page: $page, count: rows.count, size: size)
            }
            if !query.isEmpty || filter != .all {
                let prefix = model.enabled(.tasks) ? "Tasks use this selection. " : ""
                Label(prefix + "Copy and export include all \(result.rows.count) records.", systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            if rows.isEmpty {
                HStack {
                    Text("No matching records").foregroundStyle(.mutedInk)
                    Button("Show all") { page = 0; filter = .all; query = "" }
                }.padding(.vertical, 18)
            } else {
                TransformGrid(source: source, indices: indices, omitted: names.count - indices.count,
                              rows: Array(rows.dropFirst(page * size).prefix(size))) { editing = $0 }
                Text("Select any record to inspect the original fields or fix just this result. The header is record 1.")
                    .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
            .onChange(of: query) { page = 0 }
            .onChange(of: rows.count) { _, count in page = min(page, max(0, (count - 1) / size)) }
            .sheet(item: $editing) { item in
                TransformCorrection(session: session, source: source, item: item, pattern: pattern)
            }
            .sheet(isPresented: $export) { TransformExport(result: result) }
            .sheet(item: $taskInput) { TransformTasks(request: $0) }
    }

    private func copy() {
        guard !writing, result.warnings == 0, model.enabled(.transforms) else { return }
        let board: NSPasteboard
        if model.isPreview {
            guard let testingPasteboard, testingPasteboard.name != .general else { return }
            board = testingPasteboard
        } else { board = .general }
        writing = true
        let sourceID = source.id, changes = session.correction
        Task {
            defer { writing = false }
            do {
                let values = result
                let bytes = try await Task.detached(priority: .userInitiated) { try values.encode(.clipboard) }.value
                guard model.enabled(.transforms), session.input?.source.id == sourceID, session.pattern == pattern,
                      session.correction == changes, !session.working else {
                    throw DaymarkError("Your results changed. Review the column before copying.")
                }
                try TransformExchange.put(bytes, on: board)
                model.toast("Copied \(result.rows.count) results. Use Text format in spreadsheets.")
            } catch { model.report(error) }
        }
    }
}

private struct TransformGrid: View {
    let source: TableSource
    let indices: [Int]
    let omitted: Int
    let rows: [TransformResult.Row]
    let open: (TransformResult.Row) -> Void

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 11) {
                Text("Record").frame(width: 49, alignment: .leading)
                ForEach(indices, id: \.self) { index in
                    HStack(spacing: 4) {
                        Text(verbatim: source.columns[index]).lineLimit(1).help(source.columns[index])
                        if index == indices.last, omitted > 0 {
                            Text("+\(omitted)").font(.caption).fixedSize().help("Open the record to inspect the remaining fields")
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                Image(systemName: "arrow.right").frame(width: 12)
                Text("Result").frame(minWidth: 115, maxWidth: .infinity, alignment: .leading)
                Text("Review").frame(width: 99, alignment: .leading)
                Color.clear.frame(width: 14, height: 1)
            }.font(.callout.weight(.medium)).foregroundStyle(.mutedInk)
                .padding(.horizontal, 9).frame(height: 26)
            ForEach(rows) { item in
                Button { open(item) } label: {
                    HStack(spacing: 11) {
                        Text(verbatim: "\(item.record)").monospacedDigit().foregroundStyle(.mutedInk)
                            .frame(width: 49, alignment: .leading)
                        ForEach(indices, id: \.self) { index in
                            let raw = source.rows[item.record - 2][index]
                            Text(verbatim: raw.isEmpty ? "—" : String(raw.prefix(128)))
                                .foregroundStyle(.mutedInk).monospacedDigit().lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .help(String(raw.prefix(500)))
                        }
                        Image(systemName: "arrow.right").font(.system(size: 10)).frame(width: 12).foregroundStyle(.mutedInk)
                        Text(verbatim: item.value.map { String($0.prefix(160)) } ?? "—").monospacedDigit().fontWeight(.semibold)
                            .lineLimit(1).frame(minWidth: 115, maxWidth: .infinity, alignment: .leading)
                            .help(String((item.value ?? "Missing").prefix(500)))
                        review(item).frame(width: 99, alignment: .leading)
                        Image(systemName: "pencil").foregroundStyle(.mutedInk).frame(width: 14)
                    }.padding(.horizontal, 9).frame(height: 36)
                        .background(item.caution != nil ? Color.amber.opacity(0.065) : item.record.isMultiple(of: 2) ? .canvas : .clear,
                                    in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityHint("Inspect or correct record \(item.record)")
            }
        }
    }

    @ViewBuilder private func review(_ item: TransformResult.Row) -> some View {
        if let caution = item.caution { InfoTag(caution.title, color: .amber, dense: true) }
        else if item.duplicate { InfoTag("Repeated", symbol: "square.on.square", color: .iris, dense: true) }
        else if item.corrected { InfoTag("Edited", symbol: "pencil", color: .tide, dense: true) }
        else { Label("Ready", systemImage: "checkmark").foregroundStyle(.good).font(.callout) }
    }
}
