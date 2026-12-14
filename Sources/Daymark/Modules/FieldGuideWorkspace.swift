import SwiftUI
import DaymarkCore

/// These guide cards run the same queries as the destination pages, against
/// short-lived examples. None of the controls can write to the workspace.
struct GuideBriefing: View {
    @State private var reviewed = false

    private var snapshot: BriefSnapshot {
        let today = Calendar.current.startOfDay(for: Date())
        var proof = WorkItem(title: "Send the proof")
        proof.deadline = today
        var plan = BriefPlan(day: today)
        plan.taskIDs = [proof.id]
        func build() -> BriefSnapshot {
            BriefSnapshot(day: today, plan: plan, tasks: [proof], projects: [], agents: [], routines: [], now: today)
        }
        let original = build()
        guard reviewed, let alert = original.pending.first else { return original }
        plan.reviewed = [alert.id]
        return build()
    }

    var body: some View {
        let day = snapshot
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                GuideCaption("Today’s priority", "sunrise")
                Spacer()
                InfoTag("Due today", symbol: "flag", color: .amber, dense: true)
            }
            HStack {
                Text(day.priorities.first?.title ?? "").font(.system(size: 15, weight: .semibold))
                Spacer()
                InfoTag(day.completed == 0 ? "Open task" : "Done", symbol: "checklist", color: .tide)
            }
            Divider()
            HStack {
                Toggle("Reviewed", isOn: $reviewed).toggleStyle(.checkbox)
                Spacer()
                Text("\(day.pending.count) pending").monospacedDigit().foregroundStyle(.mutedInk)
            }
        }
    }
}

struct GuideForecast: View {
    @State private var minutes = 90
    private var trial: WorkloadForecast.Trial? {
        let day = Calendar.current.startOfDay(for: Date())
        var call = WorkItem(title: "Call")
        call.day = day
        call.minute = 600
        call.duration = 60
        var edits = WorkItem(title: "Edits")
        edits.day = day
        edits.duration = 30
        let request = PlannerRequest(day: day, now: day, start: 540, end: 720)
        return try? WorkloadForecast(tasks: [call, edits], request: request).trial(minutes: minutes, through: day)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GuideCaption("Try a task", "timer")
                Spacer()
                Picker("Example length", selection: $minutes) {
                    ForEach([30, 60, 90], id: \.self) { n in Text("\(n) min").tag(n) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 202)
            }
            if let trial {
                HStack(spacing: 7) {
                    InfoTag("\(trial.total) min open", symbol: "clock", color: .tide)
                    InfoTag("\(trial.longest) min longest slot", color: .mutedInk)
                }
                if let slot = trial.first {
                    Label("Fits at \(Display.time(slot.minute))", systemImage: "checkmark.circle")
                        .foregroundStyle(.good)
                } else {
                    Label("A call splits the open time into two gaps.", systemImage: "clock.badge.exclamationmark")
                        .foregroundStyle(.amber)
                }
            }
        }
    }
}

struct GuideReview: View {
    @State private var today = true

    private var day: ReviewDay? {
        let end = Calendar.current.startOfDay(for: Date())
        let start = Planner().addingDays(-1, to: end)
        var cover = WorkItem(title: "Choose the cover")
        cover.day = start
        cover.completedAt = end
        let week = ReviewWeek(through: end, tasks: [cover], sessions: [], reflections: [])
        return week.days.first { $0.day == (today ? end : start) }
    }

    var body: some View {
        let count = day?.completed.count ?? 0
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GuideCaption("Completions", "chart.bar")
                Spacer()
                Picker("Example review day", selection: $today) {
                    Text("Yesterday").tag(false)
                    Text("Today").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 180)
            }
            HStack {
                Text("Choose the cover").font(.system(size: 15, weight: .semibold))
                Spacer()
                InfoTag("\(count) completed", symbol: count == 0 ? "circle" : "checkmark",
                        color: count == 0 ? .mutedInk : .good)
            }
            HStack(spacing: 6) {
                InfoTag("Planned yesterday", symbol: "calendar", color: .mutedInk, dense: true)
                InfoTag("Finished today", symbol: "checkmark.circle", color: .good, dense: true)
            }
        }
    }
}

struct GuideMap: View {
    @State private var projectFirst = true

    private var link: (String, WorkNeighbor)? {
        let project = Project(name: "Field journal")
        var task = WorkItem(title: "Edit cover")
        task.projectID = project.id
        let graph = WorkspaceGraph(.init(tasks: [task], projects: [project]))
        let start = projectFirst ? WorkReference(.project, project.id) : WorkReference(.task, task.id)
        guard let center = graph.vertices[start], let next = graph.neighbors(of: start).first else { return nil }
        return (center.title, next)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                GuideCaption("Start from", "arrow.left.arrow.right")
                Spacer()
                Picker("Example starting point", selection: $projectFirst) {
                    Text("Project").tag(true)
                    Text("Task").tag(false)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 182)
            }
            if let (center, neighbor) = link {
                HStack(spacing: 8) {
                    item(center, project: projectFirst)
                    VStack(spacing: 2) {
                        Text(neighbor.labels.first ?? "").font(.callout)
                        Image(systemName: "arrow.right")
                    }.frame(width: 84).foregroundStyle(.mutedInk)
                    item(neighbor.vertex.title, project: !projectFirst)
                }.accessibilityElement(children: .combine)
            }
        }
    }

    private func item(_ title: String, project: Bool) -> some View {
        let type = project ? ModuleID.projects : .tasks
        return VStack(spacing: 4) {
            Image(systemName: type.symbol).foregroundStyle(type.color)
            Text(title).fontWeight(.medium)
        }.frame(maxWidth: .infinity, minHeight: 52)
            .background(type.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 9))
    }
}

struct GuideHabit: View {
    @State private var yesterday = false
    @State private var entries = [6, 8]
    private var goal: Habit {
        Habit(title: "Read", unit: "pages", symbol: .book, tint: .violet,
              goal: .init(from: Planner().addingDays(-1, to: Date()), target: 10))
    }
    var body: some View {
        let habit = goal
        let now = Date()
        let prior = Planner().addingDays(-1, to: now)
        let logged = try? habit.recording(day: prior, amount: entries[0], now: now)
            .recording(day: now, amount: entries[1], now: now)
        let row = HabitHistory(habits: [logged ?? habit], now: now, days: 2).rows[0]
        let index = yesterday ? 0 : 1
        let entry = row.days[index]
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                GuideCaption("Read", "book")
                Spacer()
                Picker("Day", selection: $yesterday) {
                    Text("Yesterday").tag(true)
                    Text("Today").tag(false)
                }.pickerStyle(.segmented).labelsHidden().frame(width: 177)
            }
            HStack(spacing: 10) {
                HabitRing(item: habit, day: entry, size: 32)
                Text(entry.total(habit)).font(.headline).monospacedDigit()
                Spacer()
                IconButton("Read one fewer page", "minus.circle") { entries[index] -= 1 }
                    .disabled(entries[index] == 0)
                IconButton("Read one more page", "plus.circle") { entries[index] += 1 }
                    .disabled(entries[index] == 99)
            }
            HStack {
                InfoTag(entry.description, color: entry.state == .met ? .good : .iris)
                Spacer()
                Text("\(row.met) of 2 days met").font(.callout).foregroundStyle(.mutedInk)
            }
        }
    }
}
