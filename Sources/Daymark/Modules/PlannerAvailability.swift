import DaymarkCore
import SwiftUI

extension Workspace {
    /// The same desktop settings and transient Calendar overlay are used
    /// here and when checking the work displaced by a shared break.
    func plannerAvailability(_ dates: Set<Date>) -> PlannerAvailability {
        let defaults = UserDefaults.standard
        func setting(_ key: String, _ fallback: Int) -> Int {
            isPreview ? fallback : defaults.object(forKey: key) as? Int ?? fallback
        }
        let hours = PlannerPreference.hours(start: setting(PlannerPreference.start, 540), end: setting(PlannerPreference.end, 1020))
        let gap = max(0, min(1440, setting(PlannerPreference.gap, 0)))
        let calendar = calendarConnection
        guard calendar.enabled, !calendar.chosen.isEmpty else {
            return .init(start: hours.lowerBound, end: hours.upperBound, gap: gap)
        }
        let coverage = dates.filter { calendar.ready(for: $0) }
        let blocks = calendar.blocks.filter { $0.day.map(dates.contains) == true }
        return .init(covered: coverage, busy: blocks, start: hours.lowerBound, end: hours.upperBound, gap: gap)
    }
}
