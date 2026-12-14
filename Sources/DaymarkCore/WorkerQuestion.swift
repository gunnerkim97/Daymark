import Foundation

/// A reusable choice is authored locally. An exact revision is the only
/// authority for grouping workers. Titles and labels are never used as keys.
public struct WorkerChoice: Record {
    public static let kind = "workerChoice"
    public let id: UUID
    public let revision: UUID
    public let title: String
    public let context: String
    public let options: [String]
    public let projectID: UUID?

    public init(revising old: Self? = nil, title: String, context: String = "", options: [String], projectID: UUID? = nil) {
        self.id = old?.id ?? UUID()
        self.revision = UUID()
        self.title = title.agentTrimmed
        self.context = context.agentTrimmed
        self.options = options.map(\.agentTrimmed)
        self.projectID = projectID
    }

    public func validate() throws {
        guard title.singleQuestionLine(limit: 120), context.utf8.count <= 4000, context.count <= 500,
              !context.hasQuestionControls else {
            throw DaymarkError("Choose a short title and keep the explanation under 500 characters.")
        }
        let keys = options.map { $0.lowercased().agentLine() }
        guard (2...8).contains(options.count), options.allSatisfy({ $0.singleQuestionLine(limit: 100) }),
              Set(keys).count == options.count else {
            throw DaymarkError("Give this choice two to eight distinct answers, one per line, up to 100 characters each.")
        }
    }
}

private extension String {
    var hasQuestionControls: Bool {
        unicodeScalars.contains { scalar in
            CharacterSet.controlCharacters.contains(scalar) && scalar != "\n" && scalar != "\t" && scalar.value != 0x200D
        }
    }
    func singleQuestionLine(limit: Int) -> Bool {
        !isEmpty && count <= limit && utf8.count <= limit * 12 && agentTrimmed == self
            && !hasQuestionControls && !contains(where: \.isNewline) && !contains("\t")
    }
}

public struct WorkerQuestion: Record {
    public static let kind = "workerQuestion"
    public enum Key: Hashable, Sendable {
        case choice(UUID, UUID)
        case direct(UUID)
    }
    public enum State: String, CaseIterable, Codable, Sendable {
        case waiting, answered, declined, collected, closed
        public var pending: Bool { self == .waiting || self == .answered || self == .declined }
    }

    public struct Reply: Codable, Equatable, Sendable {
        public let batchID: UUID
        public let recipientCount: Int
        /// nil is an explicit decline. There is never a silent default.
        public let text: String?
        public let sent: Date
        public private(set) var collected: Date?

        init(_ value: String?, count: Int, at instant: Date = Date()) {
            text = value?.agentTrimmed
            batchID = UUID()
            recipientCount = count
            sent = instant.questionTime
        }

        func validate(choice: WorkerChoice?) throws {
            guard let text else { return }
            guard !text.isEmpty, text.count <= 1200, text.utf8.count <= 12000, !text.hasQuestionControls else {
                throw DaymarkError("Use a short plain text answer up to 1,200 characters.")
            }
            if let choice, !choice.options.contains(text) { throw DaymarkError("Choose one of the reviewed options.") }
        }
        mutating func receive(at instant: Date) { collected = max(instant.questionTime, sent) }
    }

    public let id: UUID
    public let runID: UUID
    public let sequence: Int
    public let choice: WorkerChoice?
    public let agent: String
    public let title: String
    public let taskID: UUID?
    public let message: String
    public let asked: Date
    public internal(set) var reply: Reply?

    public var key: Key { choice.map { .choice($0.id, $0.revision) } ?? .direct(id) }
    public var heading: String { choice?.title ?? message.agentLine(limit: 110) }

    init(run: AgentRun, message: String, sequence: Int, choice: WorkerChoice?) throws {
        let text = message.agentTrimmed
        guard !text.isEmpty, text.count <= 600, text.utf8.count <= 6000, !text.hasQuestionControls else {
            throw DaymarkError("Ask one plain text question up to 600 characters. Exclude secrets, commands and permissions.")
        }
        self.id = UUID()
        runID = run.id
        self.sequence = sequence
        self.choice = choice
        self.agent = run.agent
        title = run.title
        taskID = run.taskID
        self.message = text
        asked = Date().questionTime
    }

    public func state(for run: AgentRun?) -> State {
        if reply?.collected != nil { return .collected }
        guard let run, run.id == runID, run.sequence == sequence, run.acceptsQuestions == true,
              run.status == .blocked || run.status == .awaitingWorker, run.provider == .external, run.taskID == taskID else { return .closed }
        guard let reply else { return .waiting }
        return reply.text == nil ? .declined : .answered
    }
}

extension Date {
    fileprivate var questionTime: Date { Date(timeIntervalSince1970: floor(timeIntervalSince1970)) }
}

/// A frozen review. Selected rows retain the full worker question, exact
/// run sequence and choice revision. A later joiner is never added by a refresh.
public struct QuestionReview: Equatable, Sendable {
    public let audience: [WorkerQuestion]
    public let reply: WorkerQuestion.Reply

    public init(selected: [WorkerQuestion], answer: String?) throws {
        guard let first = selected.first, selected.count <= 50,
              Set(selected.map(\.runID)).count == selected.count,
              selected.allSatisfy({ $0.key == first.key && $0.choice == first.choice && $0.reply == nil }) else {
            throw DaymarkError("Select up to 50 waiting workers asking about exactly the same choice.")
        }
        let response = WorkerQuestion.Reply(answer, count: selected.count)
        try response.validate(choice: first.choice)
        self.audience = selected
        self.reply = response
    }
}
