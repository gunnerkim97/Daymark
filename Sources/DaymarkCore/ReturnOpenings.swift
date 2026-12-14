import Foundation

extension ReturnWindow {
    /// A complete Planner opening enclosed by the two visits. What fits?
    /// can select this exact slot by day and end minute, even as "now" moves.
    public struct Opening: Identifiable, Sendable, Equatable {
        public let day: Date
        public let start: Int
        public let end: Int
        public var minutes: Int { end - start }
        public var id: String { "\(day.timeIntervalSinceReferenceDate)/\(end)" }
    }

    /// nil means that a task moved or selected calendars have not loaded.
    /// Do not advertise the entire unattended interval as free time.
    public func openings(tasks: [WorkItem], now: Date, workHours: WorkHours? = nil,
                         context: PlannerAvailability = .init(), planner: Planner = Planner()) -> [Opening]? {
        guard now < check.start else { return [] }
        guard planner.calendar.timeZone.identifier == zone,
              launch.matches(tasks.first { $0.id == launch.id }, planner: planner),
              check.matches(tasks.first { $0.id == check.id }, planner: planner) else { return nil }

        let day = planner.calendar.startOfDay(for: launch.start)
        let span = planner.calendar.isDate(day, inSameDayAs: check.start) ? 1 : 2
        let request = PlannerRequest(day: day, now: now, days: span, start: context.start,
                                     end: context.end, gap: context.gap, workHours: workHours)
        let padding = context.gap > 0 ? 1 : 0
        guard request.valid,
              context.busy.allSatisfy({ CalendarBusySpan.isBlock($0.id) && $0.day != nil && $0.minute != nil }),
              ((-padding)..<(span + padding)).allSatisfy({ context.checked(planner.addingDays($0, to: day)) }) else { return nil }
        let days = planner.capacities(tasks: tasks + context.busy, request: request)
        var result = [Opening]()
        for date in days {
            for slot in date.slots {
                guard let start = planner.date(on: date.date, minute: slot.lowerBound),
                      start >= launch.end, start < check.start,
                      start.addingTimeInterval(TimeInterval(slot.count) * 60) <= check.start else { continue }
                result.append(Opening(day: date.date, start: slot.lowerBound, end: slot.upperBound))
            }
        }
        return result
    }
}
