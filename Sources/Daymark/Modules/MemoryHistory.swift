import SwiftUI
import DaymarkCore

struct MemoryHistory: View {
    @EnvironmentObject private var model: Workspace
    @EnvironmentObject private var shelf: MemoryShelf
    @EnvironmentObject private var desk: MemoryDesk
    @Environment(\.narrowPage) private var compact
    @State private var stats: MemoryStats?
    @State private var receipts = [MemoryReceipt]()
    @State private var closed = Set<UUID>()
    @State private var offset = 0
    @State private var failure: String?
    private let length = 20

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let failure { MemoryNotice(failure) }
            if let stats {
                if let project = desk.project {
                    HStack(spacing: 8) {
                        Label("Project briefings", systemImage: "slider.horizontal.3")
                            .font(.headline).foregroundStyle(.memoryInk)
                        Spacer()
                        Button("Review priorities") { desk.editPriorities(in: project) }
                    }
                }
                if compact {
                    metrics(stats)
                    savings(stats)
                } else {
                    HStack(alignment: .top, spacing: 14) {
                        metrics(stats)
                        savings(stats)
                    }
                }
                if let summary = stats.transfers { transfers(summary) }
                VStack(alignment: .leading, spacing: 13) {
                    HStack {
                        Text("Retrieval history").font(.headline)
                        Button("Session review", systemImage: "clock.arrow.circlepath") { desk.panel = .impact(nil) }
                            .help("Check which earlier session briefings have changed evidence")
                        Spacer()
                        MemoryPager(offset: $offset, rows: receipts.count, page: length)
                    }
                    if receipts.isEmpty {
                        EmptyPanel("No briefings here yet", symbol: "rectangle.stack",
                                   message: "Search memory or start an authorized agent session to see what was retrieved.")
                            .frame(minHeight: 160)
                    } else {
                        MemoryReceiptsTable(rows: Array(receipts.prefix(length)), closed: closed)
                    }
                    if desk.project == nil, model.memoryPolicy?.providers.contains(.projects) == true {
                        Label("Select a project above to try priorities for its next briefing.", systemImage: "slider.horizontal.3")
                            .font(.callout).foregroundStyle(.memoryInk).fixedSize(horizontal: false, vertical: true)
                    }
                    Text("History keeps the last 1,000 searches and briefings on this Mac. It stores selection IDs and ranking details. Your query stays out of the log.")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }.panel()
            } else if failure == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 190)
            }
        }
        .onChange(of: desk.project) { offset = 0 }
        .task(id: "\(desk.project?.uuidString ?? "")-\(shelf.revision)-\(offset)") {
            failure = nil
            receipts = []
            stats = nil
            do {
                let scope = desk.project
                let start = offset, count = length + 1
                let result = try await model.memoryJob { service in
                    let records = try service.receipts(project: scope, limit: count, offset: start)
                    let ids = records.filter(\.session).map(\.id)
                    let sessions = try service.sessionsWithOutcomes(ids, project: scope)
                    return (try service.stats(project: scope), records, sessions)
                }
                stats = result.0
                receipts = result.1
                closed = result.2
                if start > 0 && receipts.isEmpty { offset = 0 }
            } catch { if !Task.isCancelled { failure = error.localizedDescription } }
        }
    }

    private func metrics(_ stats: MemoryStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Activity", systemImage: "waveform.path.ecg").font(.headline)
            MemoryMeasurement("All retrievals", stats.receipts.formatted())
            MemoryMeasurement("Session briefings", stats.sessions.formatted())
            MemoryMeasurement("Median time", duration(stats.medianMilliseconds))
            MemoryMeasurement("Last retrieval", duration(stats.lastMilliseconds))
        }.panel()
    }
    private func duration(_ value: Double?) -> String {
        value.map { $0.formatted(.number.precision(.fractionLength(1))) + " ms" } ?? "—"
    }

    private func transfers(_ summary: MemoryTransferStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Returning clients", systemImage: "arrow.triangle.2.circlepath").font(.headline)
            TagFlow {
                InfoTag(summary.requests == 1 ? "1 request" : "\(summary.requests.formatted()) requests", color: .memoryInk)
                InfoTag(summary.reusedLines == 1 ? "1 line reused" : "\(summary.reusedLines.formatted()) lines reused", color: .tide)
                InfoTag("\(summary.droppedLines.formatted()) left out", color: .mutedInk)
            }
            MemoryMeasurement("New text", "\(summary.incrementalTokens.formatted()) est. tokens")
            MemoryMeasurement("Full briefings", "\(summary.reassembledTokens.formatted()) est. tokens")
            Text("Only requests with a previous receipt count here. A client may still send every passage to a model.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private func savings(_ stats: MemoryStats) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("Estimated tokens", systemImage: "text.alignleft").font(.headline)
            MemoryMeasurement("Selected context", stats.estimatedTokens.formatted())
            MemoryMeasurement("All indexed excerpts", stats.baselineTokens.formatted())
            if stats.estimatedTokens > stats.baselineTokens {
                MemoryMeasurement("Above baseline", (stats.estimatedTokens - stats.baselineTokens).formatted())
            } else {
                MemoryMeasurement("Estimated savings", stats.estimatedSavings.formatted())
            }
            Text("Compare against all indexed titles and distinct excerpts in scope. Citation details can make a small briefing longer. Estimates use three UTF-8 bytes per token.")
                .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }
}

struct MemoryReceiptsTable: View {
    @EnvironmentObject private var desk: MemoryDesk
    let rows: [MemoryReceipt]
    var closed = Set<UUID>()

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 13, verticalSpacing: 9) {
            GridRow {
                Text("Activity").frame(maxWidth: .infinity, alignment: .leading)
                Text("Claims").gridColumnAlignment(.trailing)
                Text("Est. tokens").gridColumnAlignment(.trailing)
                Text("Time").gridColumnAlignment(.trailing)
                Color.clear.frame(width: 10, height: 1)
            }.font(.caption).foregroundStyle(.mutedInk)
            ForEach(rows) { row in
                Divider().gridCellUnsizedAxes(.horizontal)
                GridRow {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 5) {
                            Text(row.session ? "Session briefing" : "Search").fontWeight(.medium)
                            if closed.contains(row.id) {
                                Image(systemName: "checklist").foregroundStyle(.memoryInk)
                                    .accessibilityLabel("Has outcomes").help("Open this session to review worker outcomes")
                            }
                            if row.reuse != nil {
                                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.tide)
                                    .accessibilityLabel("Returning client").help("Requested using a previous receipt")
                            }
                        }
                        Text(row.date, format: .dateTime.month(.abbreviated).day().hour().minute())
                            .font(.caption).foregroundStyle(.mutedInk)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Text(row.selections.count.formatted())
                    Text(row.estimatedTokens.formatted()).fontWeight(.medium).foregroundStyle(.memoryInk)
                    Text(row.milliseconds.formatted(.number.precision(.fractionLength(0))) + " ms")
                        .foregroundStyle(.mutedInk)
                    Button { desk.panel = .receipt(row.id) } label: {
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }.buttonStyle(.plain).accessibilityLabel("Inspect retrieval from \(row.date.formatted())")
                }
                .font(.callout).monospacedDigit().contentShape(Rectangle())
                .onTapGesture { desk.panel = .receipt(row.id) }
                .accessibilityElement(children: .combine)
                .accessibilityAction { desk.panel = .receipt(row.id) }
            }
        }
    }
}

struct MemoryPager: View {
    @Binding var offset: Int
    let rows: Int
    let page: Int
    var body: some View {
        if rows > page || offset > 0 {
            HStack(spacing: 8) {
                Text("\((offset + min(rows, 1)).formatted())–\((offset + min(rows, page)).formatted())")
                    .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                Button("Previous", systemImage: "chevron.left") { offset = max(0, offset - page) }
                    .disabled(offset == 0).help("Previous results")
                Button("Next", systemImage: "chevron.right") { offset += page }
                    .disabled(rows <= page).help("More results")
            }.labelStyle(.iconOnly)
        }
    }
}

struct MemoryNotice: View {
    let text: String
    let symbol: String
    let color: Color
    init(_ text: String, symbol: String = "exclamationmark.triangle", color: Color = .amber) {
        self.text = text
        self.symbol = symbol
        self.color = color
    }
    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: symbol).foregroundStyle(color)
            Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
        }.font(.callout).padding(12).background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
    }
}
