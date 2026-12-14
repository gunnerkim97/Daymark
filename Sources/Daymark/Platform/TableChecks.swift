#if DEBUG
import SwiftUI
import DaymarkCore

extension InteractionChecks {
    func tableChecks() async throws {
        guard model.isPreview, window is SnapshotWindow else { throw DaymarkError("Expected an invisible table fixture.") }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = try Database(url: folder.appendingPathComponent("tables.sqlite"))
        let local = Workspace(database: db)
        let read = try Database(url: db.url)
        let book = try TableFixture.install(local)
        let finding = book.findings[0]
        let source = try TableService(database: db).load(book.original)
        let report = try TableReport(source: source, query: finding.query)
        let mixed = try TableSource(data: Data("""
        Code;Rank;Note;Score;Pages;Rate;Optional
        0001;1;First;7.5;39;12,75;
        0010;21;Second;pending;2;3,5;
        0201;56;Third;9.25;0;1,9;
        """.utf8), separator: .semicolon)
        let preview = TableColumnLayout(mixed, query: nil)
        try expect(preview.numeric == [1, 4, 5], "Import aligns quantities and preserves leading zeros, mixed text and blanks")
        let measure = TableQuery(group: "Rank", statistic: .mean, measure: "Score")
        try expect(TableColumnLayout(mixed, query: measure).numeric == [3, 4],
                   "A selected measure keeps a stable edge for excluded records and leaves group labels leading")
        let filtered = TableQuery(group: "Rank", mark: .comma, filter: .init(column: "Score", condition: .greater, value: "2"))
        try expect(TableColumnLayout(mixed, query: filtered).numeric == [3, 4, 5],
                   "A numeric filter and the selected decimal mark apply to every table page")
        func host<V: View>(_ view: V) async throws -> SnapshotWindow {
            let content = NSHostingView(rootView: view.environmentObject(local).foregroundStyle(.ink).tint(.brand).background(.canvas))
            let panel = SnapshotWindow(contentRect: NSRect(origin: .zero, size: content.fittingSize),
                                       styleMask: [.borderless], backing: .buffered, defer: false)
            panel.isReleasedWhenClosed = false
            panel.alphaValue = 0
            panel.workspace = local
            panel.contentView = content
            panel.setFrameOrigin(NSPoint(x: -13100, y: -13100))
            panel.orderBack(nil)
            try await Task.sleep(for: .milliseconds(510))
            return panel
        }
        func saved() throws -> TableWorkbook {
            guard let item = try read.get(TableWorkbook.self, id: book.id) else { throw DaymarkError("Table missing.") }
            return item
        }
        for width: CGFloat in [234, 300, 530, 950] {
            let card = try await host(TablesWidget().frame(width: width, height: 200))
            defer { card.orderOut(nil) }
            local.go(.dashboard)
            try await click(card, x: 92, y: 186)
            try expect(local.location == Location(page: .tables, id: book.id, section: .tableFinding(finding.id, nil)),
                       "Open the exact frozen question on a \(width) point table card")
            try await click(card, x: 109, y: 113)
            try expect(local.location.section == .tableFinding(finding.id, "The river path"), "Open the second group from the chart")
            card.orderOut(nil)
        }
        var group: String?
        let plot = try await host(TablePlot(report: report, selected: Binding(get: { group }, set: { group = $0 })).frame(width: 578))
        defer { plot.orderOut(nil) }
        try await click(plot, x: 218, y: plot.frame.height - 113)
        try expect(group == "The river path", "The bar selects its own records")
        try await click(plot, x: 218, y: plot.frame.height - 113)
        try expect(group == nil, "The bar clears its own filter")
        plot.orderOut(nil)
        let panel = try await host(TableShareSheet(book: book, finding: finding))
        defer { panel.orderOut(nil) }
        try await key(panel, "\r", code: 36, flags: [])
        try expect(try saved() == book, "Return alone cannot disclose a finding")
        try await click(panel, x: 423, y: 31)
        try expect(try saved().findings.first?.shared == true, "An explicit click shares one finding")
        try expect(try read.all(TableSource.self).count == 2, "Sharing preserves both versions")
        panel.orderOut(nil)
        local.go(.dashboard)
        local.prefs.disabled.insert(.tables)
        local.go(.tables, id: book.id)
        try expect(local.page == .dashboard, "Disabling Table Lab prevents navigation")
        let workspace = Workspace(database: read)
        workspace.reload()
        try expect(workspace.item(TableWorkbook.self, id: book.id)?.findings.first?.sourceID == book.original.id,
                   "Table Lab retains the earlier cited version after relaunch")
    }
}
#endif
