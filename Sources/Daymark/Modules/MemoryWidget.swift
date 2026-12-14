import SwiftUI
import DaymarkCore

struct MemoryWidget: View {
    @EnvironmentObject private var model: Workspace
    var glance = false
    var body: some View {
        MemoryWidgetBody(shelf: model.memoryShelf, glance: glance)
    }
}

private struct MemoryWidgetBody: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var shelf: MemoryShelf
    let glance: Bool

    var body: some View {
        Group {
            if model.memoryPolicy?.enabled != true {
                if glance { setup }
                else {
                    VStack(spacing: 10) {
                        EmptyPanel("Memory is off", symbol: "lock.shield", message: "Choose what Daymark can remember.")
                            .frame(height: 108)
                        setup
                    }
                }
            } else if let value = shelf.overview {
                if glance { short(value.stats) }
                else { regular(value) }
            } else if let status = shelf.indexing {
                Button { model.go(.memory) } label: {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(status.phase.label).font(.callout.weight(.medium))
                        if let total = status.total, total > 0 {
                            ProgressView(value: Double(status.processed), total: Double(total)).tint(.memoryInk)
                            Text("\(status.processed.formatted()) of \(total.formatted())")
                                .font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open Memory to see this update")
            } else if shelf.updating {
                ProgressView("Checking sources").controlSize(.small)
            } else {
                Button("Review memory settings", systemImage: "gearshape") { model.go(.memory, section: .memorySettings) }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var setup: some View {
        Button("Choose sources", systemImage: "plus") { model.go(.memory, section: .memorySettings) }
            .help("Choose which records to include in memory")
    }

    @ViewBuilder private func short(_ stats: MemoryStats) -> some View {
        if stats.conflicts > 0 {
            GlanceLabel("Conflicts", value: stats.conflicts.formatted(), symbol: "arrow.triangle.branch", color: .coral) {
                model.go(.memory, section: .memoryConflicts)
            }
        } else if stats.pendingReview > 0 {
            GlanceLabel("To review", value: stats.pendingReview.formatted(), symbol: "checklist", color: .iris) {
                model.go(.memory, section: .memoryReview)
            }
        } else {
            GlanceLabel("Sources", value: stats.sources.formatted(), symbol: "books.vertical", color: .memoryInk) {
                model.go(.memory, section: .memorySources)
            }
        }
    }

    private func regular(_ value: MemoryOverview) -> some View {
        let counts = value.stats
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 7) {
                count("Sources", counts.sources, .memoryInk, .memorySources)
                count("Review", counts.pendingReview, .iris, .memoryReview)
                count("Conflicts", counts.conflicts, counts.conflicts == 0 ? .good : .coral, .memoryConflicts)
            }
            if value.recent.isEmpty {
                Button("Manage sources", systemImage: "books.vertical") { model.go(.memory, section: .memorySources) }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ForEach(value.recent.prefix(3)) { fact in
                    Button {
                        model.go(.memory, section: .memoryFact(fact.id))
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: fact.category.symbol).font(.callout).foregroundStyle(fact.category.color)
                                .frame(width: 22)
                            Text(fact.statement).lineLimit(1)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.mutedInk)
                        }.frame(height: 29).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(fact.statement)
                }
            }
            Spacer(minLength: 0)
        }
    }
    private func count(_ title: String, _ number: Int, _ color: Color, _ section: PageSection) -> some View {
        Button {
            model.go(.memory, section: section)
        } label: {
            VStack(spacing: 4) {
                Text(number.formatted()).font(.system(size: 18, weight: .semibold)).monospacedDigit()
                Text(title).font(.system(size: 11.5, weight: .medium))
            }.lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(color)
                .frame(maxWidth: .infinity, minHeight: 61)
                .background(color.opacity(0.085), in: RoundedRectangle(cornerRadius: 10))
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityValue(number.formatted())
    }
}
