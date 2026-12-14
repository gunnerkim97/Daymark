import SwiftUI
import DaymarkCore

extension PersonRecord.Tint {
    var color: Color {
        switch self {
        case .blue: return .brand
        case .green: return .good
        case .coral: return .coral
        case .teal: return .tide
        case .violet: return .iris
        case .orange: return .amber
        }
    }
}

extension PersonRecord.Channel {
    var symbol: String {
        switch self {
        case .meeting: return "person.2"
        case .message: return "bubble.left"
        case .call: return "phone"
        case .email: return "envelope"
        case .other: return "text.bubble"
        }
    }
}

extension PersonRecord.Direction {
    var color: Color { self == .promised ? .tide : .iris }
    var symbol: String { self == .promised ? "arrow.up.right" : "arrow.down.left" }
}

extension PeopleReport.Reason {
    var symbol: String {
        switch self {
        case .contact: return "bubble.left"
        case .promised: return PersonRecord.Direction.promised.symbol
        case .waiting: return PersonRecord.Direction.waiting.symbol
        }
    }
}

struct PeopleAvatar: View {
    let person: PersonRecord
    var side: CGFloat = 36
    private var initials: String {
        let parts = person.name.split(whereSeparator: \.isWhitespace)
        if let a = parts.first?.first, parts.count > 1, let b = parts.last?.first {
            return (String(a) + String(b)).uppercased()
        }
        return String(person.name.prefix(1)).uppercased()
    }

    var body: some View {
        let color = person.tint.color
        Text(initials)
            .font(.system(size: side * 0.39, weight: .semibold, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.66).foregroundStyle(color)
            .frame(width: side, height: side)
            .background(color.opacity(0.11), in: Circle())
            .overlay(Circle().strokeBorder(color.opacity(0.13)))
            .accessibilityHidden(true)
    }
}

struct PeopleDate: View {
    let date: Date
    let today: Date
    var dense = false
    private var label: String {
        if date == today { return "Today" }
        if date < today {
            let days = Calendar.current.dateComponents([.day], from: date, to: today).day ?? 0
            if dense { return "\(days)d late" }
            return days == 1 ? "1 day late" : "\(days) days late"
        }
        if date == Planner().addingDays(1, to: today) { return "Tomorrow" }
        if !Calendar.current.isDate(date, equalTo: today, toGranularity: .year) {
            return date.formatted(date: .numeric, time: .omitted)
        }
        return date.formatted(.dateTime.month(.abbreviated).day())
    }
    var body: some View {
        InfoTag(label, symbol: dense ? nil : "calendar",
                color: date < today ? .coral : date == today ? .amber : .mutedInk, dense: dense)
            .help(date.formatted(date: .complete, time: .omitted))
            .accessibilityLabel(date.formatted(date: .complete, time: .omitted) + ", " + label)
    }
}

struct PeopleData<Content: View>: View {
    @EnvironmentObject private var model: Workspace
    @ViewBuilder let content: (PeopleReport) -> Content
    private struct Key: Equatable {
        let stamp: UUID?
        let today: Date
    }
    @State private var projection: (Key, PeopleReport)?
    var body: some View {
        let today = Calendar.current.startOfDay(for: model.now)
        let key = Key(stamp: model.stamp(PersonRecord.self), today: today)
        Group {
            if let (last, report) = projection {
                content(report).disabled(last != key)
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: key) {
            guard projection?.0 != key else { return }
            let people = model.items(PersonRecord.self)
            let now = model.now
            let report = await Task.detached(priority: .userInitiated) {
                PeopleReport(people: people, now: now)
            }.value
            if !Task.isCancelled { projection = (key, report) }
        }
    }
}

extension Workspace {
    func commitPerson(_ next: PersonRecord, replacing original: PersonRecord?, message: String,
                      task: WorkItem? = nil, note: Note? = nil) throws {
        try changePeople(message) {
            try $0.save(next, replacing: original, now: now, reviewedTask: task, reviewedNote: note)
        }
    }

    func changePeople(_ description: String, apply: (PeopleService) throws -> PeopleService.Change) throws {
        guard enabled(.people) else { throw DaymarkError("Enable People in Settings to save this change.") }
        do {
            let receipt = try apply(PeopleService(database: db))
            reload()
            toast(description) { [weak self] in
                self?.write { try PeopleService(database: $0).undo(receipt) }
            }
        } catch {
            reload()
            throw error
        }
    }

    func updatePerson(_ person: PersonRecord, message: String, change: (inout PersonRecord) -> Void) {
        var next = person
        change(&next)
        guard next != person else { return }
        do { try commitPerson(next, replacing: person, message: message) }
        catch { report(error) }
    }
}

struct PeopleWeek: View {
    let report: PeopleReport
    var selected: Date?
    var small = false
    let choose: (Date) -> Void

    var body: some View {
        let peak = CGFloat(max(1, report.days.map(\.count).max() ?? 0))
        return HStack(alignment: .bottom, spacing: small ? 3 : 5) {
            ForEach(report.days) { value in
                let active = value.id == selected
                let today = value.id == report.today
                let color: Color = today ? .coral : .brand
                let height: CGFloat = small ? 28 : 35
                let label = value.id.formatted(.dateTime.weekday(.wide).month().day())
                let unit = value.count == 1 ? "person" : "people"
                let description = "\(label), \(value.count) \(unit)" + (today ? " including overdue" : "")
                Button { choose(value.id) } label: {
                    VStack(spacing: small ? 3 : 5) {
                        Text(value.count.formatted()).font(.system(size: small ? 11.5 : 12.5, weight: .semibold))
                            .monospacedDigit().lineLimit(1).minimumScaleFactor(0.72)
                            .foregroundStyle(value.count == 0 ? Color.mutedInk : color)
                        ZStack(alignment: .bottom) {
                            Rectangle().fill(.line).frame(height: 1)
                            if value.count > 0 {
                                RoundedRectangle(cornerRadius: 3)
                                    .fill(color.opacity(today || active ? 0.92 : 0.57))
                                    .frame(maxWidth: small ? 14 : 19)
                                    .frame(height: CGFloat(value.count) / peak * height)
                            }
                        }.frame(height: height, alignment: .bottom)
                        Text(value.id, format: .dateTime.weekday(.abbreviated))
                            .font(.system(size: 11.5, weight: today || active ? .semibold : .regular))
                            .lineLimit(1).minimumScaleFactor(0.76)
                            .foregroundStyle(today || active ? color : .mutedInk)
                    }.padding(.vertical, small ? 1 : 5)
                        .frame(maxWidth: .infinity)
                        .background(active ? color.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 7))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).help(description)
                    .accessibilityLabel(description)
                    .accessibilityAddTraits(active ? .isSelected : [])
            }
        }.accessibilityElement(children: .contain)
    }
}
