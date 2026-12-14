import DaymarkCore
import SwiftUI

struct ReadingWidgetSnapshot: Sendable {
    struct Group: Sendable {
        private(set) var count = 0
        private(set) var rows = [ReadingQueue.Entry]()
        mutating func include(_ entry: ReadingQueue.Entry) {
            count += 1
            if rows.count < 3 { rows.append(entry) }
        }
    }
    private(set) var all = Group()
    private(set) var news = Group()
    private(set) var stars = Group()
    let empty: Bool

    init(queue: ReadingQueue, receipts: [ReadingReceipt]) {
        var copy = queue
        copy.update(receipts)
        empty = copy.items.isEmpty
        for item in copy.items {
            guard let entry = copy.entry(item.id), !entry.isRead else { continue }
            all.include(entry)
            switch item.provider {
            case .feed: news.include(entry)
            case .githubStars: stars.include(entry)
            }
        }
    }
}

struct ReadingWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var provider: ReadingQueue.Provider?

    var body: some View {
        if model.enabled(.library) && model.enabled(.routines) {
            let notes = model.items(Note.self)
            let source = model.stamp(Note.self)
            // Reuse the digest index when only a read marker has changed.
            WidgetProjection(key: source, compute: { ReadingQueue(notes: notes) }) { queue in
                let receipts = model.items(ReadingReceipt.self)
                WidgetProjection(key: [source, model.stamp(ReadingReceipt.self)], compute: {
                    ReadingWidgetSnapshot(queue: queue, receipts: receipts)
                }) { value in
                    content(value)
                }
            }
        }
    }

    @ViewBuilder private func content(_ value: ReadingWidgetSnapshot) -> some View {
        if value.empty {
            Button { model.go(.routines) } label: {
                EmptyPanel("Collect your first digest", symbol: "newspaper",
                           message: "Add an RSS feed or GitHub stars in Routines.")
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        } else {
            let group = provider == .githubStars ? value.stars : provider == .feed ? value.news : value.all
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 5) {
                    WidgetFilter(title: "Unread", count: value.all.count, active: provider == nil, color: .brand) {
                        provider = nil
                    }
                    WidgetFilter(title: "Feeds", count: value.news.count, active: provider == .feed, color: .tide) {
                        provider = .feed
                    }.accessibilityLabel("Unread feed items")
                    WidgetFilter(title: "Stars", count: value.stars.count, active: provider == .githubStars, color: .amber) {
                        provider = .githubStars
                    }.accessibilityLabel("Unread GitHub stars")
                }
                if group.rows.isEmpty {
                    Button { model.go(.routines, section: .readingQueue) } label: {
                        EmptyPanel("Nothing unread here", symbol: "checkmark.circle",
                                   message: "Open the full reading list.")
                            .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                } else {
                    ForEach(group.rows) { entry in row(entry) }
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func row(_ entry: ReadingQueue.Entry) -> some View {
        let item = entry.item
        let kind: RoutineAction = item.provider == .feed ? .feed : .githubStars
        let source = item.article.language ?? item.source ?? item.article.website?.host ?? item.digestTitle
        return HStack(spacing: 6) {
            Button {
                guard model.enabled(.library) else { return }
                model.go(.routines, section: .readingEntry(entry.id))
            } label: {
                HStack(spacing: 9) {
                    RoutineIcon(kind, size: 28)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.title).fontWeight(.medium)
                        HStack(spacing: 6) {
                            if item.isSaved {
                                Image(systemName: "bookmark.fill").foregroundStyle(.good).font(.caption)
                                    .accessibilityLabel("In Library")
                            }
                            InfoTag(source, color: kind.tint, dense: true)
                            Text(item.captured, format: .dateTime.month(.abbreviated).day())
                                .foregroundStyle(.mutedInk).fixedSize()
                        }.font(.system(size: 12))
                    }.lineLimit(1)
                    Spacer(minLength: 0)
                }.frame(height: 46).contentShape(Rectangle())
            }.buttonStyle(.plain).help(item.title + "\n" + item.digestTitle)
                .accessibilityHint("Read the saved excerpt")
            IconButton("Mark \(item.title) read", "checkmark") { model.toggleRead(entry) }
        }
    }
}
