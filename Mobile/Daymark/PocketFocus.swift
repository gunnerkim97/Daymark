import SwiftUI

extension PocketStore {
    var activeTimer: FocusSession? { sessions.first(where: { $0.active }) }
    func timer(_ action: TimerAction) {
        attempt {
            try database.transaction {
                var timer = try database.all(FocusSession.self).first { $0.active }
                switch action {
                case .start(let minutes, let task):
                    guard timer == nil else { return }
                    timer = FocusSession(task: task, minutes: minutes)
                case .pause: timer?.pause()
                case .resume: timer?.resume()
                case .end: timer?.finish()
                }
                if let timer { try database.save(timer) }
            }
            try refresh()
        }
    }

    enum TimerAction {
        case start(Int, WorkItem?), pause, resume, end
    }
}

struct PocketSunset: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(
                Gradient(colors: [Color(red: 0.78, green: 0.82, blue: 1), Color(red: 1, green: 0.84, blue: 0.70)]),
                startPoint: .zero, endPoint: CGPoint(x: w * 0.5, y: h * 0.85)))
            let r = min(w, h) * 0.13
            context.fill(Path(ellipseIn: CGRect(x: w * 0.76 - r, y: h * 0.47 - r, width: 2*r, height: 2*r)),
                         with: .color(.init(red: 1, green: 0.97, blue: 0.82)))
            for i in 0..<3 {
                var band = Path()
                band.move(to: CGPoint(x: 0, y: h))
                for x in stride(from: 0, through: 100, by: 1) {
                    let t = Double(x) * 0.01
                    let y = 0.63 + 0.115 * Double(i) + 0.054 * sin(t * 11 + Double(i)) + 0.032 * cos(t * 17 - Double(i))
                    band.addLine(to: CGPoint(x: t * w, y: y * h))
                }
                band.addLine(to: CGPoint(x: w, y: h))
                band.closeSubpath()
                context.fill(band, with: .color(Color(red: 0.19, green: 0.25, blue: 0.54).opacity(0.24 + Double(i) * 0.18)))
            }
        }.accessibilityHidden(true)
    }
}

struct PocketClock: View {
    var session: FocusSession?
    var minutes = 25
    var size: CGFloat = 34
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { clock in
            let seconds = session?.remaining(at: clock.date) ?? minutes * 60
            Text(String(format: "%02d:%02d", seconds / 60, seconds % 60))
                .font(.system(size: size, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.55)
                .accessibilityLabel("\(seconds / 60) minutes \(seconds % 60) seconds")
        }
    }
}

struct PocketFocus: View {
    @EnvironmentObject private var store: PocketStore
    @State private var minutes = 25
    @State private var chosen: UUID?
    var body: some View {
        List {
            Section {
                let timer = store.activeTimer
                ZStack(alignment: .topLeading) {
                    PocketSunset()
                    VStack(alignment: .leading, spacing: 6) {
                        Text(timer?.title ?? "Open focus").font(.headline).lineLimit(2)
                        PocketClock(session: timer, minutes: minutes, size: 58)
                    }.padding(22).foregroundStyle(Color(red: 0.18, green: 0.19, blue: 0.36))
                }.frame(height: 236).listRowInsets(EdgeInsets())
                if let timer {
                    HStack {
                        Button(timer.paused ? "Resume" : "Pause", systemImage: timer.paused ? "play.fill" : "pause.fill") {
                            store.timer(timer.paused ? .resume : .pause)
                        }.buttonStyle(.borderedProminent)
                        Spacer()
                        Button("End session", role: .destructive) { store.timer(.end) }.buttonStyle(.bordered)
                    }
                } else {
                    Picker("Task", selection: $chosen) {
                        Text("Open focus").tag(nil as UUID?)
                        ForEach(store.tasks.filter { !$0.isDone }) { Text($0.title).tag(Optional($0.id)) }
                    }
                    Picker("Minutes", selection: $minutes) {
                        ForEach([5, 15, 25, 45, 60], id: \.self) { Text("\($0)").tag($0) }
                    }.pickerStyle(.segmented)
                    Button("Start \(minutes) minutes", systemImage: "play.fill") {
                        store.timer(.start(minutes, store.tasks.first { $0.id == chosen }))
                    }.buttonStyle(.borderedProminent)
                }
            }
            Section("Recent on this device") {
                if store.sessions.allSatisfy(\.active) {
                    Text("Completed sessions appear here.").foregroundStyle(.secondary)
                }
                ForEach(store.sessions.filter { !$0.active }.prefix(12)) { timer in
                    HStack {
                        VStack(alignment: .leading) {
                            Text(timer.title).lineLimit(1)
                            Text(timer.startedAt, style: .date).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("\(timer.accumulated / 60) min").monospacedDigit()
                    }
                }
            }
        }.navigationTitle("Focus")
    }
}
