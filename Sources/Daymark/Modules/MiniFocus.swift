import SwiftUI
import DaymarkCore

struct MiniFocus: View {
    @EnvironmentObject private var model: Workspace
    let taskID: UUID?
    let compact: Bool
    let resize: () -> Void
    let open: (UUID?) -> Void
    @State private var savedTask: UUID?
    @State private var canUndo: UUID?

    static func size(_ compact: Bool) -> NSSize {
        compact ? NSSize(width: 226, height: 50) : NSSize(width: 315, height: 190)
    }

    private var session: FocusSession? { model.currentSession }
    private var task: WorkItem? {
        guard model.enabled(.tasks), session?.isBreak != true else { return nil }
        let id = session == nil ? savedTask ?? taskID : session?.taskID
        guard let id, let value = model.dependencies.items[id], !value.isDone || session != nil else { return nil }
        return value
    }
    private var title: String {
        if session?.isBreak == true { return "Take a break" }
        if let task { return task.title }
        if session?.taskID != nil, !model.enabled(.tasks) { return "Focus" }
        return session?.title ?? "Open focus"
    }
    private var mode: String {
        if session?.paused == true { return "Paused" }
        if session?.isBreak == true { return "Break" }
        return session == nil ? "Ready" : "Focus"
    }
    private var hue: Color {
        if session?.paused == true { return .amber }
        return session?.isBreak == true ? .tide : .iris
    }
    private var primary: String { session == nil ? "Start" : session?.paused == true ? "Resume" : "Pause" }

    var body: some View {
        let size = Self.size(compact)
        let current = session
        let linked = task
        Group {
            if compact {
                HStack(spacing: 6) {
                    countdown(current, small: true)
                    Spacer(minLength: 0)
                    primaryControl(current, task: linked, small: true)
                    IconButton("Show details", "arrow.up.left.and.arrow.down.right", action: resize)
                }.padding(.horizontal, 12)
            } else {
                VStack(spacing: 0) {
                    header(current, linked)
                    detail(current, linked)
                    Divider()
                    HStack(spacing: 8) {
                        primaryControl(current, task: linked, small: false)
                        if let current {
                            Button(current.isBreak ? "End break" : "End focus") {
                                guard model.enabled(.focus) else { return }
                                model.changeFocus(current) { $0.finish() }
                            }.help("End this timer and leave the task unchanged")
                        } else {
                            Menu("\(model.prefs.focusMinutes) min") {
                                ForEach([10, 15, 25, 45, 60, 90], id: \.self) { n in
                                    Button("\(n) minutes") { model.prefs.focusMinutes = n }
                                }
                            }.fixedSize()
                            Button {
                                if model.enabled(.focus) { model.startBreak(minutes: 5) }
                            } label: { Image(systemName: "cup.and.saucer") }
                                .accessibilityLabel("Start a 5 minute break").help("Start a 5-minute break")
                        }
                        Spacer(minLength: 2)
                        IconButton("Open Focus", "arrow.up.forward.app") { open(linked?.id) }
                        IconButton("Show timer only", "arrow.down.right.and.arrow.up.left", action: resize)
                    }.padding(.horizontal, 12).frame(height: 48)
                }
            }
        }.frame(width: size.width, height: size.height).background(.paper)
            .onChange(of: current?.id, initial: true) {
                if let current, !current.isBreak { savedTask = current.taskID }
                canUndo = nil
            }
            .onChange(of: taskID) { savedTask = taskID }
            .disabled(!model.enabled(.focus))
    }

    private func header(_ current: FocusSession?, _ linked: WorkItem?) -> some View {
        ZStack(alignment: .leading) {
            TimelineView(.periodic(from: .now, by: 10)) { context in
                let ratio = current.map { Double($0.elapsed(at: context.date)) / Double(max(1, $0.targetSeconds)) } ?? 0
                let wash = current?.isBreak == true
                    ? Color.adaptive(0xD9F2F1, 0x163039) : Color.adaptive(0xE2E8FF, 0x212C50)
                FocusHorizon(fraction: ratio, resting: current?.isBreak == true)
                    .overlay(LinearGradient(stops: [
                        .init(color: wash.opacity(0.91), location: 0),
                        .init(color: wash.opacity(0.82), location: 0.29),
                        .init(color: wash.opacity(0.03), location: 0.68),
                    ], startPoint: .leading, endPoint: .trailing))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: title).font(.system(size: 13, weight: .semibold)).lineLimit(1).help(title)
                countdown(current, small: false)
            }.padding(.horizontal, 16).foregroundStyle(Color.adaptive(0x233356, 0xFFFFFF))
        }.frame(height: 91).clipped().contentShape(Rectangle()).onTapGesture(count: 2) { open(linked?.id) }
    }

    private func countdown(_ current: FocusSession?, small: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: current?.resumedAt == nil ? 60 : 1)) { context in
            let seconds = current?.remaining(at: context.date) ?? model.prefs.focusMinutes * 60
            HStack(spacing: 9) {
                if small {
                    Image(systemName: current?.isBreak == true ? "cup.and.saucer.fill" : "timer")
                        .foregroundStyle(hue).font(.system(size: 15, weight: .medium))
                }
                Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                    .font(.system(size: small ? 24 : 33, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.75)
                    .accessibilityLabel("\(mode), \(seconds / 60) minutes and \(seconds % 60) seconds")
            }
        }
    }

    private func detail(_ current: FocusSession?, _ linked: WorkItem?) -> some View {
        HStack(spacing: 8) {
            if let note = model.notice, note.id == canUndo, note.undo != nil, model.enabled(.tasks) {
                InfoTag("Step done", symbol: "checkmark", color: .good)
                Spacer()
                Button("Undo") {
                    guard model.notice?.id == canUndo, model.enabled(.tasks) else { return }
                    model.undoNotice()
                }
            } else if let linked, !linked.isDone, let step = linked.steps.first(where: { !$0.isDone }) {
                Button {
                    guard model.enabled(.tasks), model.enabled(.focus) else { return }
                    let last = model.notice?.id
                    model.toggleFocusStep(step, in: linked)
                    if model.notice?.id != last { canUndo = model.notice?.id }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "circle").foregroundStyle(.mutedInk).font(.system(size: 16))
                        Text(step.title).multilineTextAlignment(.leading).lineLimit(2)
                        Spacer(minLength: 0)
                        Text("\(linked.steps.filter(\.isDone).count)/\(linked.steps.count)")
                            .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("Complete step\n\(step.title)")
                    .accessibilityLabel("Complete step, \(step.title)")
            } else {
                InfoTag(mode, symbol: current?.paused == true ? "pause.fill" : nil, color: hue)
                Spacer(minLength: 4)
                if linked?.isDone == true {
                    Text("Task complete").foregroundStyle(.good)
                } else if let end = current?.predictedEnd {
                    Text("Ends \(end, style: .time)").foregroundStyle(.mutedInk)
                } else if let current {
                    Text(Display.minutes(current.targetSeconds / 60)).foregroundStyle(.mutedInk)
                } else {
                    Button("Choose a task") { open(nil) }.buttonStyle(.plain).foregroundStyle(.brand)
                        .disabled(!model.enabled(.tasks))
                }
            }
        }.padding(.horizontal, 14).frame(height: 50)
    }

    private func primaryControl(_ current: FocusSession?, task: WorkItem?, small: Bool) -> some View {
        Button {
            guard model.enabled(.focus) else { return }
            if let current {
                model.changeFocus(current) { if $0.paused { $0.resume() } else { $0.pause() } }
            } else {
                guard task == nil || model.enabled(.tasks) else { return }
                model.startFocus(task: task, minutes: model.prefs.focusMinutes)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: current?.resumedAt == nil ? "play.fill" : "pause.fill")
                if !small { Text(primary) }
            }
        }.buttonStyle(.borderedProminent).tint(hue).accessibilityLabel(primary).help(primary)
    }
}
