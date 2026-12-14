import DaymarkCore
import SwiftUI

struct WatchlistWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var cache = WatchShelfCache()
    var glance = false
    var followUps = false

    var body: some View {
        let shelf = cache.read(model)
        GeometryReader { area in
            Group {
                if followUps && model.enabled(.tasks) { work(shelf, width: area.size.width) }
                else { sources(shelf, width: area.size.width) }
            }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    @ViewBuilder private func sources(_ shelf: WatchShelf, width: CGFloat) -> some View {
        if shelf.sources.isEmpty {
            let blocked = !shelf.unavailable.isEmpty
            prompt(blocked ? "Check source access" : "Save a baseline",
                   symbol: blocked ? "lock" : "doc.on.doc",
                   message: blocked ? "Review hidden sources or remove saved copies." :
                       "Compare a brief or note when a new version arrives.") {
                model.go(.watchlist, section: blocked ? .main : .watchNew)
            }
        } else if glance {
            GlanceLabel(shelf.count > 0 ? "Pending changes" : "Saved sources",
                        value: (shelf.count > 0 ? shelf.count : shelf.sources.count).formatted(),
                        symbol: shelf.count > 0 ? "doc.on.doc" : "checkmark.circle", color: .watchInk) {
                model.go(.watchlist, section: shelf.count > 0 ? .watchPending : .main)
            }
        } else {
            let pending = shelf.count > 0
            let rows = pending ? shelf.pending : shelf.sources
            VStack(alignment: .leading, spacing: 8) {
                total(pending ? "Pending changes" : "Saved sources", count: pending ? shelf.count : rows.count,
                      symbol: pending ? "doc.on.doc" : "checkmark.circle") {
                    model.go(.watchlist, section: pending ? .watchPending : .main)
                }
                ForEach(rows.prefix(3)) { row in
                    Button { model.openWatch(row.entry) } label: {
                        HStack(spacing: 8) {
                            Image(systemName: row.symbol).foregroundStyle(row.tint).frame(width: 17)
                            Text(verbatim: row.title).lineLimit(1).truncationMode(.middle)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            if width >= 600 {
                                Text(verbatim: row.origin).font(.callout).foregroundStyle(row.tint)
                                    .frame(width: 66, alignment: .trailing)
                            }
                            if width >= 415 {
                                Text("Saved \(row.date.formatted(.dateTime.month().day()))")
                                    .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                                    .frame(width: 108, alignment: .trailing)
                                if pending {
                                    Text("v\(row.entry.versions.count)").font(.callout).monospacedDigit()
                                        .foregroundStyle(.mutedInk).frame(width: 33, alignment: .trailing)
                                }
                            }
                            let count = pending ? row.entry.pending : row.entry.versions.count
                            Text(count.formatted()).fontWeight(.semibold).monospacedDigit()
                                .foregroundStyle(pending ? .watchInk : .ink).fixedSize()
                                .frame(minWidth: width >= 415 ? 44 : 10, alignment: .trailing)
                            Text(pending ? "left" : (count == 1 ? "version" : "versions"))
                                .font(.caption).foregroundStyle(.mutedInk)
                                .frame(width: pending ? 20 : 48, alignment: .trailing)
                        }.frame(height: 34).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open \(row.title)")
                        .accessibilityLabel(pending ? "\(row.title), \(row.entry.pending) pending changes" :
                            "\(row.title), \(row.entry.versions.count) saved versions")
                }
                Spacer(minLength: 0)
                HStack {
                    Button("All sources") { model.go(.watchlist) }
                    Spacer(minLength: 5)
                    Button("Add source", systemImage: "plus") { model.go(.watchlist, section: .watchNew) }
                }.controlSize(.small)
            }
        }
    }

    @ViewBuilder private func work(_ shelf: WatchShelf, width: CGFloat) -> some View {
        if shelf.tasks.isEmpty {
            let next = shelf.pending.first
            prompt(next == nil ? "Open Watchlist" : "Review a change", symbol: "checklist",
                   message: "Create a task from a change to track the work here.") {
                if let next { model.openWatch(next.entry) }
                else { model.go(.watchlist) }
            }
        } else if glance {
            GlanceLabel("Open tasks", value: shelf.openTasks.count.formatted(),
                        symbol: "checklist", color: .watchInk) { model.go(.watchlist, section: .watchTasks) }
        } else {
            VStack(alignment: .leading, spacing: 9) {
                total("Open tasks", count: shelf.openTasks.count, symbol: "checklist") {
                    model.go(.watchlist, section: .watchTasks)
                }
                ForEach(shelf.tasks.prefix(3)) { row in
                    HStack(spacing: 6) {
                        Button { model.go(.tasks, id: row.id) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: row.task.isDone ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(row.task.isDone ? .good : .mutedInk).frame(width: 17)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(verbatim: row.task.title).fontWeight(.medium)
                                    Text(verbatim: row.source.title).font(.caption).foregroundStyle(.mutedInk)
                                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            }.contentShape(Rectangle())
                        }.buttonStyle(.plain).help("Open task \(row.task.title)")
                            .accessibilityLabel("\(row.task.title), \(row.task.isDone ? "Completed" : "Open")")
                        if width >= 570 {
                            let date = row.task.day.map { $0.formatted(.dateTime.month().day()) } ?? "Unscheduled"
                            Text(verbatim: row.task.isDone ? "Completed" : date)
                                .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
                                .frame(width: 104, alignment: .trailing)
                        }
                        if width >= 415 {
                            Button {
                                model.openWatch(row.source.entry, version: row.version, change: row.change)
                            } label: {
                                HStack(spacing: 7) {
                                    Text("v\(row.number)").foregroundStyle(.mutedInk).frame(width: 30, alignment: .trailing)
                                    Text("Change \(row.change + 1)").foregroundStyle(.watchInk).frame(width: 90, alignment: .trailing)
                                    Image(systemName: "doc.on.doc").foregroundStyle(.watchInk).frame(width: 28, height: 28)
                                }.monospacedDigit().contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .help("Show this change in \(row.source.title)")
                        } else {
                            IconButton("Show change \(row.change + 1) in version \(row.number) of \(row.source.title)",
                                       "doc.on.doc") {
                                model.openWatch(row.source.entry, version: row.version, change: row.change)
                            }
                        }
                    }.frame(height: 40)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func total(_ title: String, count: Int, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.watchInk).frame(width: 17)
                Text(verbatim: title).fontWeight(.medium)
                Spacer(minLength: 0)
                Text(count.formatted()).font(.system(size: 19, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.watchInk)
            }.padding(.horizontal, 10).frame(height: 40)
                .background(.watchInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel("\(count) \(title)").help("Open \(title.lowercased())")
    }

    private func prompt(_ actionName: String, symbol: String, message: String,
                        action: @escaping () -> Void) -> some View {
        VStack(spacing: 12) {
            if !glance {
                Image(systemName: symbol).font(.title).foregroundStyle(.watchInk)
                Text(verbatim: message).foregroundStyle(.mutedInk).multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true).frame(maxWidth: 260)
            }
            Button(actionName, action: action)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
