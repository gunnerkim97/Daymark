import SwiftUI
import DaymarkCore

struct RoutineIcon: View {
    let action: RoutineAction
    let size: CGFloat
    init(_ action: RoutineAction, size: CGFloat = 36) {
        self.action = action
        self.size = size
    }
    var body: some View {
        Image(systemName: action.symbol).font(.system(size: size * 0.46, weight: .medium))
            .foregroundStyle(action.tint).frame(width: size, height: size)
            .background(action.tint.opacity(0.1), in: RoundedRectangle(cornerRadius: size * 0.28))
            .accessibilityLabel(action.title)
    }
}

struct RoutineRunStrip: View {
    let runs: [RoutineRun]
    var body: some View {
        let recent = Array(runs.prefix(7).reversed())
        let explanation = recent.map { $0.status.label }.joined(separator: ", ")
        HStack(spacing: 5) {
            Text("Recent").foregroundStyle(.mutedInk).font(.system(size: 12))
            ForEach(recent) { run in
                Image(systemName: run.status.symbol)
                    .font(.system(size: 11, weight: .medium)).foregroundStyle(run.status.tint)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Recent runs, oldest first. \(explanation)")
    }
}

struct RoutinesWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var editing: Routine?

    var body: some View {
        let jobs = model.items(Routine.self).sorted(by: Routine.scheduledOrder)
        let active = jobs.filter(\.enabled)
        let failed = jobs.filter { $0.status.needsAttention }
        VStack(alignment: .leading, spacing: 0) {
            if jobs.isEmpty {
                Button { model.go(.routines) } label: {
                    EmptyPanel("Create a routine", symbol: "clock.arrow.circlepath",
                               message: "Start with a morning plan, a news feed or a daily wrap-up.")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            } else {
                HStack(spacing: 8) {
                    Button("\(active.count) active") { model.go(.routines, section: .enabledSchedules) }
                        .buttonStyle(.plain).foregroundStyle(.mutedInk)
                    Spacer()
                    if !failed.isEmpty {
                        Button { model.go(.routines, section: .latestFailures) } label: {
                            Label("\(failed.count) to review", systemImage: "exclamationmark.circle.fill").foregroundStyle(.coral)
                        }.buttonStyle(.plain)
                    } else if jobs.count > active.count {
                        Button("\(jobs.count - active.count) paused") { model.go(.routines, section: .pausedSchedules) }
                            .buttonStyle(.plain).foregroundStyle(.mutedInk)
                    }
                }.font(.system(size: 12, weight: .medium)).frame(height: 20)
                ForEach(jobs.prefix(3)) { job in
                    Button { model.go(.routines, id: job.id) } label: {
                        HStack(spacing: 10) {
                            RoutineIcon(job.action, size: 30)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(job.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                                Text(job.nextLabel(model.now)).lineLimit(1)
                                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                            }
                            Spacer(minLength: 0)
                            if job.status != .ready {
                                Image(systemName: job.status.symbol).foregroundStyle(job.status.tint)
                                    .accessibilityLabel(job.status.label)
                            }
                        }.frame(height: 48).contentShape(Rectangle())
                    }.buttonStyle(.plain).help(job.title + "\n" + job.schedule.label)
                }
            }
            Spacer(minLength: 4)
            HStack(spacing: 8) {
                Button("New routine", systemImage: "plus") { editing = RoutineAction.dayPlan.template }
                Spacer(minLength: 0)
                if jobs.contains(where: { $0.action.readsFeeds }), model.enabled(.library) {
                    Button("Reading", systemImage: "book") { model.go(.routines, section: .readingQueue) }
                        .help("Read saved headlines and GitHub stars")
                }
            }.foregroundStyle(.brand).buttonStyle(.plain).frame(height: 28)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $editing) { routine in
            RoutineEditor(routine) { model.go(.routines, id: $0.id) }.environmentObject(model)
        }
    }
}
