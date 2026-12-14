import DaymarkCore
import SwiftUI

struct FileClaimMeter: View {
    let target: FileClaimDestination
    let counts: FileClaimCounts
    var compact = false
    var selected = false
    let action: () -> Void

    var body: some View {
        let value = target.amount(counts)
        let color = value > 0 || selected ? target.color : Color.mutedInk
        Button(action: action) {
            VStack(alignment: .leading, spacing: compact ? 2 : 5) {
                HStack(spacing: 5) {
                    if !compact { Image(systemName: target.symbol).font(.system(size: 12, weight: .medium)) }
                    Spacer(minLength: 0)
                    Text(value.formatted()).font(.system(size: compact ? 17 : 22, weight: .semibold))
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                Text(compact && target == .ready ? "Ready" : target.title)
                    .font(.system(size: compact ? 11.5 : 12.5, weight: .medium))
                    .lineLimit(1).minimumScaleFactor(0.84).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .foregroundStyle(color).padding(.horizontal, compact ? 7 : 12).padding(.vertical, compact ? 6 : 9)
            .background(color.opacity(selected ? 0.15 : 0.08), in: RoundedRectangle(cornerRadius: compact ? 8 : 12))
            .overlay {
                if selected { RoundedRectangle(cornerRadius: 12).strokeBorder(color, lineWidth: 1.5) }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
            .accessibilityLabel(target.unit).accessibilityValue(value.formatted())
            .accessibilityAddTraits(selected ? .isSelected : [])
            .help("Show \(value.formatted()) \(target.unit)")
    }
}

struct FileClaimWidget: View {
    @EnvironmentObject private var model: Workspace
    var owners = false
    var glance = false

    private struct Row {
        let board: FileClaimBoard
        let title: String
        let detail: String
        let quantity: String
        let color: Color
        let target: FileClaimDestination
    }

    var body: some View {
        let indexes = model.fileClaimIndexes
        let counts = FileClaimCounts(indexes)
        Group {
            if !model.enabled(.agents) {
                setup("Enable Agents", detail: "Identify workers before sharing a claim.") { model.go(.settings, section: .modules) }
            } else if indexes.isEmpty {
                if owners {
                    setup("Open worker status", detail: "Choose the workers you want to coordinate.") {
                        model.go(.agents, section: .workerStatus)
                    }
                } else {
                    setup("Add repository", detail: "Use one name across all branches.") { model.showClaims(.newRepository) }
                }
            } else if glance {
                let target: FileClaimDestination = owners ? .owners :
                    counts.blocked > 0 ? .blocked : counts.review > 0 ? .review : counts.ready > 0 ? .ready : .owners
                GlanceLabel(target.shortLabel, value: target.amount(counts).formatted(), symbol: target.symbol, color: target.color) {
                    model.showClaims(target)
                }
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    if owners {
                        Button { model.showClaims(.owners) } label: {
                            HStack {
                                Text("Files held").fontWeight(.medium)
                                Spacer(minLength: 0)
                                Text(counts.files.formatted()).font(.system(size: 22, weight: .semibold)).monospacedDigit()
                            }.foregroundStyle(.tide).padding(.horizontal, 10).frame(height: 47)
                                .background(Color.tide.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
                        }.buttonStyle(.plain).help("See files by owner")
                    } else {
                        HStack(spacing: 5) {
                            meter(.blocked, counts)
                            meter(.ready, counts)
                            meter(.review, counts)
                        }
                    }
                    let rows = rows(indexes)
                    if rows.isEmpty {
                        if owners {
                            setup("Open worker status", detail: "No files held.") { model.go(.agents, section: .workerStatus) }
                        } else {
                            setup("Open file claims", detail: "No waiting requests or reviews.") { model.showClaims(.all) }
                        }
                    } else {
                        ForEach(Array(rows.prefix(3).enumerated()), id: \.offset) { offset, row in
                            if offset > 0 { Divider() }
                            line(row)
                        }
                    }
                    Spacer(minLength: 0)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func meter(_ target: FileClaimDestination, _ counts: FileClaimCounts) -> some View {
        FileClaimMeter(target: target, counts: counts, compact: true) { model.showClaims(target) }
    }

    private func line(_ row: Row) -> some View {
        Button { model.showClaims(row.target, board: row.board.id) } label: {
            HStack(spacing: 5) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: row.title).fontWeight(.medium).truncationMode(.middle)
                    Text(verbatim: row.detail).font(.system(size: 11.5)).foregroundStyle(.mutedInk)
                }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(row.quantity).font(.callout).monospacedDigit().foregroundStyle(row.color).fixedSize()
                Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.mutedInk)
            }.frame(height: 36).contentShape(Rectangle())
        }.buttonStyle(.plain).help(row.title + "\n" + row.detail + "\n" + row.board.name)
    }

    private func setup(_ title: String, detail: String, action: @escaping () -> Void) -> some View {
        VStack(spacing: 7) {
            if !glance {
                Text(detail).font(.callout).multilineTextAlignment(.center).foregroundStyle(.mutedInk)
            }
            Button(title, action: action).buttonStyle(.plain).foregroundStyle(.brand)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func rows(_ indexes: [FileClaimIndex]) -> [Row] {
        var result = [Row]()
        if !owners {
            for index in indexes {
                var seen = Set<String>()
                let conflicts = index.blocked.flatMap(\.conflicts)
                var requesters = [String: Set<UUID>]()
                for entry in index.blocked {
                    for clash in entry.conflicts { requesters[clash.held, default: []].insert(entry.id) }
                }
                for conflict in conflicts where seen.insert(conflict.held).inserted {
                    let name = index.entry(conflict.ownerID)?.label ?? "Former worker"
                    let count = requesters[conflict.held]?.count ?? 0
                    result.append(Row(board: index.board, title: conflict.held, detail: "Held by \(name)",
                                      quantity: "\(count) waiting", color: .amber,
                                      target: .dispute(owner: conflict.ownerID, path: conflict.held)))
                    if result.count == 3 { return result }
                }
            }
        }
        for index in indexes {
            for entry in (owners ? index.owners : index.entries.filter { $0.conflicts.isEmpty && ($0.review != nil || $0.ready) }) {
                let files = entry.slot.held?.paths.count ?? 0
                let amount = files == 1 ? "1 file" : "\(files) files"
                result.append(Row(board: index.board, title: entry.label, detail: index.board.name,
                                  quantity: owners ? amount : entry.state.0, color: owners ? .tide : entry.state.1,
                                  target: .worker(entry.id)))
                if result.count == 3 { return result }
            }
        }
        return result
    }
}
