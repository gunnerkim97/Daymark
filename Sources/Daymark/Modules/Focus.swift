import SwiftUI
import DaymarkCore
import UserNotifications

extension Workspace {
    var currentSession: FocusSession? { items(FocusSession.self).first(where: \.active) }
    func startFocus(task: WorkItem?, minutes: Int) {
        write { db in try FocusService(database: db).start(.work(task?.id), minutes: minutes) }
    }
    func startBreak(minutes: Int) {
        write { db in try FocusService(database: db).start(.rest, minutes: minutes) }
    }
    @discardableResult
    func changeFocus(_ original: FocusSession? = nil, _ action: (inout FocusSession) -> Void) -> Bool {
        guard let snapshot = original ?? currentSession else { return false }
        let success = write { db in try FocusService(database: db).change(snapshot, action) }
        if !success { reload() }
        return success
    }
    func checkFocus() {
        if let current = currentSession, let end = current.predictedEnd, end <= Date() {
            if changeFocus(current, { $0.finish() }) { toast(current.isBreak ? "Break complete" : "Focus session complete") }
        }
    }
    func toggleFocusStep(_ step: Step, in task: WorkItem) {
        var changed: Step?
        guard write({ db in
            changed = try FocusService(database: db).toggleStep(taskID: task.id, step: step)
        }), let changed else { reload(); return }
        toast(changed.isDone ? "Step complete" : "Step reopened") { [weak self] in
            self?.write { try FocusService(database: $0).toggleStep(taskID: task.id, step: changed) }
        }
    }
    func removeSession(_ row: FocusSession) {
        guard write({ db in
            guard !row.active, try db.get(FocusSession.self, id: row.id) == row else {
                throw DaymarkError("The session changed. Review it before deleting.")
            }
            try db.delete(FocusSession.self, id: row.id)
        }) else { reload(); return }
        toast("Session removed") { [weak self] in
            self?.write { db in
                guard try db.get(FocusSession.self, id: row.id) == nil else {
                    throw DaymarkError("This session has already been restored.")
                }
                try db.save(row)
            }
        }
    }
    func scheduleFocusAlert() {
        guard !isPreview, Bundle.main.bundleIdentifier != nil else { return }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ["daymark.focus"])
        guard prefs.alerts, let end = currentSession?.predictedEnd, end > Date() else { return }
        let content = UNMutableNotificationContent()
        if currentSession?.isBreak == true {
            content.title = "Break complete"
            content.body = "Start another session when you’re ready."
        } else {
            content.title = "Time for a break"
            content.body = currentSession?.title ?? "Focus session complete"
        }
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, end.timeIntervalSinceNow), repeats: false)
        center.add(UNNotificationRequest(identifier: "daymark.focus", content: content, trigger: trigger)) { _ in }
    }
}

/// The sun moves down toward the ridge as a session progresses. All geometry is
/// normalized, so the same scene fits a compact widget and a widescreen timer.
struct FocusHorizon: View {
    var fraction: Double
    var resting = false
    @Environment(\.colorScheme) var scheme
    var body: some View {
        Canvas { ctx, size in
            let w = size.width, h = size.height
            let dark = scheme == .dark
            let work: [Color] = dark
                ? [Color(red: 0.11, green: 0.16, blue: 0.33), Color(red: 0.32, green: 0.37, blue: 0.62), Color(red: 0.82, green: 0.52, blue: 0.52)]
                : [Color(red: 0.78, green: 0.84, blue: 1), Color(red: 0.94, green: 0.91, blue: 0.95), Color(red: 1, green: 0.79, blue: 0.58)]
            let rest: [Color] = dark
                ? [Color(red: 0.06, green: 0.18, blue: 0.24), Color(red: 0.13, green: 0.39, blue: 0.46), Color(red: 0.41, green: 0.63, blue: 0.64)]
                : [Color(red: 0.75, green: 0.91, blue: 0.95), Color(red: 0.85, green: 0.96, blue: 0.9), Color(red: 0.95, green: 0.9, blue: 0.65)]
            let palette = resting ? rest : work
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
                let workShade = dark ? Color(red: 0.08,green: 0.13,blue: 0.29) : Color(red: 0.17,green: 0.29,blue: 0.61)
                let restShade = dark ? Color(red: 0.04, green: 0.14, blue: 0.19) : Color(red: 0.04, green: 0.41, blue: 0.39)
                let shade = resting ? restShade : workShade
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
    @State private var breakPicker = false

    private func title(_ session: FocusSession?) -> String {
        if compact, let session, session.paused { return session.isBreak ? "Break paused" : "Paused" }
        return session?.title ?? task?.title ?? "Open focus"
    }
    var body: some View {
        let session = model.currentSession
        let rest = session?.isBreak == true
        VStack(spacing: compact ? 10 : 15) {
            TimelineView(.periodic(from: .now, by: session?.resumedAt == nil ? 60 : 1)) { context in
                let remaining = session?.remaining(at: context.date) ?? (minutes * 60)
                let fraction = 1 - Double(remaining) / Double(max(1, session?.targetSeconds ?? minutes * 60))
                ZStack(alignment: .topLeading) {
                    FocusHorizon(fraction: fraction, resting: rest)
                    VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                        Text(verbatim: title(session))
                            .font(.system(size: compact ? 12 : 15, weight: .medium)).lineLimit(1)
                            .help(title(session))
                        Text(String(format: "%02d:%02d", remaining / 60, remaining % 60))
                            .font(.system(size: compact ? 33 : 58, weight: .medium, design: .rounded)).monospacedDigit()
                            .minimumScaleFactor(0.65).lineLimit(1)
                            .accessibilityLabel("\(remaining / 60) minutes and \(remaining % 60) seconds left")
                    }.foregroundStyle(Color.adaptive(0x233356, 0xFFFFFF))
                        .padding(compact ? 15 : 25)
                }
            }
            HStack(spacing: 12) {
                if let session {
                    Button(session.paused ? "Resume" : "Pause", systemImage: session.paused ? "play.fill" : "pause.fill") {
                        model.changeFocus(session) { if $0.paused { $0.resume() } else { $0.pause() } }
                    }.buttonStyle(.borderedProminent)
                    Button(rest && !compact ? "End break" : "Finish") { model.changeFocus(session) { $0.finish() } }
                } else {
                    if compact {
                        Menu("\(minutes) min") {
                            ForEach([10,15,25,45,60,90], id: \.self) { n in Button("\(n) minutes") { model.prefs.focusMinutes = n } }
                        }.fixedSize()
                        Spacer(minLength: 1)
                    }
                    Button(compact ? "Start" : "Start focus", systemImage: "play.fill") {
                        model.startFocus(task: task, minutes: minutes)
                    }.buttonStyle(.borderedProminent)
                    if !compact {
                        Button("Take a break…", systemImage: "cup.and.saucer") { breakPicker = true }
                            .popover(isPresented: $breakPicker) { FocusBreakPicker() }
                    }
                }
            }.controlSize(compact ? .regular : .large).frame(height: compact ? 30 : 38)
        }
    }
}

struct FocusWidget: View {
    @EnvironmentObject var model: Workspace
    var body: some View {
        FocusControl(compact: true, minutes: model.prefs.focusMinutes)
    }
}

struct FocusBreakPicker: View {
    @EnvironmentObject var model: Workspace
    @Environment(\.dismiss) var dismiss
    @State private var minutes = 5
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("Break", systemImage: "cup.and.saucer").font(.headline)
                Spacer()
                Stepper("\(minutes) min", value: $minutes, in: 1...60)
                    .monospacedDigit().accessibilityLabel("Break length in minutes")
            }
            FocusPresets(choices: [3,5,10,15], value: $minutes)
            Text("Break time stays out of focus totals. Start the next session when you’re ready.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Start break") { dismiss(); model.startBreak(minutes: minutes) }.keyboardShortcut(.defaultAction)
            }
        }.padding(18).frame(width: 285).foregroundStyle(.ink)
    }
}

struct FocusPresets: View {
    let choices: [Int]
    @Binding var value: Int
    var body: some View {
        HStack(spacing: 3) {
            ForEach(choices, id: \.self) { n in
                Button { value = n } label: {
                    Text("\(n)m").font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(value == n ? Color.brand : .mutedInk)
                        .frame(minWidth: 30, maxWidth: .infinity, minHeight: 24)
                        .background(value == n ? Color.paper : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("\(n) minutes")
                    .accessibilityAddTraits(value == n ? [.isSelected] : [])
            }
        }.padding(3).background(.wash, in: RoundedRectangle(cornerRadius: 8))
    }
}
