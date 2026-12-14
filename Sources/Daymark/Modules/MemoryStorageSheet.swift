import SwiftUI
import DaymarkCore

private struct CheckingSavedCopy: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var checkingSavedCopy: Bool {
        get { self[CheckingSavedCopy.self] }
        set { self[CheckingSavedCopy.self] = newValue }
    }
}

struct MemoryStorageSheet: View {
    @EnvironmentObject private var model: Workspace
    let source: MemorySourceKey?
    @State private var items: [MemorySavedCopy]?
    @State private var filter: MemoryCopyKind?
    @State private var offset = 0
    @State private var busy = false
    @State private var failure: String?
    @State private var selection: MemorySavedCopy?
    @State private var inspect: MemoryPanel?
    @State private var revision = 0
    private let page = 12

    var body: some View {
        MemorySheetFrame("Saved copies", busy: busy, error: failure) {
            Text("Memory can keep entries and file copies after you stop indexing them. This list covers every project. Titles and passages stay hidden here.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            if let source {
                Label("Linked to \(source.label.lowercased())", systemImage: "link").fontWeight(.semibold)
                Text(source.id.uuidString).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
            }
            HStack {
                Picker("Filter copies", selection: $filter) {
                    Text("All types").tag(nil as MemoryCopyKind?)
                    ForEach(MemoryCopyKind.allCases) { item in Text(item.rawValue).tag(Optional(item)) }
                }.labelsHidden().fixedSize()
                Spacer()
                if let items { MemoryPager(offset: $offset, rows: items.count, page: page) }
            }

            if let items {
                if items.isEmpty {
                    EmptyPanel("No copies here", symbol: "externaldrive",
                               message: "Only personal entries, corrections, proposals and file copies are listed.")
                        .frame(minHeight: 160)
                } else {
                    ForEach(items.prefix(page)) { item in
                        MemoryStorageRow(item: item, enabled: model.memoryPolicy?.enabled == true,
                                         review: { inspect = .source(item.key) }, remove: { selection = item })
                    }
                }
            } else if failure == nil {
                ProgressView("Checking local copies").frame(maxWidth: .infinity, minHeight: 120)
            }
        }
        .onChange(of: filter) { offset = 0 }
        .task(id: "\(source?.key ?? "")/\(filter?.id ?? "")/\(model.revision)/\(offset)/\(revision)") {
            selection = nil
            items = nil
            failure = nil
            let kind = filter, related = source, index = offset, count = page + 1
            do {
                let result = try await model.memoryJob {
                    try $0.savedCopies(kind: kind, relatedTo: related, limit: count, offset: index)
                }
                items = result
                if result.isEmpty && index > 0 { offset = max(0, index - page) }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
        .sheet(item: $inspect) { panel in MemorySheet(panel: panel).environment(\.checkingSavedCopy, true) }
        .alert("Delete this saved copy?", isPresented: Binding(get: { selection != nil },
                set: { if !$0 { selection = nil } }), presenting: selection) { item in
            Button("Cancel", role: .cancel) {}
            Button("Delete copy", role: .destructive) { remove(item) }
        } message: { item in
            Text("\(item.kind.rawValue)  \(item.key.id.uuidString)\n\nThe copy will be removed from this workspace. Other sources, the original file on disk and earlier backups stay intact. You cannot undo this here.")
        }
    }

    private func remove(_ item: MemorySavedCopy) {
        busy = true
        Task {
            defer { busy = false }
            do {
                try await model.memoryJob { try $0.deleteSavedCopy(item) }
                model.reload()
                revision += 1
                model.toast("Deleted saved copy")
            } catch { failure = error.localizedDescription }
        }
    }
}

struct MemoryStorageRow: View {
    let item: MemorySavedCopy
    let enabled: Bool
    let review: () -> Void
    let remove: () -> Void
    @State private var showIDs = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Text(item.kind.rawValue).fontWeight(.semibold).lineLimit(2)
                Spacer(minLength: 4)
                Text(item.date.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
            }
            HStack {
                InfoTag(String(item.key.id.uuidString.prefix(8)), color: .memoryInk, dense: true)
                if let origin = item.origin { InfoTag(origin.label, symbol: "link", color: .tide, dense: true) }
                Spacer()
                Text(item.bytes.formatted(.byteCount(style: .file))).font(.callout).monospacedDigit()
            }
            HStack(spacing: 10) {
                Button {
                    showIDs.toggle()
                } label: {
                    Label("IDs", systemImage: showIDs ? "chevron.down" : "chevron.right")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showIDs ? "Hide full identifiers" : "Show full identifiers")
                Spacer()
                if enabled {
                    Button("Check source", action: review)
                        .help("Opens the source only if the current settings allow it")
                }
                Button("Delete…", role: .destructive, action: remove)
            }
            if showIDs {
                VStack(alignment: .leading, spacing: 5) {
                    Text(item.key.id.uuidString)
                    if let origin = item.origin {
                        Text("Original").foregroundStyle(.mutedInk)
                        Text(origin.id.uuidString)
                    }
                }
                .textSelection(.enabled).font(.system(.caption, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }.panel()
    }
}
