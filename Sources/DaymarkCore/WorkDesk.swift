import Foundation

/// Only the desktop authors targets. A local bookmark or address is never
/// accepted in a tool call or a portable import.
public struct WorkDesk: Record {
    public static let kind = "workDesk"
    public enum Tint: String, CaseIterable, Codable, Sendable { case blue, green, violet, amber, coral }
    public let id: UUID
    public var title: String
    public var intent: String
    public var tint: Tint
    public var start: WorkReference?
    public var layout: UUID?
    public var resources: [DeskResource]
    public var discloseSummary: Bool
    public private(set) var lastOpened: Date?

    public init(title: String, intent: String = "", tint: Tint = .blue,
                start: WorkReference? = nil, layout: UUID? = nil, resources: [DeskResource] = []) {
        id = UUID()
        self.title = title
        self.intent = intent
        self.tint = tint
        self.start = start
        self.layout = layout
        self.resources = resources
        discloseSummary = false
    }

    public func count(_ kind: DeskResource.Kind) -> Int { resources.filter { $0.kind == kind }.count }

    public func validate() throws {
        let trimmed = CharacterSet.whitespacesAndNewlines
        guard title == title.trimmingCharacters(in: trimmed), !title.isEmpty, title.count <= 100,
              !title.contains(where: \.isNewline), title.utf8.count <= 1000, intent.count <= 500, intent.utf8.count <= 5000 else {
            throw DaymarkError("Give this desk a short name and up to 500 characters of instructions.")
        }
        guard start != nil || layout != nil || !resources.isEmpty else {
            throw DaymarkError("Choose where to start or add at least one resource.")
        }
        guard resources.count <= 20, Set(resources.map(\.id)).count == resources.count,
              Set(resources.map(\.address)).count == resources.count else {
            throw DaymarkError("Keep up to 20 different resources. Remove any repeated addresses.")
        }
    }
    public func opened(at instant: Date = Date()) -> Self {
        var value = self
        value.lastOpened = Date(timeIntervalSince1970: floor(instant.timeIntervalSince1970))
        return value
    }
}

public struct DeskService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }
    public func replace(_ before: WorkDesk?, with after: WorkDesk?) throws {
        guard let id = before?.id ?? after?.id, before == nil || after == nil || before?.id == after?.id else {
            throw DaymarkError("Choose one desk.")
        }
        try after?.validate()
        try database.transaction {
            guard try database.get(WorkDesk.self, id: id) == before else {
                throw DaymarkError("This desk changed. Review the latest version first.")
            }
            if let after { try database.save(after) }
            else { try database.delete(WorkDesk.self, id: id) }
        }
    }

    /// Revalidate all choices before opening even the first one. The native
    /// launcher checks each again just before handing it to the system.
    public func check(_ desk: WorkDesk, reviewed: [DeskResource.Review], selected: Set<UUID>) throws -> [DeskResource.Review] {
        guard try database.get(WorkDesk.self, id: desk.id) == desk else {
            throw DaymarkError("This desk changed after you reviewed it. Open the desk again.")
        }
        try desk.validate()
        guard desk.resources == reviewed.map(\.entry), selected.isSubset(of: Set(reviewed.map(\.id))) else {
            throw DaymarkError("The resources changed. Check the list again.")
        }
        let choices = reviewed.filter { selected.contains($0.id) }
        for item in choices { _ = try item.checked() }
        return choices
    }
}
