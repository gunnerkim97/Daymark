#if DEBUG
import SwiftUI
import DaymarkCore

extension RenderFixtures {
    static func installForecast(_ model: Workspace) throws {
        guard model.isPreview else { throw DaymarkError("A forecast example needs a temporary database.") }
        let planner = Planner()
        let today = model.now
        func add(_ title: String, _ offset: Int, _ start: Int?, _ length: Int) throws {
            var value = WorkItem(title: title)
            value.day = planner.addingDays(offset, to: today)
            value.duration = length
            value.minute = start
            try model.db.storeTask(value)
        }
        let week = WorkHours()
        try model.db.save(week)
        try add("Photo walk", 1, 750, 105)
        try add("Review the first batch", 1, nil, 50)
        try add("Write the opening lines", 1, nil, 45)
        try add("Visit the printer", 2, 735, 90)
        try add("Meet the bookbinder", 2, 900, 90)
        try add("Compare the proofs", 2, nil, 90)
        try add("Print sequence", 3, 630, 90)
        try add("Edit the closing story", 3, nil, 55)
        try add("Plan the launch", 4, 565, 180)
        try add("Finish the cover", 4, nil, 120)
        model.reload()
    }
}
#endif
