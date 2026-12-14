import SwiftUI
import DaymarkCore

extension PackSource.Origin {
    var module: ModuleID {
        switch self {
        case .note, .noteTitle: .library
        case .task: .tasks
        case .finding: .tables
        case .reply: .agents
        }
    }
    var label: String {
        switch self {
        case .note: "Note"
        case .noteTitle: "Note title"
        case .task: "Task title"
        case .finding: "Finding"
        case .reply: "Reply"
        }
    }
}

extension Workspace {
    func packSource(_ origin: PackSource.Origin) -> PackSource? {
        guard enabled(origin.module) else { return nil }
        switch origin {
        case .note(let id): return item(Note.self, id: id).map { PackSource(note: $0) }
        case .noteTitle(let id): return item(Note.self, id: id).map { PackSource(note: $0, titleOnly: true) }
        case .task(let id): return item(WorkItem.self, id: id).map(PackSource.init(task:))
        case .finding(let book, let finding):
            return item(TableWorkbook.self, id: book).flatMap { PackSource(table: $0, findingID: finding) }
        case .reply(let id): return item(AgentRun.self, id: id).map(PackSource.init(reply:))
        }
    }
    func openSource(_ clip: PackClip) {
        guard packSource(clip.origin) != nil else { toast("This source is unavailable"); return }
        switch clip.origin {
        case .note(let id), .noteTitle(let id): go(.library, id: id)
        case .task(let id): go(.tasks, id: id)
        case .finding(let book, let finding):
            let group = item(TableWorkbook.self, id: book)?.findings.first { $0.id == finding }?.group
            go(.tables, id: book, section: .tableFinding(finding, group))
        case .reply(let id): go(.agents, id: id)
        }
    }
}

struct PackShelf {
    struct Row: Identifiable {
        let pack: PackReceipt
        let reviews: [PackClip.Match]
        var id: UUID { pack.id }
        var changed: Int { reviews.filter(\.needsReview).count }
    }
    let rows: [Row]
    var changed: [Row] { rows.filter { $0.changed > 0 } }
    @MainActor
    init(_ model: Workspace) {
        let receipts = model.items(PackReceipt.self)
        rows = receipts.map { pack in
            Row(pack: pack, reviews: pack.clips.map { clip in
                guard model.enabled(clip.origin.module) else { return .hidden }
                return clip.compare(model.packSource(clip.origin))
            })
        }
    }
}

struct PacksWidget: View {
    @EnvironmentObject private var model: Workspace
    var body: some View {
        let shelf = model.packShelf
        if shelf.rows.isEmpty {
            VStack(spacing: 8) {
                EmptyPanel("Choose what an agent reads", symbol: "books.vertical",
                           message: "Create a fixed set of excerpts.").frame(height: 114)
                Button("New pack", systemImage: "plus") { model.go(.packs, section: .packNew) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            VStack(spacing: 8) {
                HStack {
                    Button {
                        model.go(.packs, section: .packChanges)
                    } label: {
                        Label("\(shelf.changed.count) to check", systemImage: shelf.changed.isEmpty ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                            .font(.headline).foregroundStyle(shelf.changed.isEmpty ? Color.good : .amber)
                    }.buttonStyle(.plain)
                    Spacer()
                    IconButton("New pack", "plus") { model.go(.packs, section: .packNew) }
                }.frame(height: 26)
                ForEach(shelf.rows.prefix(3)) { row in
                    Button {
                        model.go(.packs, id: row.id)
                    } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2)
                                .fill(row.changed > 0 ? Color.amber : .iris).frame(width: 3, height: 29)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(row.pack.title).fontWeight(.semibold).lineLimit(1)
                                Text(row.pack.createdAt.formatted(date: .abbreviated, time: .omitted))
                                    .font(.caption).foregroundStyle(.mutedInk)
                            }
                            Spacer(minLength: 0)
                            InfoTag("\(row.pack.clips.count)", symbol: "text.quote", color: .iris, dense: true)
                                .accessibilityLabel("\(row.pack.clips.count) excerpts")
                        }.padding(.horizontal, 9).frame(height: 46)
                            .background(.canvas, in: RoundedRectangle(cornerRadius: 9))
                    }.buttonStyle(.plain).help(row.pack.title)
                }
                Spacer(minLength: 0)
            }
        }
    }
}

extension Workspace {
    var packShelf: PackShelf {
        let modules = prefs.disabled
        if let cache = packCache, cache.revision == revision, cache.disabled == modules { return cache.shelf }
        let value = PackShelf(self)
        packCache = (revision, modules, value)
        return value
    }
}
