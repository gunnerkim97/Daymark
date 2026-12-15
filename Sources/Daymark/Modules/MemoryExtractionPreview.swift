import SwiftUI
import DaymarkCore

struct MemoryExtractionPreview: View {
    private struct Passage {
        let evidence: MemoryEvidence
        let number: Int
        let text: String
    }
    private struct Preview {
        enum Purpose { case extraction, question, review }
        let profile: AgentProfile
        let destination: String
        let credential: String
        let message: String
        let passages: [Passage]
        let payload: String
        let arguments: String?
        let purpose: Purpose
    }
    private let request: Preview

    init(request original: MemoryExtraction.Request) {
        let sources = original.passages.enumerated().map {
            Passage(evidence: $0.element.evidence, number: $0.offset + 1, text: $0.element.evidence.quote)
        }
        request = Preview(profile: original.profile, destination: original.destination, credential: original.credential,
                          message: original.message, passages: sources, payload: original.payload,
                          arguments: original.arguments, purpose: .extraction)
    }

    init(answer original: MemoryAnswer.Request) {
        let sources = original.sources.map { Passage(evidence: $0.proof, number: $0.id, text: $0.excerpt) }
        request = Preview(profile: original.profile, destination: original.destination, credential: original.credential,
                          message: original.message, passages: sources, payload: original.payload,
                          arguments: original.arguments, purpose: original.isReview ? .review : .question)
    }
    private enum Detail { case message, passages, raw }
    @State private var detail = Detail.message
    private var cli: Bool { request.profile.provider.isCLI }

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(verbatim: request.profile.name)
                            .font(.headline).fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 6)
                        InfoTag(request.profile.provider.label, color: .tide)
                    }
                    Divider()
                    Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 7) {
                        detail("Model", request.profile.modelLabel)
                        detail(cli ? "Client" : "Address", request.destination)
                        detail("Access", request.credential)
                    }.font(.callout)
                }.panel(padding: 14)
                Label {
                    Text(warning).fixedSize(horizontal: false, vertical: true).lineSpacing(1)
                } icon: {
                    Image(systemName: "hand.raised").foregroundStyle(.amber)
                }.font(.callout).foregroundStyle(.mutedInk)
                HStack {
                    Picker("Request view", selection: $detail) {
                        Text("Message").tag(Detail.message)
                        Text("Passages").tag(Detail.passages)
                        Text(cli ? "Client input" : "API body").tag(Detail.raw)
                    }.labelsHidden().pickerStyle(.segmented)
                    Spacer(minLength: 6)
                    Text(request.passages.count == 1 ? "1 passage" : "\(request.passages.count) passages")
                        .font(.callout).monospacedDigit().foregroundStyle(.mutedInk)
                }
                switch detail {
                case .message: block(request.message)
                case .passages:
                    Text(passageSummary)
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    ForEach(request.passages.indices, id: \.self) { index in
                        let passage = request.passages[index]
                        let proof = passage.evidence
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 9) {
                                InfoTag("Passage \(passage.number)", color: .tide, dense: true)
                                Text(verbatim: proof.title).font(.headline).lineLimit(2).help(proof.title)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Text(verbatim: proof.location).font(.caption).foregroundStyle(.mutedInk)
                                    .monospacedDigit().multilineTextAlignment(.trailing)
                                    .frame(maxWidth: 140, alignment: .trailing)
                            }
                            Text(verbatim: passage.text).textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }.panel(padding: 12)
                    }
                case .raw:
                    if let arguments = request.arguments {
                        Text("Command arguments").font(.headline)
                        block(arguments)
                        Text("Standard input").font(.headline)
                    }
                    block(request.payload)
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 18).padding(.vertical, 14)
        }
    }

    private func detail(_ label: String, _ value: String) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.mutedInk)
            Text(verbatim: value).textSelection(.enabled).multilineTextAlignment(.trailing)
                .frame(maxWidth: .infinity, alignment: .trailing).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func block(_ value: String) -> some View {
        Text(verbatim: value)
            .font(.system(.callout, design: .monospaced)).textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true).lineSpacing(2)
            .frame(maxWidth: .infinity, alignment: .leading).panel(padding: 12)
    }

    private var passageSummary: String {
        switch request.purpose {
        case .review:
            "The reviewer receives the question, search hints, these passages, their labels and the unchecked draft with citations. Check Message for the full text."
        case .question:
            "The message includes the question, search hints, numbered text, trust and conflict labels. Source names and locations stay here unless they appear in that text."
        case .extraction:
            "Source labels and locations stay on this Mac. Only the numbered text is included in the message."
        }
    }

    private var warning: String {
        if request.purpose == .review {
            return cli
                ? "This second request includes the unchecked draft, question and passages. The client may add context, keep the text or bill its account. Check the signed-in account."
                : "This second request includes the unchecked draft, question and passages. The server may forward or retain them and charge for this check."
        }
        if cli {
            return "The signed-in client may add its own context, keep these passages or bill its account. Verify the account in the client before sending."
        }
        return "The server may forward or retain these passages and charge for the request. Daymark records status and usage without storing the message or reply in Agents."
    }
}
