#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func transformChecks() async throws {
        guard model.isPreview, window is SnapshotWindow, window.alphaValue == 0,
              window.frame.maxX < 0, window.frame.maxY < 0 else { throw DaymarkError("Expected invisible transform tests.") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let db = try Database(url: root.appendingPathComponent("transforms.sqlite"))
        let local = Workspace(database: db)
        let other = try Database(url: db.url)
        var earlier = Preferences()
        earlier.order.removeAll { $0 == .transforms }
        try db.save(earlier)
        local.reload()
        try expect(local.prefs.order.filter { $0 == .transforms }.count == 1,
                   "Transforms joins earlier dashboard preferences exactly once")
        let session = local.transformSession
        let board = NSPasteboard.withUniqueName()
        defer { board.releaseGlobally() }
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13500, y: -13500))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(480))
            return panel
        }
        func field(_ view: NSView) -> NSTextView? {
            if let editor = view as? NSTextView { return editor }
            for child in view.subviews { if let editor = field(child) { return editor } }
            return nil
        }
        func ready() async throws {
            for _ in 0..<120 {
                if !session.working { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            if session.working { throw DaymarkError("Transform request did not settle.") }
            if let issue = session.error { throw DaymarkError(issue) }
        }
        do {
            let empty = try await host(TransformWidget().frame(width: 234, height: 200))
            defer { empty.orderOut(nil) }
            try await click(empty, x: 63, y: 44)
            try expect(local.location == Location(page: .transforms, section: .transformPaste),
                       "The empty transform widget starts a paste")
            local.go(.dashboard)
            try await click(empty, x: 179, y: 44)
            try expect(local.location == Location(page: .transforms, section: .transformSample),
                       "Try example opens the guided transform")
        }
        try TransformFixture.install(local)
        let rules = local.items(TransformRule.self)
        guard let first = rules.first, rules.count == 4 else { throw DaymarkError("Missing sample rules.") }
        for width: CGFloat in [234, 300, 530, 950] {
            let widget = try await host(TransformWidget().frame(width: width, height: 200))
            defer { widget.orderOut(nil) }
            local.go(.dashboard)
            try await click(widget, x: 82, y: 172)
            try expect(local.location == Location(page: .transforms, id: first.id),
                       "The \(width) point transform widget selects the first saved rule")
            local.go(.dashboard)
            try await click(widget, x: width > 520 ? width - 88 : 82, y: width > 520 ? 175 : 112)
            try expect(local.selection == rules[1].id, "Each transform row opens its exact saved rule")
        }

        let service = SelectionServices()
        service.prepare = { true }
        service.model = local
        board.setString(TransformFixture.rows, forType: .string)
        var problem: NSString?
        service.captureSelection(board, userData: "transform", error: &problem)
        try expect(problem == nil && session.request?.selection == TransformFixture.rows && session.input == nil,
                   "A dedicated Services pasteboard queues the selected text for review")
        guard let request = session.request else { throw DaymarkError("Missing transform request.") }
        do {
            let panel = try await host(TransformInputSheet(request))
            defer { panel.orderOut(nil) }
            try await key(panel, "\r", code: 36, flags: [])
            try expect(session.input == nil, "Return alone cannot replace a transform session")
            try await click(panel, x: 465, y: 32)
            try expect(session.input?.source.rows.count == 9 && session.input?.source.columns.first == "Ticket",
                       "Accepting Services data preserves the header and all nine records")
            try expect(try other.all(TransformRule.self) == rules && other.all(TableSource.self).isEmpty,
                       "An input session leaves existing rules and table records alone")
        }

        guard let source = session.input?.source else { throw DaymarkError("Missing input rows.") }
        session.example = "Hana / 007"
        do {
            let panel = try await host(TransformExample(session: session, source: source, compose: {}).frame(width: 920))
            defer { panel.orderOut(nil) }
            try await key(panel, "\r", code: 36, flags: .command)
            try await ready()
            try expect(session.question?.question?.record == 3 && session.pattern == nil,
                       "Command Return requests the distinguishing record without choosing a rule")
        }
        guard let search = session.question else { throw DaymarkError("Expected ambiguity in the selected record.") }
        do {
            let panel = try await host(TransformChoices(session: session, source: source, search: search).frame(width: 920))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 132, y: 73)
            try await ready()
            try expect(session.pattern == TransformFixture.pattern && session.report?.rows[1].value == "민서 / 028",
                       "Choosing Pickup keeps the Korean label and the leading zero")
            try expect(session.report?.duplicates == 2 && session.report?.warnings == 2,
                       "Repeated labels are distinct from missing values and spreadsheet review")
        }
        guard let pattern = session.pattern, let report = session.report else { throw DaymarkError("Missing resolved rule.") }
        do {
            let panel = try await host(TransformResults(session: session, source: source, result: report, pattern: pattern,
                                                        width: 920, testingPasteboard: board).frame(width: 920))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 850, y: panel.frame.height - 33)
            try expect(board.string(forType: .string) == TransformFixture.rows,
                       "A flagged result cannot overwrite the private pasteboard")
        }
        do {
            let missing = report.rows[4]
            let sheet = try await host(TransformCorrection(session: session, source: source, item: missing, pattern: pattern))
            defer { sheet.orderOut(nil) }
            guard let content = sheet.contentView, let editor = field(content) else { throw DaymarkError("Missing value editor.") }
            editor.insertText("Ren / 066", replacementRange: NSRange(location: 0, length: 0))
            try await Task.sleep(for: .milliseconds(190))
            try await key(sheet, "\r", code: 36, flags: .command)
            try await ready()
            try expect(session.report?.rows[4].value == "Ren / 066" && session.report?.warnings == 1 &&
                       session.input?.source.rows[4][2] == "" && session.pattern == pattern,
                       "Correction edits one result and preserves the source and rule")
        }
        session.correct(10, value: "Seven / 101")
        try await ready()
        guard let corrected = session.report, corrected.warnings == 0 else { throw DaymarkError("Expected both warnings fixed.") }
        do {
            let panel = try await host(TransformResults(session: session, source: source, result: corrected, pattern: pattern,
                                                        width: 520, testingPasteboard: board).frame(width: 520))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 456, y: panel.frame.height - 33)
            let copy = board.string(forType: .string)
            try expect(copy == String(decoding: try corrected.encode(.clipboard), as: UTF8.self),
                       "A compact Copy column uses a private pasteboard and includes every corrected label")
        }
        do {
            let taskInput = TransformTaskRequest(rows: report.rows, total: report.rows.count)
            let sheet = try await host(TransformTasks(request: taskInput))
            defer { sheet.orderOut(nil) }
            try expect(taskInput.safe.count == 7 && taskInput.titles(page: 0, prefix: "Print")[2] == "Print Hana / 007",
                       "Tasks omit flagged results and support a literal action prefix")
            try await key(sheet, "\r", code: 36, flags: .command)
            try await Task.sleep(for: .milliseconds(250))
            try await key(sheet, "\r", code: 36, flags: [])
            try expect(try other.all(WorkItem.self).isEmpty, "Preview and Return leave task creation pending")
            try await click(sheet, x: 463, y: 34)
            try await Task.sleep(for: .milliseconds(250))
            let created = try other.all(WorkItem.self)
            try expect(created.count == 6 && created.first?.title == "Hana / 007" && created.allSatisfy { $0.day == nil },
                       "One click creates only the reviewed, distinct literal titles")
            local.undoNotice()
            try expect(try other.all(WorkItem.self).isEmpty, "Undo removes the selected group of result tasks")
        }
        let csv = root.appendingPathComponent("labels.csv")
        try TransformExchange.save(corrected, format: .csv, to: csv, database: db.url)
        let restored = try TableSource(data: Data(contentsOf: csv))
        try expect(restored.rows[4].first == "Ren / 066" && restored.rows.count == 9,
                   "Export reads back as one column with all reviewed records")
        session.back()
        try expect(session.question?.question?.record == 3, "Back returns to the exact ambiguity")
        session.answer(search.question!.choices[0])
        try await ready()
        try expect(session.report?.rows[1].value == "민서 / 014" && session.report?.corrections == 2,
                   "A new pattern recomputes untouched rows and preserves exceptions")
        try await checkTransformRules(local: local, other: other, service: service, board: board, host: { view in try await host(view) })
    }

    private func checkTransformRules(local: Workspace, other: Database, service: SelectionServices, board: NSPasteboard,
                                     host: (AnyView) async throws -> SnapshotWindow) async throws {
        let session = local.transformSession
        guard let first = local.items(TransformRule.self).first else { throw DaymarkError("No saved rules available.") }
        do {
            let panel = try await host(AnyView(TransformSharing(rule: first)))
            defer { panel.orderOut(nil) }
            try await key(panel, "\r", code: 36, flags: [])
            try expect(try other.get(TransformRule.self, id: first.id)?.shared == false, "Return cannot grant tool access")
            try await click(panel, x: 370, y: 31)
            try expect(try other.get(TransformRule.self, id: first.id)?.shared == true, "Explicit access applies to just this transform")
            local.undoNotice()
            try expect(try other.get(TransformRule.self, id: first.id)?.shared == false, "Undo revokes access")
        }
        do {
            let before = session.input?.source.id
            let renamed = TransformFixture.rows.replacingOccurrences(of: "Pickup", with: "Locker")
            let pending = TransformRequest(rule: first, selection: renamed)
            let panel = try await host(AnyView(TransformInputSheet(pending)))
            defer { panel.orderOut(nil) }
            try await key(panel, "\r", code: 36, flags: .command)
            try expect(session.input?.source.id == before,
                       "A missing heading must be mapped before another table can replace this one")
        }
        do {
            let before = session.input?.source.id
            let removed = try TableService(database: local.db).store(
                TableSource(data: Data(TransformFixture.rows.utf8)), name: "Temporary source")
            local.reload()
            let pending = TransformRequest(table: removed, revision: removed.current)
            let panel = try await host(AnyView(TransformInputSheet(pending)))
            defer { panel.orderOut(nil) }
            try TableService(database: other).delete(removed)
            try await key(panel, "\r", code: 36, flags: .command)
            try expect(session.input?.source.id == before, "A table deleted after preview cannot replace the active session")
        }
        let table = try TableSource(data: Data(TransformFixture.rows.utf8))
        let book = try TableService(database: local.db).store(table, name: "Workshop source")
        local.reload()
        do {
            let request = TransformRequest(rule: first, table: book, revision: book.current)
            let panel = try await host(AnyView(TransformInputSheet(request)))
            defer { panel.orderOut(nil) }
            try await click(panel, x: 462, y: 30)
            try expect(session.input?.tableID == book.id && session.input?.source.id == book.current.id && session.pattern == first.pattern,
                       "A Table Lab import uses its reviewed revision and selected rule")
        }
        local.prefs.disabled.insert(.tables)
        try expect(session.input == nil && session.report == nil, "Disabling Table Lab clears its working input")
        session.sample()
        local.prefs.disabled.insert(.transforms)
        try await Task.sleep(for: .milliseconds(125))
        var failure: NSString?
        service.captureSelection(board, userData: "transform", error: &failure)
        try expect(failure != nil && session.request == nil && session.input == nil && session.pattern == nil,
                   "Disabling Transforms cancels a pending inference and blocks Services")
        let reopened = Workspace(database: other)
        try expect(reopened.items(TransformRule.self).count == 4 && reopened.transformSession.input == nil,
                   "Saved rules persist while temporary source rows stay out of the database")
    }
}
#endif
