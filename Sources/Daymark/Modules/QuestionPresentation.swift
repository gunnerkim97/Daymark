import SwiftUI
import DaymarkCore

enum QuestionShelf: String, CaseIterable {
    case waiting = "Waiting", outbox = "Replies", history = "History", choices = "Choices"
}

extension WorkerQuestion.State {
    var shelf: QuestionShelf {
        switch self {
        case .waiting: return .waiting
        case .answered, .declined: return .outbox
        case .collected, .closed: return .history
        }
    }
    var label: String {
        switch self {
        case .waiting: return "Waiting"
        case .answered: return "Replied"
        case .declined: return "Declined"
        case .collected: return "Collected"
        case .closed: return "Closed"
        }
    }
    var color: Color {
        switch self {
        case .waiting: return .amber
        case .answered: return .brand
        case .declined, .closed: return .mutedInk
        case .collected: return .good
        }
    }
}

extension Workspace {
    var questionIndex: QuestionIndex {
        guard enabled(.questions), enabled(.agents), let token = stamp(WorkerQuestion.self),
              !items(WorkerQuestion.self).isEmpty, let runs = stamp(AgentRun.self) else {
            questionCache = nil
            return QuestionIndex(posts: [], runs: [])
        }
        if let cached = questionCache, cached.posts == token, cached.runs == runs { return cached.value }
        let result = QuestionIndex(posts: items(WorkerQuestion.self), runs: items(AgentRun.self))
        questionCache = (token, runs, result)
        return result
    }
    func choiceProject(_ choice: WorkerChoice) -> String {
        guard let id = choice.projectID else { return "All projects" }
        guard enabled(.projects) else { return "Project choice" }
        return item(Project.self, id: id)?.name ?? "Missing project"
    }
    func sendReplies(_ review: QuestionReview) throws {
        guard enabled(.questions), enabled(.agents) else { throw DaymarkError("Enable Questions and Agents first.") }
        let receipt = try QuestionService(database: db).send(review)
        reload()
        toast(receipt.count == 1 ? "Reply ready for collection" : "\(receipt.count) replies ready for collection") { [weak self] in
            self?.write { try QuestionService(database: $0).withdraw(receipt) }
        }
    }
}

struct QuestionWorkers: View {
    let posts: [WorkerQuestion]
    let small: Bool
    private let colors: [Color] = [.tide, .iris, .brand, .coral]

    var body: some View {
        HStack(spacing: small ? -4 : -5) {
            ForEach(Array(posts.prefix(3).enumerated()), id: \.element.id) { index, post in
                let tone = colors[index]
                Text(String(post.agent.prefix(1)).uppercased())
                    .font(.system(size: small ? 10.5 : 12, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.65)
                    .foregroundStyle(tone)
                    .frame(width: small ? 22 : 28, height: small ? 22 : 28)
                    .background(tone.opacity(0.17), in: Circle()).background(.paper, in: Circle())
                    .overlay(Circle().strokeBorder(.paper, lineWidth: 1.5))
                    .accessibilityLabel(post.agent)
            }
            if posts.count > 3 {
                Text("+\(posts.count - 3)").font(.caption.weight(.medium)).foregroundStyle(.mutedInk)
                    .padding(.leading, 8)
            }
        }.fixedSize().accessibilityElement(children: .combine)
    }
}
