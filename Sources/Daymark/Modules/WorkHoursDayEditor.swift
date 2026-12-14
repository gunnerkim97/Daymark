import SwiftUI
import DaymarkCore

struct WorkHoursBar: View {
    let day: WorkHoursDay

    var body: some View {
        Canvas { context, size in
            let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 3)
            context.fill(track, with: .color(.line))
            guard day.working, day.issue == nil else { return }
            context.clip(to: track)
            let scale = size.width / 1440
            for slot in day.intervals {
                let rect = CGRect(x: CGFloat(slot.lowerBound) * scale, y: 0,
                                  width: CGFloat(slot.count) * scale, height: size.height)
                context.fill(Path(rect), with: .color(.tide))
            }
            for pause in day.breaks {
                let rect = CGRect(x: CGFloat(pause.start) * scale, y: 0,
                                  width: CGFloat(pause.end - pause.start) * scale, height: size.height)
                context.fill(Path(rect), with: .color(.amber.opacity(0.5)))
            }
        }.accessibilityHidden(true)
    }
}

struct WorkHoursDayEditor: View {
    let title: String
    @Binding var day: WorkHoursDay
    let copy: ((Bool) -> Void)?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                Spacer()
                Toggle("Workday", isOn: $day.working).toggleStyle(.checkbox)
                if let copy {
                    Menu {
                        Button("Copy to Monday–Friday") { copy(false) }
                        Button("Copy to every day") { copy(true) }
                    } label: {
                        Label("Copy hours", systemImage: "doc.on.doc")
                    }.fixedSize().disabled(day.issue != nil)
                }
            }
            if day.working {
                HStack(spacing: 10) {
                    Text("Start")
                    clock("Workday start", value: $day.start)
                    Text("End").padding(.leading, 5)
                    clock("Workday end", value: $day.end, end: true)
                    Spacer()
                    if day.issue == nil { InfoTag(Display.minutes(day.minutes) + " work", color: .tide) }
                }
                WorkHoursBar(day: day).frame(height: 9)
                HStack {
                    Label("Protected breaks", systemImage: "cup.and.saucer").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.amber)
                    Spacer()
                    Button("Add break", systemImage: "plus", action: addBreak)
                        .disabled(day.breaks.count >= 8 || day.intervals.isEmpty)
                }
                if day.breaks.isEmpty {
                    Text("Save time for lunch or another daily pause. Plans keep these minutes clear.")
                        .foregroundStyle(.mutedInk).font(.system(size: 12))
                        .fixedSize(horizontal: false, vertical: true)
                }
                ForEach(day.breaks.indices, id: \.self) { index in
                    let rule = Binding<WorkHoursBreak>(get: {
                        day.breaks.indices.contains(index) ? day.breaks[index] : WorkHoursBreak(start: 720, end: 780)
                    }, set: { value in
                        if day.breaks.indices.contains(index) { day.breaks[index] = value }
                    })
                    HStack(spacing: 8) {
                        TextField("Break name", text: rule.title).textFieldStyle(.roundedBorder)
                        clock("Break start", value: rule.start)
                        Text("to").foregroundStyle(.mutedInk)
                        clock("Break end", value: rule.end, end: true)
                        IconButton("Remove break \(index + 1)", "minus.circle") {
                            if day.breaks.indices.contains(index) { day.breaks.remove(at: index) }
                        }
                    }
                }
            } else {
                HStack(spacing: 12) {
                    Image(systemName: "sun.max").foregroundStyle(.amber).font(.system(size: 21))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Day off").fontWeight(.semibold)
                        Text("The planner will skip this day.").foregroundStyle(.mutedInk)
                    }
                }.padding(.vertical, 15)
            }
        }.panel(padding: 16)
    }

    private func clock(_ label: String, value: Binding<Int>, end: Bool = false) -> some View {
        // A fixed reference avoids changing the civil time when editing
        // a date whose local clock jumps forward or repeats an hour.
        let planner = Planner()
        let anchor = Date(timeIntervalSince1970: 0)
        let clock = Binding<Date>(get: {
            planner.date(on: anchor, minute: value.wrappedValue % 1440) ?? anchor
        }, set: { date in
            let minute = planner.minute(of: date)
            value.wrappedValue = end && minute == 0 ? 1440 : minute
        })
        return DatePicker(label, selection: clock, displayedComponents: .hourAndMinute)
            .datePickerStyle(.field).labelsHidden().fixedSize()
            .accessibilityLabel(label)
            .help(end ? "Midnight ends the workday." : label)

    }

    private func addBreak() {
        let newBreak: WorkHoursBreak
        if day.intervals.contains(where: { $0.lowerBound <= 720 && $0.upperBound >= 780 }) {
            newBreak = WorkHoursBreak(start: 720, end: 780, title: "Lunch")
        } else if let room = day.intervals.max(by: { $0.count < $1.count }) {
            let length = min(30, room.count)
            let midpoint = room.lowerBound + (room.count - length) / 2
            let start = max(room.lowerBound, midpoint / 15 * 15)
            newBreak = WorkHoursBreak(start: start, end: start + length)
        } else { return }
        day.breaks.append(newBreak)
        day.breaks.sort { $0.start < $1.start }
    }
}
