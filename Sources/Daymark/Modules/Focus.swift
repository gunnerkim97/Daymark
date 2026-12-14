import SwiftUI
import DaymarkCore
import UserNotifications

extension Workspace {
    var currentSession: FocusSession? { items(FocusSession.self).first(where: \.active) }
    func startFocus(task: WorkItem?, minutes: Int) {
        write { db in
            guard try !db.all(FocusSession.self).contains(where: \.active) else {
                throw DaymarkError("Finish the current session before starting another.")
            }
            let latest = try task.map { snapshot in
                guard let current = try db.get(WorkItem.self, id: snapshot.id), !current.isDone else {
                    throw DaymarkError("The task is no longer open. Choose another task.")
                }
                return current
            }
            try db.save(FocusSession(task: latest, minutes: minutes))
        }
    }
    @discardableResult
    func changeFocus(_ action: (inout FocusSession) -> Void) -> Bool {
        guard let snapshot = currentSession else { return false }
        let success = write { db in
            guard var session = try db.get(FocusSession.self, id: snapshot.id), session == snapshot else {
                throw DaymarkError("The focus session changed in another window. Check its current status.")
            }
            action(&session)
            try db.save(session)
        }
        if !success { reload() }
        return success
    }
    func checkFocus() {
        if let end = currentSession?.predictedEnd, end <= Date() {
            if changeFocus({ $0.finish() }) { toast("Focus session complete") }
        }
    }
    func scheduleFocusAlert() {
        guard !isPreview, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["daymark.focus"])
        guard prefs.alerts, let end = currentSession?.predictedEnd, end > Date() else { return }
        let content = UNMutableNotificationContent()
        content.title = "Time for a break"
        content.body = currentSession?.title ?? "Focus session complete"
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
        center.add(UNNotificationRequest(identifier: "daymark.focus", content: content, trigger: trigger)) { _ in }
    }
}

/// The sun moves down toward the ridge as a session progresses. All geometry is
/// normalized, so the same scene fits a compact widget and a widescreen timer.
struct FocusHorizon: View {
    var fraction: Double
    @Environment(\.colorScheme) var scheme
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let dark = scheme == .dark
            let palette: [Color] = dark
                ? [Color(red: 0.11, green: 0.16, blue: 0.33), Color(red: 0.32, green: 0.37, blue: 0.62), Color(red: 0.82, green: 0.52, blue: 0.52)]
                : [Color(red: 0.78, green: 0.84, blue: 1), Color(red: 0.94, green: 0.91, blue: 0.95), Color(red: 1, green: 0.79, blue: 0.58)]
            ctx.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: palette), startPoint: .zero, endPoint: CGPoint(x: 0, y: h * 0.87)))
            let center = CGPoint(x: w * (0.76 - fraction * 0.33), y: h * (0.42 + fraction * 0.36))
            let r = min(w * 0.075, h * 0.115)
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - 3 * r, y: center.y - 3 * r, width: r * 6, height: r * 6)),
                     with: .radialGradient(Gradient(colors: [.yellow.opacity(0.32),.yellow.opacity(0)]), center: center, startRadius: r * 0.7, endRadius: r * 3))
            ctx.fill(Path(ellipseIn: CGRect(x: center.x - r, y: center.y - r, width: 2 * r, height: 2 * r)), with: .color(Color(red: 1, green: 0.97, blue: 0.78)))
            let layers: [[CGFloat]] = [
                [0.62,0.55,0.67,0.60,0.71,0.55,0.62,0.48,0.57],
                [0.45,0.55,0.74,0.68,0.8,0.71,0.82,0.66,0.7],
                [0.7,0.78,0.77,0.86,0.87,0.84,0.78,0.75,0.62],
                [0.72,0.85,0.88,0.92,0.95,0.96,0.9,0.82,0.79]
            ]
            for (j, layer) in layers.enumerated() {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: h))
                line.addLine(to: CGPoint(x: 0, y: h * layer[0]))
                for k in 1..<layer.count {
                    let step = w / CGFloat(layer.count - 1)
                    let x = step * CGFloat(k)
                    line.addCurve(to: CGPoint(x: x, y: h * layer[k]),
                                  control1: CGPoint(x: x - 0.7 * step, y: h * layer[k - 1]),
                                  control2: CGPoint(x: x - 0.35 * step, y: h * layer[k]))
                }
                line.addLine(to: CGPoint(x: w, y: h)); line.closeSubpath()
                let shade = dark ? Color(red: 0.08,green: 0.13,blue: 0.29) : Color(red: 0.17,green: 0.29,blue: 0.61)
                ctx.fill(line, with: .color(shade.opacity(0.22 + Double(j) * 0.145)))
            }
        }.clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous)).accessibilityHidden(true)
    }
}

struct FocusControl: View {
    @EnvironmentObject var model: Workspace
    var compact: Bool
    var task: WorkItem?
    var minutes: Int
    var body: some View {
        let session = model.currentSession
        TimelineView(.periodic(from: .now, by: session?.resumedAt == nil ? 60 : 1)) { context in
            let remaining = session?.remaining(at: context.date) ?? (minutes * 60)
            let fraction = 1 - Double(remaining) / Double(max(1, session?.targetSeconds ?? minutes * 60))
            VStack(spacing: compact ? 10 : 18) {
                ZStack(alignment: .topLeading) {
                    FocusHorizon(fraction: fraction)
                    VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                        Text(session?.paused == true ? "Paused" : session?.title ?? task?.title ?? "Open focus")
                            .font(.system(size: compact ? 12 : 15, weight: .medium)).lineLimit(1)
                        Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
                            .font(.system(size: compact ? 33 : 58, weight: .medium, design: .rounded)).monospacedDigit()
                            .minimumScaleFactor(0.65).lineLimit(1)
                            .accessibilityLabel("\(remaining / 60) minutes and \(remaining % 60) seconds left")
                    }.foregroundStyle(Color.adaptive(0x233356, 0xFFFFFF))
                        .padding(compact ? 15 : 25)
                }
                HStack(spacing: 12) {
                    if let session {
                        Button(session.paused ? "Resume" : "Pause", systemImage: session.paused ? "play.fill" : "pause.fill") {
                            model.changeFocus { if $0.paused { $0.resume() } else { $0.pause() } }
                        }.buttonStyle(.borderedProminent)
                        Button("Finish") { model.changeFocus { $0.finish() } }
                    } else {
                        if compact {
                            Menu("\(minutes) min") {
                                ForEach([10,15,25,45,60,90], id: \.self) { n in Button("\(n) minutes") { model.prefs.focusMinutes = n } }
                            }.fixedSize()
                            Spacer(minLength: 1)
                        }
                        Button("Start", systemImage: "play.fill") { model.startFocus(task: task, minutes: minutes) }
                            .buttonStyle(.borderedProminent)
                    }
                }.controlSize(compact ? .regular : .large).frame(height: compact ? 30 : 38)
            }
        }
    }
}

struct FocusWidget: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        FocusControl(compact: true, minutes: model.prefs.focusMinutes)
    }
}

struct FocusPage: View {
    @EnvironmentObject var model: Workspace
    @State private var taskID: UUID?
    var body: some View {
        let active = model.currentSession
        let items = model.tasks.filter { !$0.isDone }.sorted(by: WorkItem.plannedOrder)
        let selected = items.first { $0.id == taskID }
        ScrollView {
            VStack(spacing: 20) {
                ModuleToolbar {
                    if let active {
                        Text(active.title).lineLimit(1).fontWeight(.medium)
                        Spacer()
                        if let taskID = active.taskID, let task = model.item(WorkItem.self, id: taskID) {
                            Button("Open task") { model.editTask(task) }
                        }
                    } else {
                        Picker("Task", selection: $taskID) {
                            Text("Open focus").tag(UUID?.none)
                            ForEach(items) { item in Text(item.title).tag(Optional(item.id)) }
                        }.frame(maxWidth: 370, alignment: .leading)
                        Spacer()
                        Stepper("\(model.prefs.focusMinutes) min", value: $model.prefs.focusMinutes, in: 1...240)
                    }
                }
                FocusControl(compact: false, task: selected, minutes: model.prefs.focusMinutes).frame(height: 308)
                let history = model.items(FocusSession.self).filter { !$0.active }.sorted { $0.startedAt > $1.startedAt }
                HStack {
                    Text("Recent sessions").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    let today = history.filter { Calendar.current.isDateInToday($0.endedAt ?? .distantPast) }.reduce(0) { $0 + $1.accumulated }
                    Text("\(Display.minutes(today / 60)) today").foregroundStyle(.mutedInk)
                }
                if history.isEmpty {
                    Text("Finished sessions appear here and in your daily review.").foregroundStyle(.mutedInk).frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    LazyVStack(spacing: 10) {
                        ForEach(history.prefix(50)) { row in
                            HStack(spacing: 10) {
                                Image(systemName: "timer").foregroundStyle(.iris)
                                Text(row.title).lineLimit(1)
                                Spacer()
                                Text(row.startedAt, format: .dateTime.month(.abbreviated).day().hour().minute()).foregroundStyle(.mutedInk)
                                Text(row.accumulated < 60 ? "\(row.accumulated)s" : Display.minutes(row.accumulated / 60)).monospacedDigit()
                                if let id = row.taskID, let task = model.item(WorkItem.self, id: id) { TaskCheck(task: task) }
                                IconButton("Delete session", "trash") {
                                    if model.remove(row) { model.toast("Session removed") { model.save(row) } }
                                }
                            }.frame(minHeight: 30)
                        }
                    }.panel()
                }
            }.frame(maxWidth: 1060).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 14)
        }.onChange(of: model.selection, initial: true) { taskID = model.selection }
    }
}
