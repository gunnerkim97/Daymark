import SwiftUI
import DaymarkCore

/// These examples use the same per-item decisions as their pages. They have
/// no access to the workspace, stored diary entries, providers or clipboard.
struct GuideDiary: View {
    @State private var moment = 0
    private var prompt: String {
        let now = Date()
        var item = WorkItem(title: "Hang the prints")
        item.day = now
        if moment == 1 { item.completedAt = now }
        if moment == 2 { item.completedAt = Calendar.current.date(byAdding: .day, value: -7, to: now) }
        return DiaryMoment(task: item)?.writingPrompt(for: DiaryDay.key(now)) ?? ""
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("When", selection: $moment) {
                Text("Planned").tag(0)
                Text("Completed").tag(1)
                Text("Last week").tag(2)
            }.pickerStyle(.segmented).labelsHidden()
            GuideCaption("Writing prompt on this Mac", "pencil")
            Text(verbatim: prompt).fontWeight(.medium).lineLimit(3)
                .frame(maxWidth: .infinity, minHeight: 35, alignment: .topLeading)
        }
    }
}

struct GuideMemory: View {
    @State private var trust = MemoryTrust.proposal
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Use UV glass for the print").fontWeight(.semibold)
                Spacer()
                InfoTag(trust.label, color: trust.tint, dense: true)
            }
            Picker("Review a worker proposal", selection: $trust) {
                Text("Later").tag(MemoryTrust.proposal)
                Text("Confirm").tag(MemoryTrust.confirmed)
                Text("Reject").tag(MemoryTrust.rejected)
            }.pickerStyle(.segmented).labelsHidden()
            Label(trust.established ? "Eligible for the next briefing" :
                    trust == .rejected ? "In history and excluded from the briefing" : "In Review until you decide",
                  systemImage: trust.established ? "checkmark.circle" : trust == .rejected ? "minus.circle" : "clock")
                .foregroundStyle(trust.established ? Color.good : .mutedInk)
        }
    }
}

struct GuideWriting: View {
    @State private var latest = true
    private let section = ManuscriptSection(title: "Opening", body: "The exhibition opens Monday.")
    var body: some View {
        let change = WritingChange.prose(section, replacement: "The exhibition opens Friday.").first
        VStack(alignment: .leading, spacing: 10) {
            Picker("Compare versions", selection: $latest) {
                Text("Saved version").tag(false)
                Text("Current draft").tag(true)
            }.pickerStyle(.segmented).labelsHidden()
            if let change {
                HStack(spacing: 0) {
                    let fragments = latest ? change.runs.after : change.runs.before
                    ForEach(fragments.indices, id: \.self) { i in
                        let run = fragments[i]
                        Text(verbatim: run.text).fontWeight(run.changed ? .semibold : .regular)
                            .background(run.changed ? (latest ? Color.tide : .coral).opacity(0.18) : .clear)
                    }
                }.accessibilityElement(children: .combine)
                GuideCaption(latest ? "Added in the draft" : "Only in the saved version",
                             latest ? "plus.circle" : "minus.circle")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct GuideFigures: View {
    @State private var smaller = true
    @State private var approved = false
    private var comparison: FigureComparison? {
        let count = smaller ? "2,500" : "25,000"
        guard let pair = try? FigureComparison(title: "Prints", original: "초판 2만 5천 부",
                                               draft: "First printing \(count) copies") else { return nil }
        return approved ? try? pair.approve(.copies, enabled: true) : pair
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("초판 2만 5천 부").fontWeight(.semibold)
                Spacer()
                if let result = comparison?.rows.first?.result {
                    if !approved { InfoTag("Check units", color: .amber) }
                    else if result == .same { InfoTag("Equal counts", color: .tide) }
                    else { InfoTag("Different counts", color: .coral) }
                }
            }
            Picker("First printing", selection: $smaller) {
                Text("2,500 copies").tag(true)
                Text("25,000 copies").tag(false)
            }.pickerStyle(.segmented).labelsHidden().monospacedDigit()
            Toggle("Read 부 as copies in this example", isOn: $approved)
        }
    }
}

struct GuideTrials: View {
    @State private var required = false
    var body: some View {
        let checks = [TrialCheck("Names a source", required: required), TrialCheck("Gives the date"), TrialCheck("Uses the right format")]
        let a = TrialScore([false, true, true]), b = TrialScore([true, false, false])
        let verdict = TrialGrade.scored(a: a, b: b).verdict(checks)
        VStack(spacing: 7) {
            row("A", a, checks)
            row("B", b, checks)
            Divider()
            HStack(spacing: 6) {
                Toggle("Require a source", isOn: $required)
                Spacer()
                if let verdict { InfoTag(verdict.label, color: .tide) }
            }
        }
    }
    private func row(_ name: String, _ score: TrialScore, _ checks: [TrialCheck]) -> some View {
        HStack(spacing: 8) {
            Text(name).fontWeight(.semibold).frame(width: 19)
            Text(score.passed[0] ? "Source included" : "No source").foregroundStyle(.mutedInk)
            Spacer()
            if score.disqualified(by: checks) { InfoTag("Out", color: .coral, dense: true) }
            Text("\(score.points) / \(checks.count)").monospacedDigit().frame(width: 44, alignment: .trailing)
        }.frame(height: 21)
    }
}
