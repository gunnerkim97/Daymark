import SwiftUI
import DaymarkCore

struct ReadingQueueDetail: View {
    @EnvironmentObject private var model: Workspace
    @State private var saving: ReadingQueue.Item?
    let entry: ReadingQueue.Entry
    let afterMark: (UUID, Bool) -> Void
    private var item: ReadingQueue.Item { entry.item }
    private var service: ReadingQueueService { ReadingQueueService(database: model.db) }
    private var available: Bool { model.enabled(.routines) && model.enabled(.library) }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 14) {
                article
                actions
                provenance
            }.frame(maxWidth: 810, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .top).padding(.bottom, 10)
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .sheet(item: $saving) { source in
            ReadingQueueSave(item: source).environmentObject(model)
        }
    }

    private var article: some View {
        let action: RoutineAction = item.provider == .feed ? .feed : .githubStars
        return VStack(alignment: .leading, spacing: 14) {
            TagFlow {
                InfoTag(item.provider.title, symbol: action.symbol, color: action.tint)
                if let language = item.article.language {
                    InfoTag(language, symbol: "chevron.left.forwardslash.chevron.right", color: .iris)
                }
                if let source = item.source, source != item.article.website?.host { InfoTag(source, color: .mutedInk) }
            }
            ReadingExcerpt(text: item.title, heading: true)
            if item.article.detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text("No description was supplied.").foregroundStyle(.mutedInk)
            } else {
                ReadingExcerpt(text: item.article.detail, heading: false)
            }
            Divider()
            HStack(spacing: 10) {
                if let destination = item.article.website {
                    Link(destination: destination) {
                        HStack(spacing: 6) {
                            Text(destination.host ?? "Open website").lineLimit(1).truncationMode(.middle)
                            Image(systemName: "arrow.up.right")
                        }.font(.system(size: 13, weight: .medium)).foregroundStyle(.brand)
                    }.help("Open in browser\n" + destination.absoluteString)
                } else {
                    Label("Link unavailable", systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 4)
                Button(entry.isRead ? "Mark unread" : "Mark read",
                       systemImage: entry.isRead ? "envelope" : "checkmark", action: mark)
                    .fixedSize().help("Change this item’s read status (⌥⌘U)")
                    .keyboardShortcut("u", modifiers: [.command, .option])
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 11) {
            if item.isSaved {
                HStack {
                    Label("In Library", systemImage: "bookmark.fill").font(.headline).foregroundStyle(.good)
                    Spacer(minLength: 4)
                    if model.enabled(.tasks) { task }
                }
                ForEach(item.matchingNotes.prefix(6)) { match in
                    Button { model.go(.library, id: match.id) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: "doc.text").foregroundStyle(.tide)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(match.title).lineLimit(2).multilineTextAlignment(.leading)
                                Text(match.fromItem ? "Saved from this item" : "Existing note at the same address")
                                    .font(.callout).foregroundStyle(.mutedInk)
                            }
                            Spacer(minLength: 5)
                            Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Open existing note")
                }
                if item.matchingNotes.count > 6 {
                    Text("Showing 6 of \(item.matchingNotes.count) matches.").font(.callout).foregroundStyle(.mutedInk)
                }
            } else {
                Text("Keep for later").font(.headline)
                Text(item.article.website == nil ? "Create a note linked to the digest. This item has no website address." :
                     model.enabled(.research) && !model.items(ResearchQuestion.self).isEmpty ?
                     "Save the description and link, or attach this source to a research question." :
                     "Save the description and link together in a Library note.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    Button("Save to Library…", systemImage: "bookmark") { saving = item }
                        .buttonStyle(.borderedProminent)
                    if model.enabled(.tasks) { task }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private var task: some View {
        Button("Draft task…", systemImage: "plus.circle") {
            guard available, model.enabled(.tasks) else { return }
            do { model.modal = .task(try service.draft(for: item), isNew: true) }
            catch { model.report(error); model.reload() }
        }.help("Review a task with the source and digest links")
    }

    private var provenance: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("Collected in").font(.headline)
                Spacer(minLength: 5)
                Text(item.captured.formatted(date: .abbreviated, time: .shortened))
                    .font(.callout).foregroundStyle(.mutedInk).monospacedDigit()
            }
            origin(item.digestTitle, "Digest", "doc.richtext") { model.go(.library, id: item.digestID) }
            if let id = item.routineID, let title = item.routineTitle {
                origin(title, "Routine", "arrow.triangle.2.circlepath") { model.go(.routines, id: id) }
            } else {
                Label("No connected schedule", systemImage: "calendar.badge.minus")
                    .font(.callout).foregroundStyle(.mutedInk)
            }
            if item.otherReports > 0 {
                let count = item.otherReports
                Label(count == 1 ? "One other report uses this address." : "\(count) other reports use this address.",
                      systemImage: "doc.on.doc").font(.callout).foregroundStyle(.amber)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel()
    }

    private func origin(_ title: String, _ kind: String, _ symbol: String, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(.tide).frame(width: 17)
                Text(title).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                InfoTag(kind, color: .mutedInk, dense: true)
                Image(systemName: "chevron.right").foregroundStyle(.mutedInk)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).help("Open \(kind.lowercased())\n" + title)
    }

    private func mark() { model.toggleRead(entry, afterMark: afterMark) }
}

extension Workspace {
    func toggleRead(_ entry: ReadingQueue.Entry, afterMark: (UUID, Bool) -> Void = { _, _ in }) {
        guard enabled(.library), enabled(.routines) else { return }
        do {
            let target = !entry.isRead
            guard let receipt = try ReadingQueueService(database: db).mark(entry, read: target) else { return }
            afterMark(entry.id, target)
            reload()
            toast(target ? "Marked read" : "Marked unread") { [weak self] in
                self?.write { try ReadingQueueService(database: $0).undo(receipt) }
            }
        } catch { reload(); report(error) }
    }
}

/// A long title can take the entire reading pane. Measure at the rendered
/// width so translated titles and short, wide text use the same line budget.
private struct ReadingExcerpt: View {
    let text: String
    let heading: Bool
    @State private var expanded = false
    @State private var clipped = false

    private var paragraph: some View {
        Text(verbatim: text)
            .font(.system(size: heading ? 22 : 14, weight: heading ? .semibold : .regular))
            .tracking(heading ? -0.35 : 0).lineSpacing(heading ? 2 : 4)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            paragraph.lineLimit(expanded ? nil : (heading ? 3 : 4))
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .accessibilityAddTraits(heading ? .isHeader : [])
                .frame(maxWidth: .infinity, alignment: .leading)
                .background {
                    if !expanded {
                        GeometryReader { visible in
                            paragraph.fixedSize(horizontal: false, vertical: true)
                                .background {
                                    GeometryReader { full in
                                        Color.clear.onChange(of: full.size.height > visible.size.height + 1, initial: true) {
                                            clipped = full.size.height > visible.size.height + 1
                                        }
                                    }
                                }
                                .hidden()
                        }
                    }
                }
            if expanded || clipped {
                Button {
                    expanded.toggle()
                } label: {
                    let label = heading ? "title" : "description"
                    Label(expanded ? "Collapse " + label : "Show full " + label,
                          systemImage: expanded ? "chevron.up" : "chevron.down")
                }.buttonStyle(.plain).foregroundStyle(.brand)
                    .font(.system(size: 12.5, weight: .medium))
            }
        }
    }
}
