import SwiftUI
import DaymarkCore

/// The user can opt back into a manual start by changing the date or time.
/// Changes to links, hours or calendar events are checked at commit.
struct SuggestedTime: Equatable {
    let day: Date?
    let minute: Int?
    let duration: Int

    init(item: WorkItem) {
        day = item.day
        minute = item.minute
        duration = item.duration
    }

    @MainActor
    func validate(_ item: WorkItem, in model: Workspace, hours: Range<Int>, gap: Int) throws {
        guard let day, let minute, self == SuggestedTime(item: item),
              model.enabled(.planner), model.enabled(.tasks) else {
            throw DaymarkError("Choose another time or set a start manually.")
        }
        if let until = item.recurrence?.until, day > until {
            throw DaymarkError("Choose an opening before this series ends.")
        }
        let change = PlannerChange(item, day: day, minute: minute)
        try model.calendarConnection.check([change], allowConflicts: false)
        let tasks = try model.db.all(WorkItem.self) + model.calendarConnection.blocks
        let hoursProfile = try WorkHours.active(in: model.db)
        let request = PlannerRequest(day: day, start: hours.lowerBound, end: hours.upperBound,
                                     gap: gap, workHours: hoursProfile)
        try Planner().checkOpening(change, tasks: tasks, request: request)
    }
}

struct ScheduleWarnings: View {
    let warnings: [String]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("Check the schedule", systemImage: "exclamationmark.triangle")
                    .font(.callout.weight(.semibold)).foregroundStyle(.amber)
                Spacer()
                if warnings.count > 1 {
                    Button(expanded ? "Show first" : "Show all \(warnings.count)") { expanded.toggle() }
                        .buttonStyle(.plain).font(.callout).foregroundStyle(.brand)
                }
            }
            ForEach(Array(warnings.prefix(expanded ? warnings.count : 1).enumerated()), id: \.offset) { index, warning in
                if index > 0 { Divider() }
                Text(warning).font(.callout).lineLimit(3).help(warning)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(10)
            .background(Color.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
}

struct CaptureScheduleNotice: View {
    @EnvironmentObject private var model: Workspace
    let task: WorkItem
    let open: () -> Void
    @State private var notice: (Input, String)?
    private struct Input: Equatable {
        let position: SuggestedTime
        let tasks: UUID?
        let hours: UUID?
        let calendar: Date?
        let ready: Bool
    }
    var body: some View {
        let connection = model.calendarConnection
        let day = task.day ?? model.now
        let input = Input(position: SuggestedTime(item: task), tasks: model.stamp(WorkItem.self),
                          hours: model.stamp(WorkHours.self), calendar: connection.lastRead,
                          ready: connection.ready(for: day))
        Group {
            if let notice, notice.0 == input {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.amber)
                    Text(notice.1).font(.callout).lineLimit(2).help(notice.1)
                    Spacer(minLength: 0)
                    Button("Review in Details…", action: open).fixedSize()
                }.padding(9).background(Color.amber.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            } else {
                Color.clear.frame(height: 0).accessibilityHidden(true).padding(.bottom, -13)
            }
        }
        .task(id: input) {
            do { try await Task.sleep(for: .milliseconds(125)) } catch { return }
            if !input.ready {
                connection.load(around: day)
                notice = (input, "Calendar availability hasn’t been checked.")
                return
            }
            let snapshot = model.planningTasks
            let hours = model.weeklyHours
            var item = task
            item.deadline = nil  // The capture card already handles deadlines.
            let draft = item
            let warning = await Task.detached(priority: .userInitiated) {
                Planner().warnings(for: draft, tasks: snapshot, workHours: hours).first
            }.value
            guard !Task.isCancelled else { return }
            notice = warning.map { (input, $0) }
        }
    }
}
