import SwiftUI
import DaymarkCore

struct MemoryHome: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    let overview: MemoryOverview
    private var stats: MemoryStats { overview.stats }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Button {
                    desk.open(.find)
                } label: {
                    HStack(spacing: 10) {
                        Image(systemName: "magnifyingglass")
                        Text("Search decisions, names and past work").lineLimit(1)
                        Spacer(minLength: 0)
                        Image(systemName: "return").font(.callout)
                    }.foregroundStyle(.mutedInk)
                        .padding(.horizontal, 14).frame(height: 44).contentShape(Rectangle())
                        .background(.paper, in: RoundedRectangle(cornerRadius: 12))
                        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line))
                }.buttonStyle(.plain).help("Search memory")
                Button {
                    desk.open(.atlas)
                } label: {
                    Label("Open atlas", systemImage: "point.3.connected.trianglepath.dotted")
                        .fontWeight(.semibold).foregroundStyle(.memoryInk)
                        .padding(.horizontal, 17).frame(height: 44).background(.memoryInk.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
                }.buttonStyle(.plain)
            }
            HStack(spacing: 12) {
                number(stats.entities, "Entities", "person.2", .memoryInk, .atlas)
                number(stats.relationships, "Relationships", "link", .tide, .timeline)
                number(stats.sources, "Sources", "books.vertical", .iris, .access)
            }
            if compact {
                reviewPanel
                recentPanel
                sessionPanel
                detailPanel
                popularity
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(spacing: 16) {
                        recentPanel
                        sessionPanel
                    }.frame(maxWidth: .infinity)
                    VStack(spacing: 16) {
                        reviewPanel
                        detailPanel
                        popularity
                    }.frame(minWidth: 242, idealWidth: 300, maxWidth: 360)
                }
            }
        }
    }

    private func number(_ count: Int, _ title: String, _ symbol: String, _ color: Color, _ page: MemoryDestination) -> some View {
        Button {
            desk.open(page)
            if page == .timeline { desk.filter = .current }
        } label: {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    Image(systemName: symbol).foregroundStyle(color)
                    Text(title).fontWeight(.medium).lineLimit(1)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                }
                Text(count.formatted()).font(.system(size: compact ? 22 : 27, weight: .semibold)).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.65)
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()).panel(padding: compact ? 12 : 17)
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(count.formatted())
    }

    private var reviewPanel: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Needs attention").font(.headline).padding(.bottom, 3)
            action("Following", "text.magnifyingglass", model.items(MemoryFollow.self).filter { $0.project == desk.project }.count,
                   .memoryInk) { desk.open(.following) }
            Divider()
            action("Unverified claims", "checklist", stats.pendingReview, .iris) { desk.open(.review) }
            Divider()
            action("Conflicting accounts", "arrow.triangle.branch", stats.conflicts, .coral) { desk.open(.conflicts) }
            Divider()
            action("Past or rejected", "clock.arrow.circlepath", stats.inactive, .mutedInk) {
                desk.open(.timeline)
                desk.filter = .former
            }
            if stats.upcoming > 0 {
                Divider()
                action("Upcoming", "calendar", stats.upcoming, .tide) {
                    desk.open(.timeline)
                    desk.filter = .upcoming
                }
            }
        }.panel()
    }

    private func action(_ label: String, _ symbol: String, _ value: Int, _ color: Color, _ call: @escaping () -> Void) -> some View {
        Button(action: call) {
            HStack(spacing: 9) {
                Image(systemName: symbol).frame(width: 18).foregroundStyle(value > 0 ? color : .mutedInk)
                Text(label).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(value.formatted()).fontWeight(.semibold).monospacedDigit().foregroundStyle(value > 0 ? color : .mutedInk)
                Image(systemName: "chevron.right").font(.caption).frame(width: 10).foregroundStyle(.mutedInk)
            }.frame(minHeight: 26).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private var recentPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            MemorySectionTitle("Recently learned", more: "Timeline") { desk.open(.timeline) }
            if overview.recent.isEmpty {
                EmptyPanel("No current claims", symbol: "text.book.closed", message: "Add a memory or choose a source to get started.")
                    .frame(minHeight: 152)
                Button("Manage sources") { desk.open(.access) }.frame(maxWidth: .infinity)
            } else {
                ForEach(overview.recent.prefix(5)) { item in
                    if item.id != overview.recent.first?.id { Divider() }
                    MemoryClaimRow(fact: item) { desk.inspect(item) }
                }
            }
        }.panel()
    }

    private var sessionPanel: some View {
        VStack(alignment: .leading, spacing: 13) {
            MemorySectionTitle("Recent briefings", more: "History") { desk.open(.log) }
            if overview.receipts.isEmpty {
                Text("Search memory to see which sources Daymark selected and why.")
                    .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            } else {
                MemoryReceiptsTable(rows: Array(overview.receipts.prefix(3)))
            }
        }.panel()
    }

    @ViewBuilder private var popularity: some View {
        if !overview.frequent.isEmpty {
            VStack(alignment: .leading, spacing: 13) {
                Text("Frequently retrieved").font(.headline)
                ForEach(overview.frequent.prefix(4)) { value in
                    Button {
                        desk.inspect(value.fact)
                    } label: {
                        HStack(spacing: 10) {
                            Text(value.fact.statement).lineLimit(2).multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(value.count.formatted()).monospacedDigit().foregroundStyle(.tide).fontWeight(.semibold)
                                .frame(minWidth: 34, alignment: .trailing)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help(value.fact.statement)
                }
            }.panel()
        }
    }

    private var detailPanel: some View {
        VStack(alignment: .leading, spacing: 12) {
            MemorySectionTitle("Search index", more: "Settings") { desk.panel = .settings }
            if let policy = model.memoryPolicy {
                InfoTag(policy.embedding.displayName, symbol: policy.embedding.usesNetwork ? "network" : "desktopcomputer",
                        color: .memoryInk)
            }
            MemoryMeasurement("Evidence", stats.evidence.formatted())
            MemoryMeasurement("Vectors", stats.vectors.formatted())
            if stats.pendingVectors > 0 {
                MemoryMeasurement("Awaiting vectors", stats.pendingVectors.formatted())
                if model.memoryPolicy?.embedding.usesNetwork == true {
                    Button("Review batch") { desk.panel = .vectors }
                }
            }
            if stats.unsupported > 0 { MemoryMeasurement("Text search only", stats.unsupported.formatted()) }
            if let bytes = stats.indexBytes {
                MemoryMeasurement("Rust index", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
            }
            if let bytes = stats.catalogBytes {
                MemoryMeasurement("Evidence catalog", ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))
            }
            if let ms = stats.medianMilliseconds {
                MemoryMeasurement("Median retrieval", ms.formatted(.number.precision(.fractionLength(1))) + " ms")
            }
            if let date = stats.synced {
                Divider()
                MemoryMeasurement("Indexed", date.formatted(.relative(presentation: .named)))
            }
        }.panel()
    }
}

struct MemoryMeasurement: View {
    let title: String
    let value: String
    init(_ title: String, _ value: String) { self.title = title; self.value = value }
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).foregroundStyle(.mutedInk)
            Spacer(minLength: 0)
            Text(value).fontWeight(.medium).monospacedDigit().multilineTextAlignment(.trailing)
        }.font(.callout).accessibilityElement(children: .combine)
    }
}

struct MemorySectionTitle: View {
    let title: String
    let more: String
    let action: () -> Void
    init(_ title: String, more: String, action: @escaping () -> Void) {
        self.title = title
        self.more = more
        self.action = action
    }
    var body: some View {
        HStack {
            Text(title).font(.headline)
            Spacer()
            Button(more) { action() }.buttonStyle(.plain).foregroundStyle(.brand)
        }
    }
}

struct MemoryClaimRow: View {
    let fact: MemoryFact
    var review = false
    let inspect: () -> Void
    var body: some View {
        Button(action: inspect) {
            HStack(alignment: .center, spacing: 11) {
                Image(systemName: fact.category.symbol).font(.system(size: 15, weight: .medium))
                    .foregroundStyle(fact.category.color).frame(width: 33, height: 33)
                    .background(fact.category.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                VStack(alignment: .leading, spacing: 5) {
                    Text(fact.predicate.rawValue == "records" ? fact.object.name : fact.statement)
                        .fontWeight(.medium).lineLimit(2).multilineTextAlignment(.leading)
                    HStack(spacing: 7) {
                        InfoTag(fact.trust.label, color: fact.trust.tint, dense: true).layoutPriority(1)
                        Text(fact.evidence.first?.title ?? fact.category.title).font(.callout)
                            .foregroundStyle(.mutedInk).lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
                if review { Text(fact.category.title).font(.callout).foregroundStyle(.mutedInk) }
                Text(fact.evidenceCount.formatted()).monospacedDigit().font(.callout).foregroundStyle(.mutedInk)
                    .frame(minWidth: 24, alignment: .trailing).accessibilityLabel("\(fact.evidenceCount) sources")
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
            }.frame(minHeight: 49).contentShape(Rectangle())
        }.buttonStyle(.plain).help(fact.statement)
    }
}
