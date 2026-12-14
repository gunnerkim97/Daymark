# Daymark development contract

SwiftPM, macOS 14+, Swift 5 language mode on Swift 6. No third party runtime. Core in Sources/DaymarkCore, SwiftUI features in Sources/Daymark/Modules, UI imports SwiftUI and DaymarkCore. Use public declarations and public initializers in core. Build your target with swift build --target DaymarkCore. Avoid collisions with other builders using --scratch-path .build/yourname and -j 3.

## Persistence

In DaymarkCore conform value types to Record (Codable, Identifiable with UUID, Equatable, Sendable). Give each a public static let kind = "uniqueName" and public var id = UUID(). Database (thread-safe, synchronous) provides throws functions all(T.self) -> [T], get(T.self, id: UUID) -> T?, save(_ item: T), delete(T.self, id: UUID), transaction { ... } with rollback. JSON ISO8601. Use transactions for read-modify-write. Database.defaultURL and try Database(url:). All data is local. No secrets in records.

## UI

Every module gets a FooPage() and FooWidget() SwiftUI View with @EnvironmentObject var model: Workspace (MainActor). The shell owns the widget title, icon, link, padding, surface, and page title, gutters, scroll. Pages receive the full available height inside the content insets. They MUST provide their own ScrollView if content can overflow. Widgets get 200 pt content height, width from 222 to 500+ points. Page width minimum ~460, height minimum ~430. Default page body should be usable at 780×600. Use ViewThatFits or adaptive stacks. No nested navigation title.

Workspace supplies model.items(T.self) -> [T] (last written first), model.item(T.self, id: UUID) -> T?, model.save(_ item: T) -> Bool, model.remove(_ item: T) -> Bool (both discardable), model.write { db in try db.save(...) } -> Bool, model.db: Database, model.reload(), model.report(_ error: Error), model.toast(_ text: String), model.go(_ module: ModuleID, id: UUID? = nil), model.selection: UUID?, model.enabled(_ module: ModuleID) -> Bool, model.editTask(_ task: WorkItem), model.newTask(_ title: String = "", day: Date? = nil), model.toggle(_ task: WorkItem). model.now: Date updates every minute. For a selection from links use .onChange(of: model.selection, initial: true), nil selection means default page. ModuleID cases dashboard, tasks, planner, focus, review, library, agents, routines, settings. The shell will handle routing to task editing for task links. No global singleton for views.

## Shared UI primitives

Use Color.ink (primary), .mutedInk (secondary), .brand (adaptive blue), .canvas (page), .paper (cards), .line (hairlines), .wash (quiet controls). .font(.system(size: 13)) default and system fonts, semibold 15 for group headings, 12 medium secondary. .panel(padding: CGFloat = 18) modifier gives a rounded surface. ModuleToolbar { ... } generic HStack with spacing 10, 36 minimum row height (no padding). Button("Add …", systemImage: "plus") { ... }.buttonStyle(.borderedProminent) for primary action. IconButton("Accessible label", "symbol.name") { ... } for a 28×28 control. EmptyPanel("Title", symbol: "symbol", message: "Short description") for empty states. Use .buttonStyle(.plain) for custom row buttons. Native sheets should have enough insets, cancel and default keyboard shortcuts, and disable invalid primary actions. Use system .secondary for nonessential captions. Prefer compact, legible to tiny. SF Symbols should work on macOS 14.

## Shared record types

WorkItem(title: String) with id: UUID, title: String, notes: String, projectID: UUID?, tags: [String], day: Date?, minute: Int? (minutes from midnight), duration: Int (minutes), deadline: Date?, priority: Int (0...3), steps: [Step], completedAt: Date?, isDone: Bool (computed), createdAt: Date. Project(name: String) with id, name, tint: String. Note(title: String, body: String = "") with id, title, body, sourceURL: String?, taskID: UUID?, links: [UUID], tags: [String], origin: String, createdAt: Date, updatedAt: Date. Root agent owns these types. Additional module models are owned by module agents. Prefer UUID links. Use navigation to the selected record wherever practical.
