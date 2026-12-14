import Foundation
import CoreGraphics

public struct ProofService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    public func image(for version: VisualProof.Version) throws -> CGImage {
        guard let image = try database.get(ProofImage.self, id: version.id) else {
            throw DaymarkError("The image is missing. Check the saved backup.")
        }
        return try image.decode(against: version)
    }

    /// Adds one immutable revision or changes issue metadata. Only undo may
    /// remove the last appended revision. Deleting a proof removes its copies.
    public func replace(_ before: VisualProof?, with after: VisualProof?, image: ProofImage? = nil) throws {
        guard let id = before?.id ?? after?.id, before == nil || after == nil || after?.id == before?.id else {
            throw DaymarkError("Choose a single proof.")
        }
        try after?.validate()
        let old = before?.versions ?? []
        let new = after?.versions ?? []
        let adding = new.count == old.count + 1 && new.dropLast().elementsEqual(old)
        let reverting = old.count == new.count + 1 && old.dropLast().elementsEqual(new)
        guard old == new || adding || reverting || after == nil else {
            throw DaymarkError("Change only one revision at a time.")
        }
        if adding {
            guard let image, let revision = new.last else { throw DaymarkError("Choose a matching image.") }
            _ = try image.decode(against: revision)
        } else if image != nil { throw DaymarkError("Add only one new image.") }
        try database.transaction {
            guard try database.get(VisualProof.self, id: id) == before else {
                throw DaymarkError("Another window or tool changed this proof. Review it again.")
            }
            if let image {
                guard try database.get(ProofImage.self, id: image.id) == nil else {
                    throw DaymarkError("This revision already belongs to a proof.")
                }
                try database.save(image)
            }
            for version in old.dropFirst(new.count) {
                try database.delete(ProofImage.self, id: version.id)
            }
            if let after {
                for issue in after.issues {
                    if let task = issue.taskID, before?.issues.first(where: { $0.id == issue.id })?.taskID != task {
                        guard try database.get(WorkItem.self, id: task) != nil else {
                            throw DaymarkError("Choose an existing task.")
                        }
                    }
                }
                try database.save(after)
            } else { try database.delete(VisualProof.self, id: id) }
        }
    }
}

public extension ProofService {
    struct TaskReceipt: Sendable {
        let before: VisualProof
        let after: VisualProof
        public let task: WorkItem
    }
    func createTask(for issue: UUID, on proof: VisualProof, title: String) throws -> TaskReceipt {
        guard let pin = proof.issues.first(where: { $0.id == issue }), pin.taskID == nil else {
            throw DaymarkError("This issue has changed. Check its linked task.")
        }
        var task = WorkItem(title: title.trimmingCharacters(in: .whitespacesAndNewlines))
        task.notes = pin.expected
        task.createdAt = Date(timeIntervalSince1970: floor(task.createdAt.timeIntervalSince1970))
        let after = try proof.linking(issue, to: task.id)
        return try database.transaction {
            try database.storeTask(task)
            try replace(proof, with: after)
            return TaskReceipt(before: proof, after: after, task: task)
        }
    }

    func undo(_ receipt: TaskReceipt) throws {
        try database.transaction {
            guard try database.get(WorkItem.self, id: receipt.task.id) == receipt.task else {
                throw DaymarkError("The linked task changed. Your work was kept.")
            }
            try replace(receipt.after, with: receipt.before)
            try Triage(database: database).ensureUnlinked([receipt.task.id])
            try database.delete(WorkItem.self, id: receipt.task.id)
        }
    }
}
