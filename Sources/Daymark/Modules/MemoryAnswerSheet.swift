import SwiftUI
import DaymarkCore

struct MemoryAnswerSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: MemoryAnswerSession
    let inspect: (MemoryFact) -> Void

    private var profiles: [AgentProfile] {
        guard model.enabled(.agents) else { return [] }
        return model.items(AgentProfile.self).filter { $0.provider != .external }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var profile: AgentProfile? { profiles.first { $0.id == session.profileID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            heading
            Divider()
            Group {
                if session.checking { ProgressView("Checking access") }
                else { content }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if let problem = session.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.amber)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 18).padding(.vertical, 9)
            }
            Divider()
            HStack(spacing: 10) { footer }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.horizontal, 18).padding(.vertical, 13)
                .disabled(session.checking)
        }.frame(width: 526, height: 464).background(.canvas)
            .interactiveDismissDisabled(session.stage == .sending)
            .onAppear { session.start(model.db.url) }
            .onDisappear { session.stop() }
            .onChange(of: model.revision) { session.refresh() }
    }

    private var heading: some View {
        HStack(spacing: 10) {
            if session.stage == .review || session.stage == .finished {
                IconButton("Edit the question and passages", "chevron.left") { session.edit() }
                    .disabled(session.busy)
            }
            Text(title).font(.system(size: 17, weight: .semibold))
            Spacer(minLength: 5)
            if session.stage == .select {
                InfoTag("\(session.selected.count) of \(MemoryAnswer.limit) selected", symbol: "text.quote", color: .memoryInk)
            } else if session.stage == .review, let request = session.request {
                InfoTag("About \(request.estimatedTokens.formatted()) tokens", color: .tide)
            } else if session.stage == .finished {
                InfoTag("Model answer", symbol: "text.bubble", color: .memoryInk)
            }
            if session.stage != .sending {
                Button { dismiss() } label: {
                    Image(systemName: "xmark.circle.fill").font(.system(size: 17)).foregroundStyle(.mutedInk)
                }.buttonStyle(.plain).keyboardShortcut(.cancelAction).help("Close").accessibilityLabel("Close")
            }
        }.padding(.horizontal, 18).frame(height: 48)
    }

    private var title: String {
        switch session.stage {
        case .select: "Ask Memory"
        case .review: "Review request"
        case .sending: "Waiting for an answer"
        case .finished: "Answer and sources"
        case .unavailable: "Sources changed"
        }
    }

    @ViewBuilder private var content: some View {
        switch session.stage {
        case .select:
            if profiles.isEmpty {
                VStack(spacing: 10) {
                    EmptyPanel("Choose a connection in Agents", symbol: "rectangle.connected.to.line.below",
                               message: "Use a local model, cloud API or signed-in client to ask about selected results. Nothing has been sent.")
                    if model.enabled(.agents) {
                        Button("Open connections") {
                            dismiss()
                            model.go(.agents, section: .connections)
                        }
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    VStack(alignment: .leading, spacing: 9) {
                        TextField("Question for these passages", text: $session.question, axis: .vertical)
                            .lineLimit(1...3).textFieldStyle(.roundedBorder)
                        if session.question.count > MemoryAnswer.questionLimit {
                            Text("Shorten the question to \(MemoryAnswer.questionLimit) characters.")
                                .foregroundStyle(.amber).font(.callout)
                        } else {
                            Text("Choose exact excerpts from this search. Proposed links stay out.")
                                .font(.callout).foregroundStyle(.mutedInk)
                        }
                    }.padding(.horizontal, 18).padding(.top, 14)
                    PageScroll {
                        VStack(spacing: 9) {
                            ForEach(session.sources) { source in
                                sourceRow(source)
                            }
                        }.padding(.horizontal, 18).padding(.vertical, 12)
                    }
                }.disabled(session.busy)
            }
        case .review:
            if let request = session.request { MemoryExtractionPreview(answer: request) }
        case .sending:
            VStack(spacing: 14) {
                ProgressView()
                Text(verbatim: session.request?.profile.name ?? "").font(.headline)
                Text("You can stop waiting. The connection may already have received the question and passages.")
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(.mutedInk).frame(width: 315)
            }
        case .finished:
            if let reply = session.reply {
                MemoryAnswerResults(question: session.question, reply: reply, inspect: inspect)
            }
        case .unavailable:
            EmptyPanel("Run a fresh search", symbol: "lock",
                       message: "The evidence or access changed. This window has cleared the question, passages and answer.")
        }
    }

    private func sourceRow(_ source: MemoryAnswer.Source) -> some View {
        let selected = session.selected.contains(source.id)
        return Button { session.toggle(source.id) } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: selected ? "checkmark.square.fill" : "square")
                    .font(.system(size: 16)).foregroundStyle(selected ? Color.brand : .mutedInk)
                    .frame(width: 18)
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 8) {
                        Text("\(source.id)").font(.callout.bold()).monospacedDigit()
                            .foregroundStyle(.memoryInk).frame(width: 18, alignment: .trailing)
                        Text(verbatim: source.proof.title).font(.headline).lineLimit(1).help(source.proof.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: source.proof.location).font(.caption).foregroundStyle(.mutedInk)
                            .monospacedDigit().multilineTextAlignment(.trailing).frame(width: 114, alignment: .trailing)
                    }
                    Text(verbatim: source.excerpt).fixedSize(horizontal: false, vertical: true).lineSpacing(1)
                    MemoryAnswerTrust(source: source)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                .panel(padding: 12)
        }.buttonStyle(.plain).disabled(!selected && session.selected.count == MemoryAnswer.limit)
            .accessibilityValue(selected ? "Selected" : "Not selected")
    }

    @ViewBuilder private var footer: some View {
        switch session.stage {
        case .select where !profiles.isEmpty:
            Picker("Connection", selection: $session.profileID) {
                Text("Choose a connection").tag(nil as UUID?)
                ForEach(profiles) { choice in
                    Text(verbatim: choice.name).tag(Optional(choice.id))
                }
            }.labelsHidden().frame(maxWidth: 245, alignment: .leading).disabled(session.busy)
            Spacer(minLength: 4)
            if session.busy { ProgressView().controlSize(.small) }
            Button("Review request") {
                if let profile { session.preview(profile) }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(profile == nil || !session.canPreview)
        case .review:
            Toggle("Allow this request once", isOn: $session.approved).toggleStyle(.checkbox)
            Spacer()
            Button("Send question") { session.send() }.buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!session.approved || session.busy || model.isPreview)
        case .sending:
            Button("Stop waiting") { session.edit() }.keyboardShortcut(.cancelAction)
        case .finished:
            Label("Closing clears this answer", systemImage: "lock")
                .font(.callout).foregroundStyle(.mutedInk)
            Spacer()
            Button("Ask again") { session.edit() }
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        default: Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }
}

private struct MemoryAnswerTrust: View {
    let source: MemoryAnswer.Source
    var body: some View {
        HStack(spacing: 6) {
            if source.conflicting { InfoTag("Conflicting evidence", symbol: "arrow.triangle.branch", color: .coral, dense: true) }
            if source.fact.trust == .inference { InfoTag("Inference", symbol: "questionmark.circle", color: .amber, dense: true) }
        }
    }
}

private struct MemoryAnswerResults: View {
    let question: String
    let reply: MemoryAnswer.Reply
    let inspect: (MemoryFact) -> Void

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: 13) {
                Text(verbatim: question).font(.headline).fixedSize(horizontal: false, vertical: true)
                if reply.insufficient {
                    EmptyPanel("The passages didn’t answer this", symbol: "text.magnifyingglass",
                               message: "Try a more specific question or search for another source.")
                } else if !reply.points.isEmpty {
                    Label("Daymark matched each quote to the selected text. Check whether it supports the conclusion.",
                          systemImage: "text.quote")
                        .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(reply.points) { point in
                    VStack(alignment: .leading, spacing: 10) {
                        Text(verbatim: point.text).font(.system(size: 15, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        ForEach(point.citations) { citation in
                            Divider()
                            Button { inspect(citation.source.fact) } label: {
                                HStack(spacing: 9) {
                                    InfoTag("\(citation.id)", color: .memoryInk, dense: true)
                                    Text(verbatim: citation.source.proof.title).font(.callout.weight(.medium)).lineLimit(1)
                                        .frame(maxWidth: .infinity, alignment: .leading).help(citation.source.proof.title)
                                    Text(verbatim: citation.source.proof.location).font(.caption).monospacedDigit()
                                        .frame(width: 116, alignment: .trailing).multilineTextAlignment(.trailing)
                                    Image(systemName: "arrow.up.right")
                                }.contentShape(Rectangle())
                            }.buttonStyle(.plain).foregroundStyle(.brand).help("Inspect the cited claim")
                            Text(verbatim: citation.quote).textSelection(.enabled).font(.callout).lineSpacing(1)
                                .fixedSize(horizontal: false, vertical: true).padding(.leading, 10)
                                .overlay(alignment: .leading) { Capsule().fill(Color.memoryInk.opacity(0.5)).frame(width: 2) }
                            MemoryAnswerTrust(source: citation.source)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
                }
                if reply.discarded > 0 {
                    Label(reply.discarded == 1 ? "Skipped one duplicate or unsupported point." :
                            "Skipped \(reply.discarded) duplicate or unsupported points.", systemImage: "exclamationmark.triangle")
                        .font(.callout).foregroundStyle(.amber)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 18).padding(.vertical, 14)
        }
    }
}
