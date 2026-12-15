import SwiftUI
import DaymarkCore

struct ShortlistComparison: View {
    let review: ShortlistReview
    let prefer: (UUID, UUID) -> Void
    private var plan: TaskShortlist { review.plan }

    var body: some View {
        if plan.isSettled {
            let total = plan.guaranteed.compactMap { review.originals[$0]?.duration }.reduce(0, +)
            HStack {
                Label("Shortlist ready", systemImage: "checkmark.circle.fill")
                    .font(.headline).foregroundStyle(.good)
                Spacer()
                InfoTag(Display.minutes(total) + " total", symbol: "clock", color: .tide)
            }
            Text("Select these tasks to use Move or Edit in the list. Their dates and priorities stay as they are.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        } else if let pair = plan.next,
                  let left = review.originals[pair.left], let right = review.originals[pair.right] {
            HStack {
                Text("Which would you finish first?").font(.headline)
                Spacer()
                InfoTag(plan.comparisonCount == 1 ? "1 choice" : "\(plan.comparisonCount) choices",
                        color: .mutedInk, dense: true)
                if plan.skippedCount > 0 { InfoTag("\(plan.skippedCount) skipped", color: .amber, dense: true) }
            }
            HStack(spacing: 12) {
                ShortlistChoice(task: left, number: 1) { prefer(left.id, right.id) }
                ShortlistChoice(task: right, number: 2) { prefer(right.id, left.id) }
            }
        } else {
            Label("Only skipped pairs remain", systemImage: "arrow.clockwise").font(.headline)
            Text("Review skipped pairs to fill the remaining places. Your earlier choices still count.")
                .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        }
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    VStack(alignment: .leading, spacing: 9) {
                        group(.guaranteed, "Confirmed", color: .good)
                        group(.possible, "Still possible", color: .brand)
                        group(.out, "Outside the shortlist", color: .mutedInk)
                    }.padding(.horizontal, 14).padding(.vertical, 9)
                } header: { rankHeader }
            }
        }.clipShape(RoundedRectangle(cornerRadius: 17)).panel(padding: 0)
    }

    private var rankHeader: some View {
        VStack(spacing: 0) {
            HStack {
                Text("Possible ranks").fontWeight(.medium)
                Image(systemName: "info.circle")
                    .help("The range shows the best and worst position still possible. A task is confirmed when even its worst rank fits.")
                Spacer()
                Text("Estimate").frame(width: 64, alignment: .trailing)
                Text("Rank").frame(width: 54, alignment: .trailing)
            }
            .font(.system(size: 12)).foregroundStyle(.mutedInk)
            .padding(.horizontal, 14).padding(.vertical, 8)
            Divider()
        }.background(.paper)
    }

    @ViewBuilder private func group(_ status: TaskShortlist.Status, _ label: String, color: Color) -> some View {
        let rows = plan.rows.filter { $0.status == status }
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 5) {
                Text("\(label) (\(rows.count))").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(color).accessibilityAddTraits(.isHeader)
                ForEach(rows) { row in
                    if let task = review.originals[row.id] {
                        let fixed = row.earliest == row.latest
                        HStack {
                            Text(verbatim: task.title).lineLimit(1).help(task.title)
                            Spacer(minLength: 0)
                            Text(Display.minutes(task.duration))
                                .foregroundStyle(.mutedInk).frame(width: 64, alignment: .trailing)
                            Text(fixed ? "\(row.earliest)" : "\(row.earliest)–\(row.latest)")
                                .frame(width: 54, alignment: .trailing)
                                .accessibilityLabel(fixed ? "Rank \(row.earliest)" : "Ranks \(row.earliest) through \(row.latest)")
                        }
                        .font(.system(size: 13)).monospacedDigit().accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }
}

private struct ShortlistChoice: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let number: Int
    let choose: () -> Void
    @State private var hover = false
    private var reason: String { task.waitsFor.isEmpty ? "No prerequisites" : "Prerequisites complete" }
    private var project: String {
        guard let id = task.projectID else { return "No project" }
        return model.item(Project.self, id: id)?.name ?? "Project unavailable"
    }
    private var planned: String {
        guard let day = task.day else { return "Unscheduled" }
        let clock = task.minute.map { "  " + Display.time($0) } ?? ""
        return dateLabel(day) + clock
    }
    private var deadline: String { task.deadline.map(dateLabel) ?? "None" }
    private func dateLabel(_ day: Date) -> String {
        if Calendar.current.isDate(day, equalTo: model.now, toGranularity: .year) {
            return day.formatted(.dateTime.weekday().month(.abbreviated).day())
        }
        return day.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        Button(action: choose) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    Text(String(number)).font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.brand).frame(width: 21, height: 21)
                        .background(.brand.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    Text(verbatim: project).lineLimit(1).foregroundStyle(.mutedInk)
                    Spacer(minLength: 0)
                    InfoTag(Display.minutes(task.duration), symbol: "clock", color: .tide, dense: true).fixedSize()
                }
                Text(verbatim: task.title).font(.system(size: 16, weight: .semibold))
                    .lineLimit(2, reservesSpace: true).multilineTextAlignment(.leading)
                detail("Deadline", deadline)
                detail("Planned", planned)
                Label(reason, systemImage: "checkmark.circle").foregroundStyle(.good)
            }
            .font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
            .panel(padding: 13)
            .overlay(RoundedRectangle(cornerRadius: 17).strokeBorder(Color.brand, lineWidth: hover ? 1.5 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hover = $0 }
        .keyboardShortcut(number == 1 ? "1" : "2", modifiers: [])
        .help("Choose \(task.title) (\(number))")
        .accessibilityLabel("Choice \(number), \(task.title)")
        .accessibilityValue("\(project), \(task.duration) minutes, deadline \(deadline), planned \(planned), \(reason)")
        .accessibilityHint("Prefer this task in the shortlist")
    }

    private func detail(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.mutedInk)
            Spacer(minLength: 4)
            Text(value).fontWeight(.medium).monospacedDigit().lineLimit(1).help(value)
        }
    }
}
