import SwiftUI
import DaymarkCore

struct MemoryCollectionPane: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @State private var items = [MemoryCollection.Summary]()
    @State private var offset = 0
    @State private var loadID: String?
    @State private var error: String?
    @State private var active: MemoryCollectionSession?
    private let length = 12
    private var enabled: Bool {
        model.enabled(.memory) && model.memoryPolicy?.enabled == true &&
            model.memoryPolicy?.providers.contains(.documents) == true
    }
    private var key: String { "\(desk.project?.uuidString ?? "all")-\(model.revision)-\(offset)" }

    var body: some View {
        Group {
            if !enabled {
                VStack(alignment: .leading, spacing: 11) {
                    Label("Keep a folder up to date", systemImage: "folder").font(.headline)
                    Text("Choose Imported files in Memory settings. You decide which local files to save and when to check them again.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    Button("Memory settings…") { desk.panel = .settings }
                }.frame(maxWidth: .infinity, alignment: .leading).panel()
            } else {
                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Text("Saved folders").font(.headline)
                        Spacer(minLength: 6)
                        if key == loadID { MemoryPager(offset: $offset, rows: items.count, page: length) }
                        Button("New folder…", systemImage: "folder.badge.plus") { open(nil) }
                            .buttonStyle(.borderedProminent)
                    }
                    if let error {
                        MemoryNotice(error)
                    } else if loadID != key {
                        ProgressView().frame(maxWidth: .infinity, minHeight: 135)
                    } else if items.isEmpty {
                        EmptyPanel("Compare a folder as it changes", symbol: "folder",
                                   message: "Save selected notes or code together. Reselect the folder later to see changes by line. Daymark keeps no folder access.")
                            .frame(minHeight: 166)
                    } else {
                        Text("Select the original folder for each comparison. Missing files keep their saved copies.")
                            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        Divider()
                        headings
                        ForEach(items.prefix(length)) { item in
                            folder(item)
                            if item.id != items.prefix(length).last?.id { Divider() }
                        }
                    }
                }.panel()
            }
        }
        .onChange(of: desk.project) { offset = 0 }
        .task(id: key) { await load() }
        .sheet(item: $active) { session in
            MemoryCollectionSheet(session: session).environmentObject(model)
        }
    }

    private var headings: some View {
        HStack(spacing: 10) {
            Text("Folder").frame(maxWidth: .infinity, alignment: .leading)
            Text("Files").frame(width: 46, alignment: .trailing)
            Text("Last saved").frame(width: 104, alignment: .trailing)
            Color.clear.frame(width: 98, height: 1)
        }.font(.caption).foregroundStyle(.mutedInk)
    }

    private func folder(_ item: MemoryCollection.Summary) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder.fill").foregroundStyle(.memoryInk).font(.title3)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: item.name).fontWeight(.medium).lineLimit(2).truncationMode(.middle).help(item.name)
                Text(verbatim: item.projectName ?? "No project").font(.callout).foregroundStyle(.mutedInk)
                    .lineLimit(1).truncationMode(.middle).help(item.projectName ?? "No project")
                if items.contains(where: { $0.id != item.id && $0.name == item.name && $0.projectID == item.projectID }) {
                    Text(verbatim: item.sample).font(.caption).foregroundStyle(.mutedInk)
                        .lineLimit(1).truncationMode(.middle).help(item.sample)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            Text(item.files.formatted()).fontWeight(.medium).frame(width: 46, alignment: .trailing)
                .accessibilityLabel("\(item.files) saved files")
            Text(item.updated.formatted(date: .abbreviated, time: .omitted))
                .font(.callout).foregroundStyle(.mutedInk).frame(width: 104, alignment: .trailing)
                .help(item.updated.formatted())
            Button("Compare…") { open(item) }.frame(width: 98, alignment: .trailing)
                .accessibilityLabel("Compare \(item.name) with the folder on disk")
        }.monospacedDigit().frame(minHeight: 42)
    }

    private func open(_ item: MemoryCollection.Summary?) {
        active = MemoryCollectionSession(item, project: desk.project, revision: model.revision)
    }

    private func load() async {
        loadID = nil
        items = []
        error = nil
        guard enabled else { return }
        let project = desk.project, start = offset, count = length + 1, request = key
        do {
            let result = try await model.memoryJob {
                try $0.collections(project: project, limit: count, offset: start)
            }
            guard !Task.isCancelled, request == key else { return }
            if result.isEmpty, start > 0 { offset = 0; return }
            items = result
            loadID = request
        } catch {
            if !Task.isCancelled, request == key { self.error = error.localizedDescription }
        }
    }
}
