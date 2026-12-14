import SwiftUI
import DaymarkCore

struct AnswerComparisonSources: View {
    @EnvironmentObject private var model: Workspace
    let receipt: AnswerComparison.Receipt
    let prompt: String
    let reopen: (AnswerComparisonGroup) -> Void

    var body: some View {
        let saved = receipt.passages(in: prompt)
        let originals = receipt.references.compactMap { ref -> AgentRun? in
            guard let run = model.item(AgentRun.self, id: ref.runID), ref.matches(run) else { return nil }
            return run
        }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Source answers").font(.system(size: 15, weight: .semibold))
                Spacer()
                if originals.count == receipt.references.count, let first = originals.first {
                    Button("Compare again", systemImage: "rectangle.split.2x1") {
                        var group = AnswerComparisonGroup(id: first.teamBatchID ?? first.taskID ?? first.id,
                                                          title: first.taskTitle(in: model) ?? first.title,
                                                          runs: originals, initialSelection: originals.map(\.id))
                        for ref in receipt.references {
                            group.initialPassages[ref.runID] = .init(ref.runID, start: ref.start, count: ref.count)
                        }
                        reopen(group)
                    }.help("Reopen the reviewed passages. Choose a new destination and goal before sending.")
                }
            }
            ForEach(receipt.references, id: \.runID) { ref in
                let original = model.item(AgentRun.self, id: ref.runID)
                let current = originals.contains { $0.id == ref.runID }
                HStack(alignment: .top, spacing: 10) {
                    if let passage = saved?[ref.label] {
                        DisclosureGroup {
                            Text(verbatim: passage).textSelection(.enabled).lineSpacing(3)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(10).background(.wash, in: RoundedRectangle(cornerRadius: 9))
                        } label: {
                            source(original, ref: ref, current: current)
                        }.help("Read the saved passage for source " + ref.label)
                    } else { source(original, ref: ref, current: current) }
                    if let original {
                        IconButton("Open run for source " + ref.label, "arrow.up.right") {
                            model.go(.agents, id: original.id)
                        }
                    } else {
                        Color.clear.frame(width: 28, height: 28).accessibilityHidden(true)
                    }
                }
            }
            Text(saved == nil ? "Check model citations against the text saved under Request."
                              : "Expand a source to check a citation against the passage saved with this request.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }.panel()
    }

    private func source(_ run: AgentRun?, ref: AnswerComparison.Reference, current: Bool) -> some View {
        HStack(spacing: 9) {
            AnswerLetter(label: ref.label)
            if let run {
                Text(run.teamMemberName ?? run.agent).lineLimit(1).fontWeight(.medium)
                if !current { InfoTag("Changed", color: .amber, dense: true) }
            } else {
                Text("Original unavailable").foregroundStyle(.mutedInk)
            }
            Spacer()
            Text("\(ref.count.formatted()) characters").font(.callout.monospacedDigit()).foregroundStyle(.mutedInk)
        }
    }
}
