#if DEBUG && targetEnvironment(simulator)
import XCTest

@MainActor
final class DaymarkUITests: XCTestCase {
    private func launchPreview() -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // Each preview launch creates a fresh sample store and resets preview
        // preferences. Fail closed if paired with a build lacking the preview.
        app.launchEnvironment["DAYMARK_MOBILE_PREVIEW"] = "1"
        app.launchEnvironment["DAYMARK_MOBILE_PAGE"] = "dashboard"
        app.launchEnvironment["DAYMARK_DATABASE"] = "/dev/null/DaymarkUITests.sqlite"
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Complete Sketch the opening spread"].exists)
        return app
    }

    func testLongPressDragAndUndoOnToday() {
        let app = launchPreview()
        let cards = app.descendants(matching: .any)
        let focus = cards.matching(identifier: "widget.focus").firstMatch
        let habits = cards.matching(identifier: "widget.habits").firstMatch
        XCTAssertTrue(focus.exists && habits.exists)

        // Leave room for the tab bar on smaller phones.
        if max(focus.frame.midY, habits.frame.midY) > app.frame.height * 0.88 {
            app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.7)).press(
                forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.45)),
                withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        focus.coordinate(withNormalizedOffset: .init(dx: 0.8, dy: 0.4)).press(forDuration: 0.85)
        let arrange = app.navigationBars["Arrange"]
        XCTAssertTrue(arrange.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Undo"].exists)
        // Compare relative positions so scrolling to reach Undo is harmless.
        let dx = habits.frame.midX - focus.frame.midX
        let dy = habits.frame.midY - focus.frame.midY
        XCTAssertGreaterThan(max(abs(dx), abs(dy)), 50)

        // Use the native drag interaction above the resize and hide controls.
        let grip = CGVector(dx: 0.5, dy: 0.35)
        focus.coordinate(withNormalizedOffset: grip).press(
            forDuration: 0.85, thenDragTo: habits.coordinate(withNormalizedOffset: grip),
            withVelocity: .slow, thenHoldForDuration: 0.4)
        let undo = app.buttons["Undo"]
        XCTAssertTrue(undo.waitForExistence(timeout: 5))
        XCTAssertEqual(focus.frame.midX - habits.frame.midX, dx, accuracy: 5)
        XCTAssertEqual(focus.frame.midY - habits.frame.midY, dy, accuracy: 5)

        undo.tap()
        XCTAssertEqual(habits.frame.midX - focus.frame.midX, dx, accuracy: 5)
        XCTAssertEqual(habits.frame.midY - focus.frame.midY, dy, accuracy: 5)
        arrange.buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
    }

    func testResizeHideAndRestoreWidgetsFromSettings() throws {
        let app = launchPreview()
        let elements = app.descendants(matching: .any)
        let tasks = elements.matching(identifier: "widget.tasks").firstMatch
        let focus = elements.matching(identifier: "widget.focus").firstMatch
        let originalWidth = tasks.frame.width
        try XCTSkipUnless(originalWidth > focus.frame.width * 1.5, "Resizing needs two dashboard columns.")

        app.navigationBars["Today"].buttons["Edit widgets"].tap()
        let menu = app.buttons["Resize or move Tasks"]
        XCTAssertTrue(menu.waitForExistence(timeout: 5))
        menu.tap()
        let standard = app.buttons["Standard width"]
        XCTAssertTrue(standard.waitForExistence(timeout: 5))
        standard.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        XCTAssertEqual(tasks.frame.width, focus.frame.width, accuracy: 6)
        app.buttons["Hide Tasks"].tap()
        app.navigationBars["Arrange"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        XCTAssertFalse(tasks.exists)

        let tabs = app.tabBars.firstMatch
        if tabs.exists { tabs.buttons["More"].tap() }
        let settings = elements.matching(identifier: "page.settings").firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 5))
        settings.tap()
        let choose = app.buttons["Choose widgets"]
        XCTAssertTrue(choose.waitForExistence(timeout: 5))
        choose.tap()
        let restore = app.buttons["Restore default layout"]
        XCTAssertTrue(restore.waitForExistence(timeout: 5))
        restore.tap()
        if tabs.exists { tabs.buttons["Today"].tap() }
        else { elements.matching(identifier: "page.dashboard").firstMatch.tap() }
        XCTAssertTrue(tasks.waitForExistence(timeout: 5))
        XCTAssertEqual(tasks.frame.width, originalWidth, accuracy: 2)
        XCTAssertTrue(app.buttons["Complete Sketch the opening spread"].exists)
    }

    func testSidebarNavigationAndProjectSearchOnIPad() throws {
        let app = launchPreview()
        try XCTSkipIf(app.tabBars.firstMatch.exists, "The sidebar requires regular width.")
        let sidebar = app.navigationBars["Daymark"]
        XCTAssertTrue(sidebar.waitForExistence(timeout: 5))
        for (id, title) in [("tasks", "Tasks"), ("planner", "Planner")] {
            app.descendants(matching: .any).matching(identifier: "page." + id).firstMatch.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
        }
        sidebar.buttons["Search"].tap()
        let query = app.searchFields.firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("north\n")
        app.segmentedControls.buttons["Projects"].tap()
        // Follow a project link from the matching task, then check the actual project detail.
        let task = "Walk the north bank"
        let project = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", "Field journal", task
        )).firstMatch
        XCTAssertTrue(project.waitForExistence(timeout: 5))
        project.tap()
        XCTAssertTrue(app.navigationBars["Project"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Complete " + task].exists)
    }

    func testCreateTaskAndCompleteItFromTasksTab() throws {
        let app = launchPreview()
        let tabs = app.tabBars.firstMatch
        try XCTSkipUnless(tabs.exists, "The tab bar is only shown in compact width.")
        app.navigationBars["Today"].buttons["New task"].tap()
        let save = app.navigationBars["New task"].buttons["Save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        XCTAssertFalse(save.isEnabled)
        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        let title = "Review field notes"
        field.tap()
        field.typeText(title)
        save.tap()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 5))
        tabs.buttons["Tasks"].tap()
        let complete = app.buttons["Complete " + title]
        XCTAssertTrue(complete.waitForExistence(timeout: 5))
        complete.tap()
        let done = app.buttons["Done, 2"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        done.tap()
        XCTAssertTrue(app.buttons["Reopen " + title].waitForExistence(timeout: 5))
        for page in ["Planner", "Notes", "Today"] {
            tabs.buttons[page].tap()
            XCTAssertTrue(app.navigationBars[page].waitForExistence(timeout: 5))
        }
    }

    func testSearchNoteBodyAndOpenLinkedTask() {
        let app = launchPreview()
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Search tasks, notes and links'")).firstMatch.tap()
        let query = app.searchFields.firstMatch
        XCTAssertTrue(query.waitForExistence(timeout: 5))
        query.tap()
        query.typeText("lens\n")
        // Only the linked note mentions a lens. The task row must explain the link.
        let note = "North bank walk"
        let task = "Walk the north bank"
        let linked = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", task, note)).firstMatch
        XCTAssertTrue(linked.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Show connections for " + note].exists)
        app.segmentedControls.buttons["Tasks"].tap()
        XCTAssertTrue(linked.waitForExistence(timeout: 5))
        linked.tap()
        XCTAssertTrue(app.navigationBars["Edit task"].waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        XCTAssertEqual(field.value as? String, task)
    }
}
#endif
