import DaymarkCore
import Foundation

extension Command {
    static var proposals: [Command] {
        let packet: [Field] = [
            Field("requestID", "A fresh UUID. Reuse only for an identical retry.", required: true),
            .title,
            Field("author", "Self-reported submitter name, up to 72 characters.", required: true),
            Field("reason", "Explain the intended outcome in up to 700 characters.", required: true),
            Field("changes", "JSON array of 1 to 20 changes. Actions are createProject, createTask, editTask and appendNote. Put prerequisites first. See docs/Proposals.md.", .proposalChanges, required: true)
        ]
        return [
            Command("proposal list", "List proposal headers, decisions and counts, without underlying records.", .read,
                    [Field("state", "Optional decision filter.", options: ChangeProposal.State.allCases.map(\.rawValue))] + Field.paging),
            Command("proposal show", "Read proposal status and row receipts. No private task fields or note bodies.", .read, [.id]),
            Command("proposal preview", "Validate a change set without saving it. Use absolute YYYY-MM-DD dates.", .read, packet),
            Command("proposal submit", "Save a local draft for human review. Does not change work. Only the Mac app can approve.", .proposal, packet)
        ]
    }
}

extension DaymarkAPI {
    func proposal(_ command: String, _ params: Parameters) throws -> Object {
        let service = ProposalService(database: db)
        func header(_ value: ChangeProposal) -> Object {
            var result: Object = ["id": value.id.uuidString, "title": value.title, "author": value.author,
                                  "authorVerified": false, "state": value.state.rawValue,
                                  "createdAt": ISO8601DateFormatter().string(from: value.createdAt),
                                  "changeCount": value.rows.count, "appliedCount": value.applied.count]
            if let decision = value.decidedAt { result["decidedAt"] = ISO8601DateFormatter().string(from: decision) }
            return result
        }

        if command == "proposal list" {
            let values = try db.all(ChangeProposal.self).filter { !params.has("state") || $0.state.rawValue == params.string("state") }
            return params.page(ChangeProposal.sorted(values), transform: header)
        }
        let value: ChangeProposal
        let preview = command == "proposal preview"
        if command == "proposal show" {
            value = try fetch(ChangeProposal.self, params.id())
        } else {
            let draft = try ProposalPacket.parse(params.values)
            value = try preview ? service.preview(draft) : service.submit(draft)
        }
        var result = header(value)
        let saved = try !preview || db.get(ChangeProposal.self, id: value.id) != nil
        let review = try saved ? service.review(value.id) : nil
        if preview { result["preview"] = true }
        result["saved"] = saved
        let conflicts = review?.issues(for: review?.allKeys ?? []) ?? [:]
        result["needsReview"] = value.state == .pending
        result["conflicts"] = conflicts.count
        result["changes"] = value.rows.map { row -> Object in
            var detail: Object = ["key": row.key, "action": row.operation.rawValue, "requires": row.requires]
            if value.state == .pending { detail["conflict"] = conflicts[row.key] != nil }
            else {
                let accepted = value.selected.contains(row.key)
                detail["accepted"] = accepted
                if accepted && value.state == .applied { detail["recordID"] = row.recordID.uuidString }
            }
            return detail
        }
        return result
    }
}
