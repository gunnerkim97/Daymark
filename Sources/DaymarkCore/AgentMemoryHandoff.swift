import Foundation

/// A person selects and edits one outcome at a time. Approved source
/// passages are shown only inside this review and are never sent to a model.
public struct AgentHandoffReview: Sendable, Equatable {
    public struct Passage: Sendable, Equatable, Identifiable {
        public var id: String { evidence.id }
        public let evidence: MemoryEvidence
        public let subject: String
        public let predicate: String
        public let object: String
        public let category: MemoryClass
        public let negated: Bool
    }
    public let runID: UUID
    public let projectID: UUID?
    public let projectName: String?
    public let failed: Bool
    public let passages: [Passage]
    let revision: String
    let scope: String
}

public struct AgentMemoryActions: Sendable, Equatable {
    public let inspect: Bool
    public let propose: Bool
}

extension AgentService {
    private func canPropose(_ run: AgentRun, in scope: MemoryScope) -> Bool {
        scope.agentsEnabled && scope.policy.offerConsolidation && scope.providers.contains(.statements) &&
            (run.status == .completed || run.status == .failed) && run.maskedDraft != true &&
            run.diaryAssist != true && run.memoryExtraction != true && run.comparison == nil &&
            run.teamBatchID == nil && run.provider != .external
    }

    /// Determine the visible actions without extracting any passages.
    public func memoryActions(for run: AgentRun) -> AgentMemoryActions? {
        guard run.status.isTerminal, let scope = try? MemoryScope(database, access: .desktop),
              scope.agentsEnabled else { return nil }
        let inspect = run.memoryReceiptID != nil
        var propose = canPropose(run, in: scope)
        if propose, let id = run.taskID {
            guard scope.providers.contains(.tasks), let item = try? database.get(WorkItem.self, id: id),
                  !scope.policy.exclusions.contains(.init(item)), MemoryScreen.allowed(item.tags) else {
                return inspect ? AgentMemoryActions(inspect: true, propose: false) : nil
            }
            if let project = item.projectID {
                propose = scope.providers.contains(.projects) &&
                    !scope.policy.exclusions.contains(.init(kind: Project.kind, id: project))
            }
        }
        guard inspect || propose else { return nil }
        return AgentMemoryActions(inspect: inspect, propose: propose)
    }

    public func handoffReview(_ id: UUID) throws -> AgentHandoffReview? {
        try database.memoryRead {
            guard let scope = try? MemoryScope(database, access: .desktop),
                  let row = try database.memoryRow(.init(kind: AgentRun.kind, id: id)) else { return nil }
            let run = try row.decode(AgentRun.self)
            guard canPropose(run, in: scope) else { return nil }
            var reader = MemorySourceReader(workspace: database, scope: scope)
            var project: Project?
            if let taskID = run.taskID {
                guard let task = try database.memoryRow(.init(kind: WorkItem.kind, id: taskID)),
                      let projection = try reader.project(task),
                      projection.project == (try task.decode(WorkItem.self)).projectID else { return nil }
                if let projectID = projection.project {
                    project = try database.get(Project.self, id: projectID)
                }
            }
            // No raw text is offered until this exact terminal run revision
            // has been selected as a source. A manual outcome remains possible.
            var passages = [AgentHandoffReview.Passage]()
            if let result = try reader.project(row), result.project == project?.id {
                var seen = Set<String>()
                let candidates = result.observations.filter {
                    $0.evidence.location.hasPrefix("output line ") || $0.evidence.location.hasPrefix("summary line ")
                }
                // Prefer an editable parsed relationship when the same line
                // is also represented by a literal passage. Skip speculation.
                let parsed = candidates.filter { $0.evidence.method == .pattern && $0.evidence.trust != .speculative }
                let literal = candidates.filter { $0.predicate.rawValue == "records" }
                for item in parsed + literal where seen.insert(item.evidence.quote).inserted {
                    let proposal = item.evidence.method == .pattern
                    let text = MemoryKey.clean(item.evidence.quote)
                    passages.append(.init(evidence: item.evidence, subject: proposal ? item.subject.name : "Session",
                                          predicate: proposal ? item.predicate.label : "reported",
                                          object: proposal ? item.object.name : String(text.prefix(400)),
                                          category: item.category, negated: item.negated))
                    if passages.count == 48 { break }
                }
            }
            return AgentHandoffReview(runID: run.id, projectID: project?.id, projectName: project?.name,
                                      failed: run.status == .failed, passages: passages,
                                      revision: MemoryKey.digest(row.data), scope: scope.fingerprint)
        }
    }

    @discardableResult
    public func proposeHandoff(_ review: AgentHandoffReview, subject: String, predicate: String, object: String,
                               category: MemoryClass, details: String = "", negated: Bool = false,
                               passageID: String? = nil) throws -> MemoryEntry {
        try database.transaction {
            guard let current = try handoffReview(review.runID), current == review else {
                throw DaymarkError("The run or its Memory access changed. Reopen this handoff.")
            }
            var citation: MemoryEvidence?
            if let passageID {
                guard let selected = current.passages.first(where: { $0.id == passageID }) else {
                    throw DaymarkError("Choose an approved passage from this run.")
                }
                citation = selected.evidence
            }
            let entry = try MemoryEntry(subject: subject, predicate: predicate, object: object,
                                        category: category, details: details, projectID: current.projectID,
                                        negated: negated, method: .model, runID: current.runID, citation: citation)
            // Narrow by the saved run reference before decoding. Avoid
            // loading an entire workspace of statements to check one draft.
            try database.memoryQuery("SELECT json FROM records WHERE kind=? AND instr(json,?)>0",
                                     [MemoryEntry.kind, current.runID.uuidString]) { row in
                let old = try Database.decoder().decode(MemoryEntry.self, from: memoryData(row))
                if old.runID == entry.runID, old.category == entry.category, old.projectID == entry.projectID,
                   old.subject == entry.subject, old.predicate == entry.predicate,
                   old.object == entry.object, old.negated == entry.negated {
                    throw DaymarkError("This outcome is already in Memory. Review it there.")
                }
            }
            try MemoryService(database: database).add(entry)
            return entry
        }
    }
}
