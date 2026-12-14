import SwiftUI
import DaymarkCore

struct MemoryCollectionDetail: View {
    private enum Version { case changes, saved, disk, evidence }
    let plan: MemoryCollection.Plan
    let row: MemoryCollection.Row
    @State private var version: Version
    @State private var diff: MemoryCollectionDiff?
    @State private var tooLong = false
    @State private var spaces = false

    private var both: Bool { row.saved != nil && row.incoming != nil && row.status != .same }

    init(plan: MemoryCollection.Plan, row: MemoryCollection.Row) {
        self.plan = plan
        self.row = row
        let compare = row.saved != nil && row.incoming != nil && row.status != .same
        _version = State(initialValue: compare ? .changes : row.saved == nil ? .disk : .saved)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                if row.saved != nil {
                    Picker("Version", selection: $version) {
                        if both { Text("Changes").tag(Version.changes) }
                        Text("Saved").tag(Version.saved)
                        if both { Text("On disk").tag(Version.disk) }
                        Text("Evidence").tag(Version.evidence)
                    }.labelsHidden().pickerStyle(.segmented).fixedSize().accessibilityLabel("Version")
                    if version == .changes, diff != nil {
                        Toggle("Spaces", isOn: $spaces).toggleStyle(.checkbox).font(.callout).fixedSize()
                            .help("Show spaces, tabs and line endings")
                            .accessibilityLabel("Show spaces, tabs and line endings")
                    }
                } else {
                    Text("On disk").font(.headline)
                    Text("\(row.bytes.formatted()) bytes").font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
                Spacer(minLength: 2)
                InfoTag(row.status.rawValue, color: row.status.tint)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    Text(verbatim: row.name).font(.system(.callout, design: .monospaced)).textSelection(.enabled)
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    if let issue = row.issue {
                        MemoryNotice(issue.rawValue, symbol: "info.circle", color: row.status.tint)
                    }
                    if version == .evidence {
                        MemoryCollectionQuotes(plan: plan, file: row.id)
                    } else if both, version == .changes {
                        changes
                    } else {
                        let content = both && version == .disk ? row.incoming : row.saved ?? row.incoming
                        if let content { MemoryPagedText(value: content).id(version) }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
            }.id(version)
        }
        .padding(.horizontal, 17).padding(.top, 14)
        .task(id: row.id) {
            guard both else { return }
            let reviewed = row
            let job = Task.detached(priority: .userInitiated) { try MemoryCollectionDiff(reviewed) }
            do {
                let value = try await withTaskCancellationHandler { try await job.value } onCancel: { job.cancel() }
                guard !Task.isCancelled else { return }
                diff = value
            } catch { if !Task.isCancelled { tooLong = true } }
        }
    }

    @ViewBuilder private var changes: some View {
        if tooLong {
            MemoryNotice("This file exceeds 2,000 lines or 12 KiB on one line. Select Saved or On disk to read each version in full.")
        } else if let diff {
            ForEach(diff.changes.indices, id: \.self) { index in
                let change = diff.changes[index]
                MemoryCollectionChange(diff: diff, change: change, spaces: spaces)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 100)
        }
    }
}

private struct MemoryCollectionChange: View {
    let diff: MemoryCollectionDiff
    let change: WatchChange
    let spaces: Bool

    private var earlier: WatchLine? { change.left.map { diff.before[$0] } }
    private var fresh: WatchLine? { change.right.map { diff.after[$0] } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(change.label).fontWeight(.medium)
                if change.repeated { InfoTag("Repeated line", color: .mutedInk, dense: true) }
                Spacer(minLength: 4)
                if let endings = change.endings {
                    Text(endings.count == 1 ? "1 line" : "\(endings.count) lines")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
            }
            if let earlier { line(earlier, saved: true, comparedWith: fresh) }
            if let fresh { line(fresh, saved: false, comparedWith: earlier) }
            if let pairs = change.endings, pairs.count > 1 {
                DisclosureGroup("All line endings") {
                    LazyVStack(spacing: 6) {
                        ForEach(pairs, id: \.left) { pair in
                            let old = diff.before[pair.left]
                            let new = diff.after[pair.right]
                            HStack(spacing: 8) {
                                Text("Line \(old.number)").frame(width: 75, alignment: .trailing)
                                Text(old.endingLabel).frame(width: 74, alignment: .trailing)
                                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                                Text("Line \(new.number)").frame(width: 75, alignment: .trailing)
                                Text(new.endingLabel).frame(width: 74, alignment: .trailing)
                            }.monospacedDigit()
                        }
                    }.padding(.vertical, 6)
                }.font(.callout)
            }
            if change.kind == .edited, let earlier, let fresh, earlier.text == fresh.text {
                Label("These spellings look alike but use different Unicode bytes.", systemImage: "character.cursor.ibeam")
                    .font(.callout).foregroundStyle(.amber).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(12)
            .background(.paper, in: RoundedRectangle(cornerRadius: 11))
            .overlay(RoundedRectangle(cornerRadius: 11).strokeBorder(.line))
    }

    private func line(_ value: WatchLine, saved: Bool, comparedWith peer: WatchLine?) -> some View {
        let color = saved ? Color.coral : Color.good
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            Text(saved ? "Saved" : "On disk").font(.caption.weight(.medium)).foregroundStyle(color)
                .frame(width: 42, alignment: .leading)
            Text(value.number.formatted()).font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                .frame(width: 32, alignment: .trailing).accessibilityLabel("Line \(value.number)")
            VStack(alignment: .leading, spacing: 5) {
                if value.text.isEmpty {
                    Text("Blank line").font(.callout).italic().foregroundStyle(.mutedInk)
                } else {
                    Text(emphasis(value.text, peer: peer?.text, color: color))
                        .font(.system(.body, design: .monospaced)).textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if spaces || peer?.ending != value.ending {
                    InfoTag(value.endingLabel, symbol: "return", color: .mutedInk, dense: true)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.padding(8).background(color.opacity(0.055), in: RoundedRectangle(cornerRadius: 7))
    }

    private func emphasis(_ text: String, peer: String?, color: Color) -> AttributedString {
        func visible(_ value: String) -> String {
            let clean = value.replacingOccurrences(of: "\u{feff}", with: "⟨BOM⟩")
            guard spaces else { return clean }
            return clean.replacingOccurrences(of: "\t", with: "⇥")
                .replacingOccurrences(of: " ", with: "␣").replacingOccurrences(of: "\u{00a0}", with: "⍽")
        }
        let regions = WatchEmphasis(text, beside: peer ?? "")
        var selected = AttributedString(visible(regions.changed))
        selected.backgroundColor = color.opacity(0.16)
        selected.inlinePresentationIntent = .stronglyEmphasized
        return AttributedString(visible(regions.prefix)) + selected + AttributedString(visible(regions.suffix))
    }
}
