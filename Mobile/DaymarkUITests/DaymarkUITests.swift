#if DEBUG && targetEnvironment(simulator)
import XCTest
import UIKit

@MainActor
final class DaymarkUITests: XCTestCase {
    private func launchPreview(query: String? = nil) -> XCUIApplication {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        // Each preview launch creates a fresh sample store and resets preview
        // preferences. Fail closed if paired with a build lacking the preview.
        app.launchEnvironment["DAYMARK_MOBILE_PREVIEW"] = "1"
        app.launchEnvironment["DAYMARK_MOBILE_PAGE"] = "dashboard"
        if let query { app.launchEnvironment["DAYMARK_MOBILE_QUERY"] = query }
        app.launchEnvironment["DAYMARK_DATABASE"] = "/dev/null/DaymarkUITests.sqlite"
        app.launch()
        XCTAssertTrue(app.navigationBars["Today"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Complete Sketch the opening spread"].exists)
        return app
    }

    /// Store only the foreground fixture app, never a full desktop or other app.
    private func capture(_ name: String, in app: XCUIApplication) {
        guard app.launchEnvironment["DAYMARK_MOBILE_PREVIEW"] == "1", app.state == .runningForeground else {
            XCTFail("Expected an active Daymark preview.")
            return
        }
        let device = UIDevice.current.userInterfaceIdiom == .pad ? "pad" : "phone"
        let shot = XCTAttachment(screenshot: app.screenshot(), quality: .original)
        shot.name = device + "-" + name
        shot.lifetime = .keepAlways
        add(shot)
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

    func testMeaningTogglePreservesExactAndLinkedResults() {
        let app = launchPreview(query: "lens")
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Search tasks, notes and links'")).firstMatch.tap()
        let meaning = app.switches.matching(identifier: "search.meaning").firstMatch
        XCTAssertTrue(meaning.waitForExistence(timeout: 5))
        XCTAssertEqual(meaning.value as? String, "0")
        let status = app.staticTexts["search.meaning.status"]
        XCTAssertFalse(status.exists)
        let note = "North bank walk"
        let task = "Walk the north bank"
        let direct = app.buttons["Show connections for " + note]
        let linked = app.buttons.matching(NSPredicate(
            format: "label CONTAINS %@ AND label CONTAINS %@", task, note
        )).firstMatch
        XCTAssertTrue(direct.waitForExistence(timeout: 5))
        XCTAssertTrue(linked.exists)

        // SwiftUI may expose the switch thumb as a child of the labeled row.
        func toggle(expect value: String) {
            let thumb = meaning.switches.firstMatch
            if thumb.exists {
                // Aim at the current knob, including with the wider iPad track.
                let x: CGFloat = value == "1" ? 0.3 : 0.7
                thumb.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.5)).tap()
            } else {
                meaning.tap()
            }
            // Wait for both the accessibility value and the footer transition.
            // A second tap would undo the requested action.
            let updated = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value),
                                                     object: meaning)
            wait(for: [updated], timeout: 5)
            XCTAssertEqual(meaning.value as? String, value)
        }
        toggle(expect: "1")
        XCTAssertTrue(status.waitForExistence(timeout: 30))
        // The simulator may have no local embeddings. Never request a download.
        let message = status.label
        XCTAssertTrue(message.contains("Apple English compared") ||
                      message.contains("Apple English model is unavailable"), message)
        XCTAssertTrue(direct.exists && linked.exists)
        capture("meaning", in: app)

        toggle(expect: "0")
        let hidden = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: status)
        wait(for: [hidden], timeout: 5)
        XCTAssertFalse(status.exists)
        XCTAssertTrue(direct.exists && linked.exists)
        linked.tap()
        XCTAssertTrue(app.navigationBars["Edit task"].waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        XCTAssertEqual(field.value as? String, task)
    }

    // Exercise the same workflow from each layout, starting from a fresh
    // disposable dashboard rather than opening the target screen directly.
    private func openPage(_ title: String, in app: XCUIApplication) {
        let tabs = app.tabBars.firstMatch
        if tabs.exists && tabs.buttons[title].exists {
            tabs.buttons[title].tap()
        } else {
            if tabs.exists { tabs.buttons["More"].tap() }
            let link = app.descendants(matching: .any).matching(identifier: "page." + title.lowercased()).firstMatch
            XCTAssertTrue(link.waitForExistence(timeout: 5))
            link.tap()
        }
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5))
    }

    private func taskRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
        let row = app.buttons.matching(NSPredicate(
            format: "identifier == 'task.edit' AND label CONTAINS %@", title
        )).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        return row
    }

    func testQuickAddTypedEnglishTask() {
        let app = launchPreview()
        openPage("Tasks", in: app)
        // The parsed date takes the task out of the selected Inbox filter.
        app.buttons["Inbox, 0"].tap()
        app.buttons["quickAdd.open"].tap()
        let input = app.descendants(matching: .any).matching(identifier: "quickAdd.input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["quickAdd.save"].isEnabled)
        input.tap()
        input.typeText("Review maps tomorrow at 3pm 45m #print")
        checkQuickAdd("Review maps", capture: "quick-add-en", in: app)
    }

    func testQuickAddKoreanExample() {
        let app = launchPreview()
        openPage("Tasks", in: app)
        app.buttons["quickAdd.open"].tap()
        // The fill example exercises Korean parsing even with only the
        // English simulator keyboard installed. Filling must leave a draft.
        let example = app.buttons["quickAdd.example.ko"]
        XCTAssertTrue(example.waitForExistence(timeout: 5))
        example.tap()
        checkQuickAdd("교정본 검토", capture: "quick-add-ko", in: app)
    }

    private func checkQuickAdd(_ title: String, capture name: String, in app: XCUIApplication) {
        let preview = app.staticTexts["quickAdd.preview.title"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, title)
        let save = app.buttons["quickAdd.save"]
        XCTAssertTrue(save.isEnabled)
        capture(name, in: app)
        save.tap()
        let row = taskRow(title, in: app)
        XCTAssertTrue(row.label.contains("15:00"), row.label)
        XCTAssertTrue(row.label.contains("45 min"), row.label)
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == %@", "Complete " + title)).count, 1)
    }

    func testWrongKeyboardRepairAndUndoLeaveQuickAddUnsaved() {
        let app = launchPreview()
        openPage("Tasks", in: app)
        app.buttons["quickAdd.open"].tap()
        let input = app.descendants(matching: .any).matching(identifier: "quickAdd.input").firstMatch
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("dkssud")
        let preview = app.staticTexts["quickAdd.preview.title"]
        XCTAssertTrue(preview.waitForExistence(timeout: 5))
        XCTAssertEqual(preview.label, "dkssud")

        let disclosure = app.descendants(matching: .any).matching(identifier: "quickAdd.layout").firstMatch
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5))
        disclosure.tap()
        // On iOS a DisclosureGroup can propagate its identifier to child
        // controls. Locate the action by the exact correction VoiceOver reads.
        let repair = app.buttons.matching(NSPredicate(format: "label == %@", "Replace dkssud with 안녕")).firstMatch
        XCTAssertTrue(repair.waitForExistence(timeout: 5))
        XCTAssertEqual(repair.label, "Replace dkssud with 안녕")
        XCTAssertEqual(input.value as? String, "dkssud")
        capture("wrong-keyboard", in: app)
        repair.tap()
        XCTAssertEqual(preview.label, "안녕")
        XCTAssertEqual(input.value as? String, "안녕")
        capture("keyboard-repaired", in: app)
        app.buttons["quickAdd.restore"].tap()
        XCTAssertEqual(preview.label, "dkssud")
        XCTAssertEqual(input.value as? String, "dkssud")

        app.navigationBars["Quick add"].buttons["Cancel"].tap()
        app.buttons["Discard"].tap()
        XCTAssertTrue(app.buttons["Open, 3"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Complete dkssud"].exists)
        XCTAssertFalse(app.buttons["Complete 안녕"].exists)
    }

    func testShortlistOpensChosenTaskWithoutChangingScheduleOrPriority() {
        let app = launchPreview()
        openPage("Tasks", in: app)
        let rows = app.buttons.matching(identifier: "task.edit")
        let before = rows.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(before.count, 3)
        app.buttons["shortlist.open"].tap()
        let compare = app.buttons["shortlist.compare"]
        XCTAssertTrue(compare.waitForExistence(timeout: 5))
        compare.tap()

        // Prefer the second card in both comparisons. The first task in the
        // original pool is now outside the two available places.
        let second = app.buttons["shortlist.choose.2"]
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        let walk = "Walk the north bank"
        let proof = "Send a proof to Mina"
        XCTAssertEqual(second.label, "Choice 2, " + walk)
        capture("shortlist", in: app)
        second.tap()
        XCTAssertEqual(second.label, "Choice 2, " + proof)
        second.tap()
        let firstResult = app.buttons["shortlist.result.0"]
        XCTAssertTrue(firstResult.waitForExistence(timeout: 5))
        XCTAssertEqual(firstResult.label, "Open " + walk)
        XCTAssertEqual(app.buttons["shortlist.result.1"].label, "Open " + proof)
        capture("shortlist-results", in: app)
        firstResult.tap()
        let editor = app.navigationBars["Edit task"]
        XCTAssertTrue(editor.waitForExistence(timeout: 5))
        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        XCTAssertEqual(field.value as? String, walk)
        editor.buttons["Cancel"].tap()
        app.buttons["shortlist.close"].tap()
        XCTAssertTrue(app.buttons["Open, 3"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Done, 1"].exists)
        XCTAssertEqual(rows.allElementsBoundByIndex.map(\.label), before)
    }

    func testFindTimeSchedulesInboxTaskAfterReview() {
        let app = launchPreview()
        openPage("Tasks", in: app)
        app.navigationBars["Tasks"].buttons["New task"].tap()
        let field = app.descendants(matching: .any).matching(identifier: "task.title").firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        let title = "Compare the proofs"
        field.tap()
        field.typeText(title)
        app.navigationBars["New task"].buttons["Save"].tap()
        XCTAssertTrue(app.buttons["Inbox, 1"].waitForExistence(timeout: 5))

        openPage("Planner", in: app)
        // An empty future day has a stable first opening even after hours.
        app.buttons["Next week"].tap()
        app.buttons["planner-find-time"].tap()
        let first = app.buttons["planner-opening-0"]
        XCTAssertTrue(first.waitForExistence(timeout: 5))
        XCTAssertTrue(first.label.contains("09:00") && first.label.contains("09:30"), first.label)
        let confirm = app.buttons["planner-confirm-time"]
        XCTAssertFalse(confirm.exists)
        capture("find-time", in: app)
        first.tap()
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        XCTAssertTrue(app.navigationBars["Review time"].exists)
        capture("time-review", in: app)
        confirm.tap()
        let block = taskRow(title, in: app)
        XCTAssertTrue(block.label.contains("09:00 to 09:30"), block.label)
        openPage("Tasks", in: app)
        XCTAssertTrue(app.buttons["Inbox, 0"].exists)
        XCTAssertTrue(taskRow(title, in: app).label.contains("09:00"))
    }

    func testTaskReminderSurvivesReopeningWithoutEnablingNotifications() {
        let app = launchPreview()
        openPage("Tasks", in: app)
        let title = "Sketch the opening spread"
        taskRow(title, in: app).tap()
        let picker = app.descendants(matching: .any).matching(identifier: "task.reminder").firstMatch
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        let offset = "15 min before"
        picker.tap()
        let choice = app.buttons[offset]
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        capture("reminder-picker", in: app)
        choice.tap()
        app.navigationBars["Edit task"].buttons["Save"].tap()
        taskRow(title, in: app).tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 5))
        XCTAssertEqual(picker.value as? String, offset)
        capture("reminder-saved", in: app)
        app.navigationBars["Edit task"].buttons["Cancel"].tap()

        // The preview guard must prevent any system permission request.
        // Never tap the opt-in control, even if it is unexpectedly enabled.
        openPage("Settings", in: app)
        let enable = app.buttons["alerts.enable"]
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        XCTAssertFalse(enable.isEnabled)
    }
}
#endif
