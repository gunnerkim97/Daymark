import Foundation

private struct QuestionPreferences: Record {
    static let kind = "preferences"
    let id: UUID
    let disabled: Set<String>
}

/// Durable local mailbox for consenting external clients. Reporting a new
/// sequence withdraws any previous request from that run. Reading never
/// resumes a process or runs a model.
public struct QuestionService: Sendable {
    public let database: Database
    public init(database: Database) { self.database = database }

    private func requireEnabled() throws {
        let disabled = try database.all(QuestionPreferences.self, limit: 1).first?.disabled ?? []
        guard !disabled.contains("questions"), !disabled.contains("agents") else {
            throw DaymarkError("Enable Questions and Agents on the desktop to exchange questions.")
        }
    }

    public func index() throws -> QuestionIndex {
        try database.transaction {
            try requireEnabled()
            let posts = try database.all(WorkerQuestion.self)
            let runs = try Set(posts.map(\.runID)).compactMap { try database.get(AgentRun.self, id: $0) }
            return QuestionIndex(posts: posts, runs: runs)
        }
    }

    public func choices(project: UUID? = nil) throws -> [WorkerChoice] {
        try requireEnabled()
        return try database.all(WorkerChoice.self).filter { project == nil || $0.projectID == nil || $0.projectID == project }
    }

    public func replace(_ old: WorkerChoice?, with choice: WorkerChoice?) throws {
        try database.transaction {
            try requireEnabled()
            guard let id = old?.id ?? choice?.id, old == nil || choice == nil || old?.id == choice?.id,
                  try database.get(WorkerChoice.self, id: id) == old else {
                throw DaymarkError("That choice changed. Reopen it and try again.")
            }
            if let choice {
                try choice.validate()
                if let project = choice.projectID {
                    guard let value = try database.get(Project.self, id: project), !value.archived else {
                        throw DaymarkError("Select an active project for this choice.")
                    }
                }
            }
            if old != nil {
                for post in try database.all(WorkerQuestion.self) where post.choice?.id == id {
                    guard try !state(of: post).pending else {
                        throw DaymarkError("Some workers are still waiting for a reply or have yet to collect it. Make a separate choice for new work.")
                    }
                }
            }
            if let choice { try database.save(choice) }
            else { try database.delete(WorkerChoice.self, id: id) }
        }
    }

    private func state(of post: WorkerQuestion) throws -> WorkerQuestion.State {
        let run = try database.get(AgentRun.self, id: post.runID)
        return post.state(for: run)
    }

    private func requireLink(_ choice: WorkerChoice, taskID: UUID?) throws {
        guard try database.get(WorkerChoice.self, id: choice.id) == choice else {
            throw DaymarkError("The shared choice changed. Obtain the latest revision.")
        }
        if let project = choice.projectID {
            guard let taskID, try database.get(WorkItem.self, id: taskID)?.projectID == project,
                  try database.get(Project.self, id: project)?.archived == false else {
                throw DaymarkError("This choice requires a task in its active project.")
            }
        }
    }

    @discardableResult
    public func ask(runID: UUID, sequence: Int, message: String, choiceID: UUID? = nil, revision: UUID? = nil) throws -> WorkerQuestion {
        try database.transaction {
            try requireEnabled()
            guard let run = try database.get(AgentRun.self, id: runID), run.provider == .external,
                  run.acceptsQuestions == true, !run.status.isTerminal else {
                throw DaymarkError("Use an active external run started with --questions true.")
            }
            guard (1...9_007_199_254_740_991).contains(sequence), sequence >= run.sequence else {
                throw DaymarkError("Use a new, increasing sequence number.")
            }
            if sequence == run.sequence {
                guard let existing = try database.all(WorkerQuestion.self).first(where: { $0.runID == runID && $0.sequence == sequence }),
                      existing.message == message.agentTrimmed, existing.choice?.id == choiceID, existing.choice?.revision == revision else {
                    throw DaymarkError("This sequence is already in use.")
                }
                return existing
            }
            var selected: WorkerChoice?
            if choiceID != nil || revision != nil {
                guard let choiceID, let revision, let choice = try database.get(WorkerChoice.self, id: choiceID),
                      choice.revision == revision else { throw DaymarkError("Supply a current choice ID and its matching revision.") }
                try choice.validate()
                try requireLink(choice, taskID: run.taskID)
                selected = choice
            }
            let post = try WorkerQuestion(run: run, message: message, sequence: sequence, choice: selected)
            let next = try AgentService(database: database).report(id: run.id, status: .blocked,
                                                                  summary: "Waiting for your reply in Questions", sequence: sequence)
            guard next.status == .blocked, next.sequence == sequence else { throw DaymarkError("The worker moved on.") }
            try database.save(post)
            return post
        }
    }

    /// Atomically address only those recipients on the confirmed sheet.
    /// Agent activity never contains the question or the human response.
    @discardableResult
    public func send(_ review: QuestionReview) throws -> [WorkerQuestion] {
        try database.transaction {
            try requireEnabled()
            guard let first = review.audience.first else { throw DaymarkError("Choose a worker.") }
            try review.reply.validate(choice: first.choice)
            let reply = WorkerQuestion.Reply(review.reply.text, count: review.audience.count)
            var changes: [WorkerQuestion] = []
            for var post in review.audience {
                guard try database.get(WorkerQuestion.self, id: post.id) == post,
                      try state(of: post) == .waiting else {
                    throw DaymarkError("A worker changed after review. No replies were saved. Check who is still waiting.")
                }
                if let choice = post.choice, reply.text != nil { try requireLink(choice, taskID: post.taskID) }
                post.reply = reply
                changes.append(post)
            }
            let agents = AgentService(database: database)
            for item in changes {
                try database.save(item)
                try agents.questionStatus(item)
            }
            return changes
        }
    }

    /// Withdrawal is all-or-nothing. A single collected reply freezes the
    /// whole batch and makes an old Undo action harmless.
    public func withdraw(_ batch: [WorkerQuestion]) throws {
        try database.transaction {
            try requireEnabled()
            guard let id = batch.first?.reply?.batchID, batch.first?.reply?.recipientCount == batch.count,
                  Set(batch.map(\.id)).count == batch.count,
                  try Set(database.all(WorkerQuestion.self).filter { $0.reply?.batchID == id }.map(\.id)) == Set(batch.map(\.id)) else {
                throw DaymarkError("Review the whole group before withdrawing replies.")
            }
            for post in batch {
                guard post.reply?.batchID == id, post.reply?.collected == nil,
                      try database.get(WorkerQuestion.self, id: post.id) == post,
                      try state(of: post).pending else {
                    throw DaymarkError("A recipient collected the reply or moved on. The replies were kept.")
                }
            }
            let agents = AgentService(database: database)
            for var post in batch {
                post.reply = nil
                try database.save(post)
                try agents.questionStatus(post)
            }
        }
    }

    public struct Delivery: Equatable, Sendable {
        public let id: UUID
        public let state: WorkerQuestion.State
        public let text: String?
        public let declined: Bool
        public let received: Date?
    }

    /// Status checks disclose no answer. A worker must request delivery
    /// explicitly. Repeats return the first receipt for the same run and ID.
    public func poll(id: UUID, runID: UUID, receive: Bool = false) throws -> Delivery {
        try database.transaction {
            try requireEnabled()
            guard var post = try database.get(WorkerQuestion.self, id: id), post.runID == runID else {
                throw DaymarkError("No question matches both IDs.")
            }
            var status = try state(of: post)
            if receive, status == .answered || status == .declined {
                if let choice = post.choice, status == .answered { try requireLink(choice, taskID: post.taskID) }
                post.reply?.receive(at: Date())
                try database.save(post)
                try AgentService(database: database).questionStatus(post)
                status = .collected
            }
            let delivered = status == .collected && receive
            return Delivery(id: post.id, state: status, text: delivered ? post.reply?.text : nil,
                            declined: delivered && post.reply?.text == nil, received: post.reply?.collected)
        }
    }

    public func remove(_ post: WorkerQuestion) throws {
        try database.transaction {
            try requireEnabled()
            guard try database.get(WorkerQuestion.self, id: post.id) == post, try !state(of: post).pending else {
                throw DaymarkError("Only a collected or closed question can be deleted.")
            }
            try database.delete(WorkerQuestion.self, id: post.id)
        }
    }
}
