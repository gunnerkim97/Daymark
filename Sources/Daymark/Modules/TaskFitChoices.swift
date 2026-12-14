import SwiftUI
import DaymarkCore

struct FitOpenings: View {
    let report: TaskFit.Report
    let selected: TaskFit.Opening
    let choose: (Int?) -> Void

    var body: some View {
        let count = report.openings.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Display.minutes(selected.minutes))
                    .font(.system(size: 22, weight: .semibold, design: .rounded)).monospacedDigit()
                Text("free").font(.subheadline).foregroundStyle(.mutedInk)
                Spacer()
                if count > 1 {
                    Menu {
                        Button("First opening that fits") { choose(nil) }
                        Divider()
                        ForEach(report.openings) { slot in
                            Button {
                                choose(slot.id)
                            } label: {
                                if slot == selected {
                                    Label(label(slot) + "   " + Display.minutes(slot.minutes), systemImage: "checkmark")
                                } else {
                                    Text(label(slot) + "   " + Display.minutes(slot.minutes))
                                }
                            }
                        }
                    } label: {
                        Text(label(selected)).monospacedDigit()
                    }.fixedSize().help("Choose one of \(count) openings")
                } else { Text(label(selected)).fontWeight(.medium).monospacedDigit() }
            }
            if let first = report.openings.first, let last = report.openings.last {
                GeometryReader { geo in
                    let unit = geo.size.width / CGFloat(max(1, last.end - first.start))
                    ZStack(alignment: .leading) {
                        Capsule().fill(.mutedInk.opacity(0.13)).frame(height: 5)
                        ForEach(report.openings) { slot in
                            Button { choose(slot.id) } label: {
                                RoundedRectangle(cornerRadius: 4)
                                    .fill(slot == selected ? Color.tide : Color.tide.opacity(0.3))
                                    .frame(width: max(1, CGFloat(slot.minutes) * unit), height: slot == selected ? 12 : 8)
                                    .frame(height: 18).contentShape(Rectangle())
                            }.buttonStyle(.plain)
                                .offset(x: CGFloat(slot.start - first.start) * unit)
                                .help(label(slot) + "  " + Display.minutes(slot.minutes))
                                .accessibilityLabel(label(slot)).accessibilityValue(Display.minutes(slot.minutes))
                                .accessibilityAddTraits(slot == selected ? .isSelected : [])
                        }
                    }
                }.frame(height: 18)
            }
        }.padding(.horizontal, 14).padding(.vertical, 11)
            .background(.tide.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }
    private func label(_ slot: TaskFit.Opening) -> String {
        Display.time(slot.start) + " – " + Display.time(slot.end)
    }
}

struct FitRow: View {
    @EnvironmentObject private var model: Workspace
    let fit: TaskFit
    let reserve: () -> Void
    @State private var hover = false

    var body: some View {
        let task = fit.task
        HStack(spacing: 11) {
            Button { model.editTask(task) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(task.title).font(.system(size: 14, weight: .medium)).lineLimit(2)
                        .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        reason.fixedSize()
                        if let id = task.projectID, let project = model.projects.first(where: { $0.id == id }) {
                            InfoTag(project.name, symbol: "folder.fill", color: .project(project.tint), dense: true)
                        }
                        if task.priority > 0 {
                            Text(String(repeating: "!", count: min(3, task.priority)))
                                .font(.system(size: 12, weight: .bold)).foregroundStyle(task.priorityTint)
                                .accessibilityLabel(task.priorityName + " priority").fixedSize()
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Open task details")
            VStack(alignment: .trailing, spacing: 6) {
                Text(Display.minutes(task.duration)).fontWeight(.medium)
                Text("Until " + Display.time(fit.opening.start + task.duration)).foregroundStyle(.mutedInk).font(.caption)
            }.fixedSize().monospacedDigit()
            Button("Reserve", action: reserve)
                .help("Reserve \(Display.time(fit.opening.start)) to \(Display.time(fit.opening.start + task.duration))")
                .accessibilityLabel("Reserve \(Display.minutes(task.duration)) for \(task.title)")
        }.padding(.horizontal, 13).padding(.vertical, 11)
            .background(.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(hover ? Color.tide.opacity(0.5) : .line))
            .onHover { hover = $0 }
    }

    @ViewBuilder private var reason: some View {
        switch fit.reason {
        case .due: InfoTag("Due that day", symbol: "flag.fill", color: .coral, dense: true)
        case .unlocks: InfoTag("Unlocks \(fit.unlocks)", symbol: "link", color: .tide, dense: true)
        case .planned: InfoTag("On the list", symbol: "calendar", color: .brand, dense: true)
        case .priority: InfoTag("Priority", symbol: "arrow.up", color: .amber, dense: true)
        case .dueNext: InfoTag("Due next day", symbol: "flag", color: .amber, dense: true)
        case .clearsSlot: InfoTag("Exact fit", symbol: "checkmark", color: .good, dense: true)
        case .available: InfoTag("Inbox", symbol: "tray", color: .mutedInk, dense: true)
        }
    }
}
