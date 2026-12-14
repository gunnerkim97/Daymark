import SwiftUI
import DaymarkCore

/// Each example runs against values created for this sheet. Even schedule
/// previews are pure calculations, with no access to Workspace or Database.
struct GuideExample: View {
    let topic: FieldGuideTopic
    let query: String

    @ViewBuilder var body: some View {
        switch topic {
        case .diary: GuideDiary()
        case .memory: GuideMemory()
        case .writing: GuideWriting()
        case .figures: GuideFigures()
        case .trials: GuideTrials()
        case .capture: GuideCapture()
        case .board: GuideBoard()
        case .meetings: GuideMeetings()
        case .playbooks: GuidePlaybooks()
        case .compare: GuideCompare()
        case .reading: GuideReading()
        case .planning: GuidePlanning()
        case .briefing: GuideBriefing()
        case .forecast: GuideForecast()
        case .habits: GuideHabit()
        case .review: GuideReview()
        case .map: GuideMap()
        case .projects: GuideProjects()
        case .before: GuideBefore()
        case .focus: GuideFocus()
        case .library: GuideLibrary()
        case .research: GuideResearch()
        case .agents: GuideConnections(query: query)
        case .routines: GuideRoutine()
        case .dashboard: GuideLayouts()
        case .recovery: GuideBackups(query: query)
        }
    }
}

struct GuideCaption: View {
    let text: String
    let icon: String
    init(_ text: String, _ icon: String) {
        self.text = text
        self.icon = icon
    }
    var body: some View {
        Label(text, systemImage: icon)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(.mutedInk)
            .lineLimit(1)
            .fixedSize()
    }
}

private struct GuideCapture: View {
    static let sample = "Edit the cover tomorrow 10:30 45m #print"
    @State private var input = Self.sample

    var body: some View {
        let parsed = TaskCapture(input)
        let task = parsed.task
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                GuideCaption("Edit this example", "pencil")
                Spacer()
                Button("Reset") { input = Self.sample }.buttonStyle(.plain)
                    .font(.callout).foregroundStyle(.brand).disabled(input == Self.sample)
            }
            TextField("Try a task title and time", text: $input).textFieldStyle(.roundedBorder)
                .accessibilityLabel("Example task")
            Text(verbatim: task.title.isEmpty ? "Enter a title to see the preview" : task.title)
                .font(.system(size: 14, weight: .medium)).lineLimit(1)
            HStack(spacing: 5) {
                InfoTag(task.day.map { $0.formatted(.dateTime.month(.abbreviated).day()) } ?? "Inbox",
                        symbol: "calendar", dense: true).fixedSize()
                InfoTag(task.minute.map(Display.time) ?? "Flexible", symbol: "clock", color: .mutedInk, dense: true).fixedSize()
                InfoTag(Display.minutes(task.duration), symbol: "timer", color: .iris, dense: true).fixedSize()
                if let project = parsed.projectName {
                    InfoTag(project, symbol: "folder", color: .tide, dense: true)
                } else if let tag = task.tags.first {
                    InfoTag(tag, symbol: "number", color: .tide, dense: true)
                }
            }
        }
    }
}

private struct GuidePlanning: View {
    @State private var minutes = 45

    private var start: Int? {
        let day = Calendar.current.startOfDay(for: Date())
        let request = PlannerRequest(day: day, now: day, start: 540, end: 660)
        var call = WorkItem(title: "Call")
        call.day = day
        call.minute = 570
        call.duration = 30
        var edit = WorkItem(title: "Edit")
        edit.day = day
        edit.duration = minutes
        return Planner().preview(tasks: [call, edit], request: request).changes.first?.after.minute
    }

    var body: some View {
        let suggested = start
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                GuideCaption("Edit time", "timer")
                Spacer()
                Picker("Example task length", selection: $minutes) {
                    ForEach([15,30,45,90], id: \.self) { value in Text("\(value)m").tag(value) }
                }.pickerStyle(.segmented).labelsHidden().frame(width: 210)
            }
            GeometryReader { geo in
                let unit = geo.size.width / 120
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 7).fill(.wash)
                    block("Call", color: .mutedInk, width: unit * 30).offset(x: unit * 30)
                    if let suggested {
                        block("Edit", color: .brand, width: unit * CGFloat(minutes))
                            .offset(x: unit * CGFloat(suggested - 540))
                    }
                }
            }.frame(height: 28).accessibilityHidden(true)
            HStack {
                Text("09:00")
                Spacer()
                Text("10:00")
                Spacer()
                Text("11:00")
            }.font(.system(size: 11.5)).monospacedDigit().foregroundStyle(.mutedInk)
            if let suggested {
                InfoTag("Edit  \(Display.time(suggested)) – \(Display.time(suggested + minutes))",
                        symbol: "checkmark.circle", color: .good, dense: true)
            } else {
                InfoTag("Longest opening is 60 min", symbol: "clock", color: .amber, dense: true)
            }
        }.accessibilityElement(children: .contain)
            .accessibilityLabel("A call from 09:30 to 10:00 divides two available hours.")
    }

    private func block(_ text: String, color: Color, width: CGFloat) -> some View {
        Text(text).lineLimit(1).font(.system(size: 12, weight: .semibold)).foregroundStyle(color)
            .frame(width: max(1, width - 3), height: 28)
            .background(color.opacity(0.16), in: RoundedRectangle(cornerRadius: 6)).padding(.horizontal, 1.5)
    }
}

private struct GuideProjects: View {
    @State private var plan = 0
    private let days = ["Mon", "Tue", "Wed"]

    /// Relative to the same synthetic Monday for every time zone.
    private var late: Bool {
        let calendar = Calendar(identifier: .gregorian)
        guard let monday = calendar.date(from: DateComponents(year: 2027, month: 1, day: 4)),
              let tuesday = calendar.date(byAdding: .day, value: 1, to: monday) else { return plan > 1 }
        var project = Project(name: "Journal")
        var task = WorkItem(title: "Edit cover")
        task.day = calendar.date(byAdding: .day, value: plan, to: monday)
        task.projectID = project.id
        let milestone = RoadmapMilestone(title: "Proof", day: tuesday, taskID: task.id)
        project.milestones = [milestone]
        let row = RoadmapIndex(projects: [project], tasks: [task], now: monday, calendar: calendar).projects.first
        return row?.issue(for: milestone) == .taskAfterMilestone
    }

    var body: some View {
        let late = late
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                GuideCaption("Plan the edit", "calendar")
                Spacer()
                Picker("Example edit day", selection: $plan) {
                    ForEach(days.indices, id: \.self) { index in Text(days[index]).tag(index) }
                }.labelsHidden().pickerStyle(.segmented).frame(width: 194)
            }
            HStack(spacing: 5) {
                ForEach(days.indices, id: \.self) { index in
                    VStack(spacing: 3) {
                        HStack(spacing: 4) {
                            if plan == index {
                                Label("Edit", systemImage: "clock").foregroundStyle(late ? Color.coral : .tide)
                            } else { Text(" ").accessibilityHidden(true) }
                        }
                        if index == 1 {
                            Label("Proof", systemImage: "diamond.fill").foregroundStyle(.iris)
                        } else { Text(" ").accessibilityHidden(true) }
                    }.font(.system(size: 12, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(.canvas, in: RoundedRectangle(cornerRadius: 7))
                        .accessibilityElement(children: .combine)
                }
            }.accessibilityHidden(true)
            InfoTag(late ? "Edit falls after Tuesday’s proof" : "On time for Tuesday’s proof",
                    symbol: late ? "exclamationmark.triangle" : "checkmark.circle",
                    color: late ? .coral : .good, dense: true)
        }
    }
}

private struct GuideFocus: View {
    @State private var elapsed = 8.0
    var body: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .leading) {
                FocusHorizon(fraction: elapsed / 25)
                LinearGradient(stops: [
                    .init(color: .paper.opacity(0.78), location: 0),
                    .init(color: .paper.opacity(0.66), location: 0.21),
                    .init(color: .clear, location: 0.48)
                ], startPoint: .leading, endPoint: .trailing)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text("Example session").font(.system(size: 12, weight: .medium))
                    Text(String(format: "%02d:00", 25 - Int(elapsed))).monospacedDigit()
                        .font(.system(size: 25, weight: .medium, design: .rounded))
                }.foregroundStyle(.ink).padding(.leading, 15)
            }.frame(height: 70)
            HStack(spacing: 10) {
                Text("Elapsed").font(.callout).foregroundStyle(.mutedInk)
                Slider(value: $elapsed, in: 0...25, step: 1)
                    .accessibilityLabel("Example elapsed time")
                    .accessibilityValue("\(Int(elapsed)) of 25 minutes")
                    .tint(.iris)
                Text("\(Int(elapsed))m").monospacedDigit().font(.callout).frame(width: 31, alignment: .trailing)
            }
        }
    }
}
