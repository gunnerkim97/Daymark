import SwiftUI
import DaymarkCore

extension MemoryAtlasRequest.Review {
    var atlasName: String {
        switch self {
        case .all: "All review states"
        case .confirmed: "Confirmed"
        case .statements: "Source statements"
        case .unverified: "Needs review"
        }
    }
}

extension MemoryClass {
    var atlasName: String {
        switch self {
        case .semantic: "Fact"
        case .episodic: "Event"
        case .procedural: "Process"
        case .preference: "Preference"
        case .decision: "Decision"
        case .negative: "Past issue"
        case .prospective: "Intention"
        }
    }
    var atlasSymbol: String {
        switch self {
        case .semantic: "book"
        case .episodic: "calendar"
        case .procedural: "list.number"
        case .preference: "slider.horizontal.3"
        case .decision: "checkmark.seal"
        case .negative: "exclamationmark.triangle"
        case .prospective: "flag"
        }
    }
}

extension MemoryTrust {
    var atlasColor: Color {
        switch self {
        case .confirmed: .good
        case .statement: .tide
        case .inference: .amber
        case .proposal: .iris
        case .speculative: .amber
        case .rejected: .coral
        }
    }
    var atlasSymbol: String {
        switch self {
        case .confirmed: "checkmark.circle.fill"
        case .statement: "quote.bubble"
        case .inference: "questionmark.circle"
        case .proposal: "square.and.pencil"
        case .speculative: "circle.dotted"
        case .rejected: "xmark.circle"
        }
    }
}

extension MemoryEntity.Kind {
    var atlasSymbol: String {
        switch self {
        case .task: "checklist"
        case .project: "folder"
        case .note: "book"
        case .question: "questionmark.bubble"
        case .session: "bubble.left.and.bubble.right"
        case .routine: "arrow.triangle.2.circlepath"
        case .event: "calendar"
        case .document: "doc.text"
        case .person: "person"
        case .goal: "target"
        case .concept: "lightbulb"
        case .process: "list.number"
        case .topic: "tag"
        case .value: "text.alignleft"
        case .group: "person.2"
        case .place: "mappin.and.ellipse"
        case .tool: "wrench.and.screwdriver"
        case .choice: "checkmark.seal"
        }
    }
    var atlasColor: Color {
        switch self {
        case .project, .task, .question, .goal: .brand
        case .note, .document, .value: .tide
        case .person, .group, .place: .coral
        case .tool, .process, .routine: .good
        case .choice, .event, .topic: .amber
        case .concept, .session: .iris
        }
    }
}

extension MemoryFact {
    var atlasStatement: String {
        guard negated else { return statement }
        return "Negated claim “\(subject.name) \(predicate.label) \(object.name)”"
    }
    var atlasState: String? {
        let now = Date()
        if trust == .rejected { return nil }
        if let first = validFrom, first > now { return "Upcoming" }
        if supersededBy != nil { return "Replaced" }
        if let end = validUntil, end <= now { return "Ended" }
        return nil
    }
}

struct AtlasScore: View {
    let score: Double
    var body: some View {
        Text(score, format: .number.precision(.fractionLength(3)))
            .monospacedDigit().foregroundStyle(.iris)
            .accessibilityLabel("Cosine similarity \(score.formatted(.number.precision(.fractionLength(3))))")
            .help("Best cosine across indexed fields. This is a similarity score.")
    }
}

struct AtlasPager: View {
    let count: Int
    let size: Int
    let start: Int
    let items: String
    let move: (Int) -> Void
    var body: some View {
        if count > size {
            HStack(spacing: 3) {
                IconButton("Previous \(items)", "chevron.left") { move(max(0, start - size)) }
                    .disabled(start == 0)
                Text("\(start + 1)–\(min(count, start + size)) of \(count)")
                    .font(.system(size: 12, weight: .medium)).monospacedDigit()
                    .frame(minWidth: 82).fixedSize()
                IconButton("Next \(items)", "chevron.right") { move(min(count - 1, start + size)) }
                    .disabled(start + size >= count)
            }.foregroundStyle(.mutedInk)
        } else {
            Text("\(count)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(.mutedInk)
                .accessibilityLabel("\(count) \(items)")
        }
    }
}
