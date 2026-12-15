import SwiftUI
import DaymarkCore

struct MemoryAnswerFocus: View {
    let question: String

    var body: some View {
        if !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let focus = MemoryAnswer.Focus(question: question)
            TagFlow {
                Text("Look for").font(.callout).foregroundStyle(.mutedInk)
                ForEach(focus.targets, id: \.self) { target in
                    InfoTag(target, symbol: "scope", color: .memoryInk, dense: true)
                }
                ForEach(focus.anchors, id: \.self) { anchor in
                    InfoTag(anchor, color: .mutedInk, dense: true)
                }
            }
            .accessibilityElement(children: .combine)
            .help("Suggestions from the question. Edit the wording to change them.")
        }
    }
}

private extension MemoryAnswer.Status {
    var explanation: String {
        switch self {
        case .verified: "The reviewer found direct support in the selected text. Check the originals before relying on it."
        case .inferred: "At least one point depends on a deduction. Compare it with the quoted words."
        case .incomplete: "Some details remain open or were discarded. Check the supported points below and try another passage."
        case .disputed: "The evidence conflicts. Open the original claims and compare their dates and context."
        case .unknown: "No supported answer found. Check the passages for a missed detail, or try a different search."
        }
    }
}

struct MemoryAnswerBadge: View {
    let status: MemoryAnswer.Status

    var body: some View {
        switch status {
        case .verified: InfoTag("Direct support", symbol: "checkmark.circle", color: .good)
        case .inferred: InfoTag("Inferred", symbol: "arrow.triangle.branch", color: .iris)
        case .incomplete: InfoTag("Incomplete", symbol: "circle.lefthalf.filled", color: .amber)
        case .disputed: InfoTag("Disputed", symbol: "exclamationmark.triangle", color: .coral)
        case .unknown: InfoTag("Unknown", symbol: "questionmark.circle", color: .amber)
        }
    }
}

struct MemoryAnswerDraft: View {
    let question: String
    let draft: MemoryAnswer.Reply
    let inspect: (MemoryFact) -> Void

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                Text(verbatim: question).font(.headline).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    Label("A draft needs an evidence check", systemImage: "text.magnifyingglass")
                        .font(.headline).foregroundStyle(.amber)
                    Text("The quotes match the passages. A reviewer must still check whether they answer your question. You can choose the same connection or a different one.")
                    Text("A second request sends the draft, question and passages to the reviewer. Each check needs your approval and may cost extra.")
                        .foregroundStyle(.mutedInk)
                }.font(.callout).fixedSize(horizontal: false, vertical: true).lineSpacing(1).panel(padding: 14)
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(draft.points) { point in
                            MemoryAnswerPoint(point: point, checked: false, inspect: inspect)
                        }
                    }.padding(.top, 8)
                } label: {
                    HStack {
                        Text("Preview unchecked draft").fixedSize()
                        Spacer(minLength: 8)
                        Text(verbatim: draft.run.agent).lineLimit(1).help(draft.run.agent)
                            .font(.callout).foregroundStyle(.mutedInk)
                    }
                }
                MemoryAnswerNotes(reply: draft)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
        }
    }
}

struct MemoryAnswerResults: View {
    let question: String
    let reply: MemoryAnswer.Reply
    let sources: [MemoryAnswer.Source]
    let inspect: (MemoryFact) -> Void

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                Text(verbatim: question).font(.headline).fixedSize(horizontal: false, vertical: true)
                Label(reply.status.explanation, systemImage: "text.quote")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                if reply.status == .disputed {
                    Text("Compare selected passages").font(.headline)
                    passages
                    if reply.reviewed && !reply.points.isEmpty {
                        DisclosureGroup("Inspect disputed claims") { points }
                    }
                } else {
                    points
                    if reply.status == .unknown || reply.status == .incomplete {
                        DisclosureGroup("Inspect selected passages") { passages }
                    }
                }
                MemoryAnswerNotes(reply: reply)
                HStack {
                    Label("Closing clears this answer", systemImage: "lock").fixedSize()
                    Spacer(minLength: 8)
                    if reply.reviewed {
                        Text("Checked by \(reply.run.agent)").lineLimit(1).help(reply.run.agent)
                    }
                }.font(.callout).foregroundStyle(.mutedInk)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    @ViewBuilder private var points: some View {
        if reply.reviewed {
            ForEach(reply.points) { point in
                MemoryAnswerPoint(point: point, checked: true, inspect: inspect)
            }
        }
    }

    private var passages: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(sources) { source in
                MemoryAnswerEvidence(source: source, text: source.excerpt, inspect: inspect)
                    .panel(padding: 12)
            }
        }
    }
}

private struct MemoryAnswerNotes: View {
    let reply: MemoryAnswer.Reply

    var body: some View {
        if !reply.reasons.isEmpty {
            TagFlow {
                ForEach(reply.reasons.indices, id: \.self) { i in
                    InfoTag(reply.reasons[i], color: .mutedInk, dense: true)
                }
            }
        }
        if reply.discarded > 0 {
            Label(reply.discarded == 1 ? "Skipped one duplicate or unsupported point." :
                    "Skipped \(reply.discarded) duplicate or unsupported points.", systemImage: "exclamationmark.triangle")
                .font(.callout).foregroundStyle(.amber)
        }
    }
}

private struct MemoryAnswerPoint: View {
    let point: MemoryAnswer.Point
    let checked: Bool
    let inspect: (MemoryFact) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if checked {
                MemoryAnswerBadge(status: point.status)
            } else {
                InfoTag("Unchecked draft", symbol: "exclamationmark.triangle", color: .amber)
            }
            Text(verbatim: point.text).font(.system(size: 15, weight: .medium))
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            ForEach(point.citations) { citation in
                Divider()
                MemoryAnswerEvidence(source: citation.source, text: citation.quote, inspect: inspect)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }
}

private struct MemoryAnswerEvidence: View {
    let source: MemoryAnswer.Source
    let text: String
    let inspect: (MemoryFact) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { inspect(source.fact) } label: {
                HStack(spacing: 9) {
                    Text("\(source.id)").font(.callout.bold()).monospacedDigit()
                        .foregroundStyle(.memoryInk).frame(width: 18, alignment: .trailing)
                    Text(verbatim: source.proof.title).font(.callout.weight(.medium)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).help(source.proof.title)
                    Text(verbatim: source.proof.location).font(.caption).monospacedDigit()
                        .frame(width: 116, alignment: .trailing).multilineTextAlignment(.trailing)
                    Image(systemName: "arrow.up.right")
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).foregroundStyle(.brand).help("Inspect the cited claim")
            Text(verbatim: text).textSelection(.enabled).font(.callout).lineSpacing(1)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 10)
                .overlay(alignment: .leading) { Capsule().fill(Color.memoryInk.opacity(0.5)).frame(width: 2) }
            MemoryAnswerTrust(source: source)
        }
    }
}
