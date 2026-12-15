import SwiftUI

struct PocketShortlistComparison: View {
    let round: PocketShortlistRound
    let projects: [UUID: String]
    let change: ((inout TaskShortlist) throws -> Void) -> Void
    let open: (UUID) -> Void
    @Environment(\.dynamicTypeSize) private var typeSize
    @ScaledMetric(relativeTo: .subheadline) private var rankWidth: CGFloat = 56
    private var plan: TaskShortlist { round.plan }

    var body: some View {
        List {
            Section {
                if plan.isSettled {
                    let minutes = plan.guaranteed.compactMap { round.originals[$0]?.duration }.reduce(0, +)
                    Label("Shortlist ready", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(.teal)
                    LabeledContent("Total estimate", value: ScheduleStyle.duration(minutes)).monospacedDigit()
                    Text("Tap a confirmed task to review its details. Nothing has been scheduled or reprioritized.")
                        .font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ProgressView(value: Double(plan.guaranteed.count), total: Double(plan.target)) {
                        LabeledContent("Confirmed", value: "\(plan.guaranteed.count) of \(plan.target)")
                            .font(.subheadline.weight(.medium)).monospacedDigit()
                    }
                    .accessibilityLabel("Confirmed places")
                    .accessibilityValue("\(plan.guaranteed.count) of \(plan.target)")
                }
            }

            if let pair = plan.next, let left = round.originals[pair.left], let right = round.originals[pair.right] {
                Section {
                    ShortlistPairLayout(stack: typeSize.isAccessibilitySize) {
                        choice(left, over: right, number: 1)
                        choice(right, over: left, number: 2)
                    }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                } header: {
                    Text("Which would you finish first?")
                        .textCase(nil).font(.headline).foregroundStyle(.primary)
                }
            } else if !plan.isSettled {
                Section {
                    Label("Only skipped pairs remain", systemImage: "arrow.clockwise").font(.headline)
                    Text("Review the skipped pairs to fill the remaining places. Your earlier choices still count.")
                        .foregroundStyle(.secondary)
                }
            }

            group(.guaranteed, title: "Confirmed")
            group(.possible, title: "Still possible")
            group(.out, title: "Outside the shortlist")
            Section {
                Text("Ranks show the best and worst places still possible. A task is confirmed when even its lowest position fits.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .safeAreaInset(edge: .bottom) { controls }
    }

    private func choice(_ task: WorkItem, over other: WorkItem, number: Int) -> some View {
        let project = task.projectID.map { projects[$0] ?? "Unavailable project" } ?? "No project"
        let deadline = task.deadline?.formatted(date: .abbreviated, time: .omitted) ?? "None"
        let planned = task.day.map { day in
            day.formatted(date: .abbreviated, time: .omitted) + (task.minute.map { "  " + ScheduleStyle.time($0) } ?? "")
        } ?? "Unscheduled"
        let reason = task.waitsFor.isEmpty ? "No prerequisites" : "Prerequisites complete"
        return Button {
            change { try $0.prefer(task.id, over: other.id) }
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack {
                    Text(String(number)).font(.headline.monospacedDigit())
                        .foregroundStyle(.tint).padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
                    Text(project).font(.subheadline).foregroundStyle(.secondary).lineLimit(2)
                    Spacer(minLength: 0)
                    Text(ScheduleStyle.duration(task.duration)).font(.subheadline.weight(.medium))
                        .foregroundStyle(.teal).monospacedDigit().fixedSize(horizontal: !typeSize.isAccessibilitySize, vertical: true)
                }
                Text(task.title).font(.headline)
                Spacer(minLength: 0)
                LabeledContent("Deadline", value: deadline)
                LabeledContent("Planned", value: planned)
                Label(reason, systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            .font(.subheadline).monospacedDigit().multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
            .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Color.accentColor.opacity(0.35)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(number == 1 ? "1" : "2", modifiers: [])
        .accessibilityIdentifier("shortlist.choose.\(number)")
        .accessibilityLabel("Choice \(number), \(task.title)")
        .accessibilityValue("\(project), \(task.duration) minutes, deadline \(deadline), planned \(planned), \(reason)")
        .accessibilityHint("Prefer this task in the shortlist")
    }

    @ViewBuilder private func group(_ status: TaskShortlist.Status, title: String) -> some View {
        let rows = plan.rows.filter { $0.status == status }
        if !rows.isEmpty {
            Section {
                ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                    if let task = round.originals[row.id] {
                        if status == .guaranteed && plan.isSettled {
                            Button { open(task.id) } label: {
                                rankedTask(task, row: row).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Open \(task.title)")
                            .accessibilityValue("\(task.duration) minutes, \(rankLabel(row))")
                            .accessibilityIdentifier("shortlist.result.\(index)")
                        } else {
                            rankedTask(task, row: row).accessibilityElement(children: .combine)
                        }
                    }
                }
            } header: {
                HStack {
                    Text(title)
                    Spacer()
                    Text("Rank")
                }
            }
        }
    }

    private func rankedTask(_ task: WorkItem, row: TaskShortlist.Row) -> some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
                                                  : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 10))
        let fixed = row.earliest == row.latest
        return layout {
            ShortlistTaskSummary(task: task, projects: projects)
            Text(fixed ? "\(row.earliest)" : "\(row.earliest)–\(row.latest)")
                .font(.subheadline.weight(.medium)).monospacedDigit()
                .foregroundStyle(row.status == .guaranteed ? Color.accentColor : Color.secondary)
                .frame(width: typeSize.isAccessibilitySize ? nil : rankWidth, alignment: .trailing)
                .accessibilityLabel(rankLabel(row))
        }.frame(minHeight: 44)
    }

    private func rankLabel(_ row: TaskShortlist.Row) -> String {
        row.earliest == row.latest ? "Rank \(row.earliest)" : "Ranks \(row.earliest) through \(row.latest)"
    }

    private var controls: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout())
        return layout {
            Button("Undo", systemImage: "arrow.uturn.backward") { change { $0.undo() } }
                .keyboardShortcut("z", modifiers: .command).disabled(!plan.canUndo)
                .accessibilityIdentifier("shortlist.undo")
            if !typeSize.isAccessibilitySize { Spacer() }
            if let _ = plan.next {
                Button("Skip") { change { $0.skip() } }
                    .keyboardShortcut("s", modifiers: []).accessibilityIdentifier("shortlist.skip")
            } else if !plan.isSettled {
                Button("Review skipped") { change { $0.resumeSkipped() } }
                    .keyboardShortcut("s", modifiers: []).accessibilityIdentifier("shortlist.resume")
            } else if let first = plan.guaranteed.first, plan.target == 1 {
                Button("Open task") { open(first) }
                    .keyboardShortcut(.return, modifiers: .command)
            }
        }
        .buttonStyle(.bordered).controlSize(.large)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(.bar)
    }
}

/// Give both alternatives the same space, even for very different titles.
/// Measure actual sheet width, since an iPad can also be in a narrow split.
private struct ShortlistPairLayout: Layout {
    let stack: Bool
    let spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        let vertical = stack || width < 460
        let cardWidth = vertical ? width : (width - spacing) / 2
        let size = ProposedViewSize(width: cardWidth, height: nil)
        let height = subviews.map { $0.sizeThatFits(size).height }.max() ?? 0
        return CGSize(width: width, height: vertical ? height * 2 + spacing : height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let vertical = stack || bounds.width < 460
        let width = vertical ? bounds.width : (bounds.width - spacing) / 2
        let height = vertical ? (bounds.height - spacing) / 2 : bounds.height
        for (index, view) in subviews.enumerated() {
            let x = bounds.minX + (vertical ? 0 : CGFloat(index) * (width + spacing))
            let y = bounds.minY + (vertical ? CGFloat(index) * (height + spacing) : 0)
            view.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: .init(width: width, height: height))
        }
    }
}
