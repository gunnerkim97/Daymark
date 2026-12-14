import SwiftUI
import DaymarkCore

struct ConnectionIdentity: View {
    let group: ConnectionReport.Group
    let showID: Bool
    var body: some View {
        let category = AgentProviderGroup.allCases.first { $0.providers.contains(group.provider) } ?? .api
        HStack(spacing: 9) {
            Image(systemName: category.symbol).foregroundStyle(category.tint)
                .font(.system(size: 15, weight: .medium)).frame(width: 32, height: 32)
                .background(category.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(group.name).font(.system(size: 14, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    .help(group.name + "\n" + group.id.uuidString)
                HStack(spacing: 6) {
                    Text(group.provider.label).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                    if showID { InfoTag(String(group.id.uuidString.prefix(6)), color: .mutedInk, dense: true) }
                    if !group.isSaved { InfoTag("Removed", color: .amber, dense: true) }
                }
            }
        }
    }
}

struct ConnectionOutcomeCard: View {
    let group: ConnectionReport.Group
    let longest: Double
    let width: CGFloat
    var showID = false
    let select: (ConnectionSelection) -> Void
    @State private var expanded = false

    private var compact: Bool { width < 620 }
    private var outputWidth: CGFloat { compact ? 94 : 116 }
    private var sampleWidth: CGFloat { compact ? 70 : 90 }
    private var timeWidth: CGFloat { compact ? 83 : min(300, width * 0.28) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                ConnectionIdentity(group: group, showID: showID)
                Spacer(minLength: 0)
                if group.completed > 0 {
                    Button { select(.init(group.id, .completed)) } label: {
                        InfoTag("\(group.completed) completed", symbol: "checkmark.circle", color: .good, dense: compact)
                    }.buttonStyle(.plain).fixedSize().help("Open completed runs. \(group.completed) of \(group.resolved) attempts that completed or failed were successful.")
                }
                Button { select(.init(group.id)) } label: {
                    HStack(spacing: 4) {
                        Text("\(group.attempts.count) " + (group.attempts.count == 1 ? "run" : "runs"))
                        Image(systemName: "chevron.right").imageScale(.small)
                    }.foregroundStyle(.brand).contentShape(Rectangle())
                }.buttonStyle(.plain).fixedSize().help("Open all runs for \(group.name)")
            }
            if !group.models.isEmpty {
                VStack(spacing: 0) {
                    HStack(spacing: 8) {
                        Text("Model").padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                        Text("Median time").frame(width: timeWidth, alignment: .trailing)
                        Text("Sample").frame(width: sampleWidth, alignment: .trailing)
                            .help("Timed runs in the reply size filter, out of completed runs")
                        Text("Median output").frame(width: outputWidth, alignment: .trailing)
                    }.font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                        .padding(.bottom, 7).lineLimit(1)
                    Divider()
                    ForEach(group.models.prefix(expanded ? group.models.count : 4)) { row in
                        modelRow(row)
                    }
                    if group.models.count > 4 {
                        Button(expanded ? "Show fewer models" : "Show all \(group.models.count) models") {
                            expanded.toggle()
                        }.buttonStyle(.plain).foregroundStyle(.brand).padding(.top, 5)
                    }
                }
            }
            if group.failed + group.cancelled + group.active > 0 {
                TagFlow(gap: 7) {
                    if group.failed > 0 {
                        outcome(group.failed, "failed", .failed, .coral, "exclamationmark.circle")
                    }
                    if group.active > 0 { outcome(group.active, "active", .active, .brand, "waveform") }
                    if group.cancelled > 0 { outcome(group.cancelled, "cancelled", .cancelled, .mutedInk, "xmark.circle") }
                    if let date = group.latestFailure?.finishedAt {
                        Text("Last failure \(date.formatted(date: .abbreviated, time: .shortened))")
                            .font(.system(size: 12)).foregroundStyle(.mutedInk).padding(.vertical, 4)
                    }
                }
            }
        }.panel(padding: compact ? 14 : 17)
    }

    private func outcome(_ count: Int, _ label: String, _ filter: ConnectionReport.Filter, _ tint: Color,
                         _ icon: String) -> some View {
        Button { select(.init(group.id, filter)) } label: {
            InfoTag("\(count) \(label)", symbol: icon, color: tint)
        }.buttonStyle(.plain).help("Show \(label) runs")
    }

    private func modelRow(_ row: ConnectionReport.Timing) -> some View {
        let title = ConnectionFormat.model(row.id)
        let elapsed = ConnectionFormat.duration(row.medianSeconds)
        let output = row.medianOutputTokens == nil ? "—" : ConnectionFormat.number(row.medianOutputTokens) + " tok"
        let incomplete = row.reportingOutput < row.sampled
        return Button {
            select(.init(group.id, row.sampled == 0 ? .completed : .timed, model: row.id))
        } label: {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).foregroundStyle(.mutedInk)
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                HStack(spacing: 6) {
                    if !compact {
                        GeometryReader { size in
                            Capsule().fill(.wash)
                            if let seconds = row.medianSeconds, seconds > 0 && longest > 0 {
                                Capsule().fill(.iris).frame(width: size.size.width * min(1, seconds / longest))
                            }
                        }.frame(height: 6).accessibilityHidden(true)
                    }
                    Text(elapsed).fontWeight(.semibold).frame(minWidth: compact ? nil : 64, alignment: .trailing)
                }.frame(width: timeWidth, alignment: .trailing)
                Text("\(row.sampled) of \(row.completed)").foregroundStyle(.mutedInk)
                    .frame(width: sampleWidth, alignment: .trailing)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(output)
                    if incomplete {
                        Text("\(row.reportingOutput) of \(row.sampled) reported")
                            .font(.system(size: 11)).foregroundStyle(.mutedInk)
                    }
                }.frame(width: outputWidth, alignment: .trailing)
            }.monospacedDigit().lineLimit(1).padding(.top, 8).frame(minHeight: 31).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel("\(title), median time \(elapsed), \(row.sampled) of \(row.completed) sampled, median output \(output), \(row.reportingOutput) reports")
            .help("\(title)\n\(row.timed) with valid times\n\(row.sampled == 0 ? "View completed runs" : "Open the timing sample")")
    }
}
