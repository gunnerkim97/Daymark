import SwiftUI

struct PocketCard: View {
    let page: PocketPage
    let roomy: Bool
    let arranging: Bool
    let open: (PocketPage) -> Void
    let edit: (WorkItem) -> Void
    let create: () -> Void
    @EnvironmentObject private var store: PocketStore
    @Environment(\.dynamicTypeSize) private var textSize
    private var limit: Int { textSize.isAccessibilitySize ? 1 : arranging || textSize > .xLarge ? 2 : 3 }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open(page) } label: {
                HStack(spacing: 7) {
                    Image(systemName: page.symbol).foregroundStyle(page.color)
                    Text(page.label).fontWeight(.semibold).lineLimit(1).minimumScaleFactor(0.78)
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right").font(.caption2.bold()).foregroundStyle(.tertiary)
                }.font(.subheadline).frame(minHeight: 30).contentShape(Rectangle())
            }
            switch page {
            case .tasks: tasks
            case .planner: schedule
            case .focus: focus
            case .habits: habits
            case .library: notes
            case .projects: project
            case .diary: journal
            case .map: links
            default: EmptyView()
            }
            Spacer(minLength: arranging ? 39 : 0)
        }.font(.subheadline).buttonStyle(.plain).padding(.horizontal, 14).padding(.vertical, 11)
    }

    private func hint(_ text: String, action: (() -> Void)? = nil) -> some View {
        Button { if let action { action() } else { open(page) } } label: {
            HStack {
                Text(text).font(.subheadline.weight(.medium)).foregroundStyle(.tint)
                    .multilineTextAlignment(.leading).lineLimit(3).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }.padding(10).frame(maxWidth: .infinity, minHeight: 58, alignment: .leading)
                .background(page.color.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        }
    }

    @ViewBuilder private var tasks: some View {
        let today = store.tasks.filter { item in
            item.day.map { Calendar.current.isDate($0, inSameDayAs: store.now) } == true
        }
        let pending = today.filter { !$0.isDone }
        let done = today.count - pending.count
        if today.isEmpty {
            hint("Add a task for today", action: create)
        } else {
            HStack {
                ProgressView(value: Double(done), total: Double(today.count))
                Text("\(done)/\(today.count)").monospacedDigit().font(.caption.weight(.medium)).foregroundStyle(.secondary)
            }
            if pending.isEmpty { hint("All done. Add another?", action: create) }
            ForEach(pending.prefix(limit)) { item in
                HStack(spacing: 6) {
                    Button { store.toggle(item) } label: {
                        Image(systemName: "circle").font(.title3).foregroundStyle(.tint).frame(width: 26, height: 28)
                    }.accessibilityLabel("Complete \(item.title)")
                    Button { edit(item) } label: {
                        HStack {
                            Text(item.title).lineLimit(1)
                            Spacer(minLength: 1)
                            if roomy && item.duration > 0 {
                                Text("\(item.duration)m").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }.frame(minHeight: 28).contentShape(Rectangle())
                    }
                }
            }
        }
    }

    @ViewBuilder private var schedule: some View {
        let plan = Planner().day(store.now, tasks: store.tasks)
        if plan.blocks.isEmpty { hint("Plan your day") }
        else {
            Text("\(plan.bookedMinutes) min booked").font(.caption).monospacedDigit().foregroundStyle(.secondary)
            ForEach(plan.blocks.prefix(limit)) { block in
                Button { edit(block.item) } label: {
                    HStack(spacing: 6) {
                        Text(String(format: "%02d:%02d", block.start / 60, block.start % 60))
                            .font(.caption.weight(.semibold)).monospacedDigit()
                            .foregroundStyle(block.hasConflict ? .orange : page.color)
                        Text(block.item.title).lineLimit(1).foregroundStyle(block.item.isDone ? .secondary : .primary)
                        Spacer(minLength: 0)
                    }.frame(minHeight: 28).contentShape(Rectangle())
                }
            }
        }
    }

    private var focus: some View {
        let timer = store.activeTimer
        return ZStack(alignment: .topLeading) {
            PocketSunset()
            VStack(alignment: .leading, spacing: 8) {
                PocketClock(session: timer, size: roomy ? 38 : 30)
                if !arranging {
                    Button {
                        if let timer { store.timer(timer.paused ? .resume : .pause) }
                        else { store.timer(.start(25, nil)) }
                    } label: {
                        Label(timer == nil ? "Start" : timer?.paused == true ? "Resume" : "Pause",
                              systemImage: timer?.paused == false ? "pause.fill" : "play.fill")
                            .font(.caption.bold()).lineLimit(1).minimumScaleFactor(0.7)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(.white.opacity(0.8), in: Capsule())
                    }
                }
            }.foregroundStyle(Color(red: 0.18, green: 0.19, blue: 0.36)).padding(12)
        }.clipShape(RoundedRectangle(cornerRadius: 14))
    }

    @ViewBuilder private var habits: some View {
        let week = HabitHistory(habits: store.habits, now: store.now, days: 7, tasks: store.tasks, sessions: store.sessions)
        if week.due.isEmpty { hint(store.habits.isEmpty ? "Start a habit" : "See your week") }
        else {
            Text("\(week.completed) of \(week.due.count) today").font(.caption).foregroundStyle(.secondary)
            ForEach(week.due.prefix(limit)) { row in
                let met = row.current.state == .met
                Button {
                    if row.item.measure == .manual && !met { store.record(row.item, count: row.current.amount + 1) }
                    else { open(page) }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: met ? "checkmark.circle.fill" : row.item.measure == .manual ? "plus.circle" : "circle.dotted")
                            .foregroundStyle(met ? Color.green : .secondary).font(.body)
                        Text(row.item.title).lineLimit(1)
                        Spacer(minLength: 0)
                        if roomy {
                            ForEach(row.days) { day in
                                Circle().fill(day.state == .met ? Color.green : .secondary.opacity(0.2)).frame(width: 7, height: 7)
                            }
                        }
                    }.frame(minHeight: 28).contentShape(Rectangle())
                }.accessibilityLabel("\(row.item.title), \(row.current.amount) of \(row.current.target)")
            }
        }
    }

    @ViewBuilder private var notes: some View {
        if store.notes.isEmpty { hint("Write a note") }
        else {
            Button { open(page) } label: {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(store.notes.prefix(arranging ? 1 : min(limit, 2))) { note in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(note.title).fontWeight(.medium)
                            Text(note.body).font(.caption).foregroundStyle(.secondary)
                        }.lineLimit(1)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading).contentShape(Rectangle())
            }
        }
    }

    @ViewBuilder private var project: some View {
        if let current = store.projects.first(where: { !$0.archived }) {
            let work = store.tasks.filter { $0.projectID == current.id }
            let done = work.filter(\.isDone).count
            Button { open(page) } label: {
                VStack(alignment: .leading, spacing: 11) {
                    Text(current.name).font(.headline).lineLimit(2)
                    ProgressView(value: Double(done), total: Double(max(1, work.count))).tint(page.color)
                    Text("\(done) of \(work.count) done").foregroundStyle(.secondary).font(.caption)
                }.multilineTextAlignment(.leading).contentShape(Rectangle())
            }
        } else { hint("Create a project") }
    }

    @ViewBuilder private var journal: some View {
        if let current = store.journal.first(where: { $0.dayKey == DiaryDay.key(store.now) }) {
            Button { open(page) } label: {
                Text(current.heading).lineLimit(4).multilineTextAlignment(.leading)
            }
        } else { hint("Write about today") }
    }

    private var links: some View {
        Button { open(page) } label: {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 36)).foregroundStyle(page.color).accessibilityHidden(true)
                Text("Explore linked records").font(.subheadline.weight(.medium)).lineLimit(3)
            }.multilineTextAlignment(.leading)
        }
    }
}
