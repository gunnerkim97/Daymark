import SwiftUI
import DaymarkCore

/// Drill into the same identities used for each ring, even with a task tag
/// filter or multiple short sessions contributing to a single whole minute.
struct HabitRecords: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let item: Habit
    let date: HabitHistory.Day

    var body: some View {
        let ids = Set(date.recordIDs)
        return VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(date.id, format: .dateTime.weekday(.wide).month().day()).font(.headline)
                Spacer()
                IconButton("Close records", "xmark") { dismiss() }
            }
            HStack {
                InfoTag(date.total(item), symbol: item.symbol.image, color: item.tint.color)
                if let tag = item.tag {
                    InfoTag(tag, symbol: "number", color: .tide).help(tag)
                }
            }
            if item.measure == .tasks, model.enabled(.tasks) {
                let tasks = model.tasks.filter { ids.contains($0.id) }
                    .sorted { ($0.completedAt ?? .distantPast) > ($1.completedAt ?? .distantPast) }
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(tasks) { task in
                            Button {
                                dismiss()
                                model.editTask(task)
                            } label: {
                                HStack(spacing: 9) {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.good)
                                    Text(task.title).lineLimit(2).multilineTextAlignment(.leading)
                                    Spacer()
                                    if let end = task.completedAt {
                                        Text(end, style: .time).font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                                    }
                                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                                }.padding(11).frame(minHeight: 48).background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain).help(task.title)
                        }
                    }
                }.frame(height: CGFloat(min(tasks.count, 4)) * 58)
            } else if item.measure == .focus, model.enabled(.focus) {
                let sessions = model.items(FocusSession.self).filter { ids.contains($0.id) }
                    .sorted { ($0.endedAt ?? .distantPast) > ($1.endedAt ?? .distantPast) }
                ScrollView {
                    LazyVStack(spacing: 7) {
                        ForEach(sessions) { session in
                            HStack(spacing: 10) {
                                Image(systemName: session.isManual ? "pencil" : "timer").foregroundStyle(.mutedInk)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(session.title).lineLimit(1).help(session.title)
                                    if let end = session.endedAt {
                                        Text(end, style: .time).font(.caption).monospacedDigit().foregroundStyle(.mutedInk)
                                    }
                                }
                                Spacer()
                                let seconds = min(86400, max(0, session.accumulated))
                                InfoTag("\(seconds / 60)m \(seconds % 60)s", color: item.tint.color)
                                if model.enabled(.tasks), let id = session.taskID, let task = model.item(WorkItem.self, id: id) {
                                    IconButton("View task", "arrow.up.right") {
                                        dismiss()
                                        model.editTask(task)
                                    }
                                }
                            }.padding(11).frame(minHeight: 55).background(.canvas, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }
                }.frame(height: CGFloat(min(sessions.count, 4)) * 66)
                Text("Only whole minutes count after adding these sessions.").font(.caption).foregroundStyle(.mutedInk)
            }
        }.padding(16).frame(width: 380)
    }
}
