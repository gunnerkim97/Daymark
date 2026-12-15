import SwiftUI
import DaymarkCore

struct MemoryAnswerSheet: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var session: MemoryAnswerSession
    let refine: () -> Void
    let inspect: (MemoryFact) -> Void

    private var profiles: [AgentProfile] {
        guard model.enabled(.agents) else { return [] }
        return model.items(AgentProfile.self).filter { $0.provider != .external }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    private var profile: AgentProfile? { profiles.first { $0.id == session.profileID } }
    private var reviewer: AgentProfile? { profiles.first { $0.id == session.reviewerID } }
    private var verifying: Bool { session.request?.isReview == true }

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
            if session.stage == .review || session.stage == .draft || session.stage == .finished {
                IconButton(session.stage == .review && verifying ? "Choose a reviewer" : "Edit the question and passages",
                           "chevron.left") { session.back() }
                    .disabled(session.busy)
            }
            Text(title).font(.system(size: 17, weight: .semibold))
            Spacer(minLength: 5)
            if session.stage == .select {
                InfoTag("\(session.selected.count) of \(MemoryAnswer.limit) selected", symbol: "text.quote", color: .memoryInk)
            } else if session.stage == .review, let request = session.request {
                InfoTag("About \(request.estimatedTokens.formatted()) tokens", color: .tide)
            } else if session.stage == .draft {
                InfoTag("Unchecked", symbol: "exclamationmark.triangle", color: .amber)
            } else if session.stage == .finished, let reply = session.reply {
                MemoryAnswerBadge(status: reply.status)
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
        case .review: verifying ? "Review evidence check" : "Review draft request"
        case .sending: verifying ? "Checking the evidence" : "Waiting for a draft"
        case .draft: "Choose a reviewer"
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
                            Text("Choose passages for a draft. Checking it requires a second approval.")
                                .font(.callout).foregroundStyle(.mutedInk)
                        }
                    }.padding(.horizontal, 18).padding(.top, 14)
                    PageScroll {
                        VStack(alignment: .leading, spacing: 9) {
                            if session.question.count <= MemoryAnswer.questionLimit {
                                MemoryAnswerFocus(question: session.question)
                            }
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
                Text(verifying
                     ? "You can stop waiting. The reviewer may already have received the draft, question and passages."
                     : "You can stop waiting. The connection may already have received the question and passages.")
                    .font(.callout).multilineTextAlignment(.center).foregroundStyle(.mutedInk).frame(width: 315)
            }
        case .draft:
            if let draft = session.draft {
                MemoryAnswerDraft(question: session.question, draft: draft, inspect: inspect)
            }
        case .finished:
            if let reply = session.reply, let request = session.request {
                MemoryAnswerResults(question: session.question, reply: reply, sources: request.sources, inspect: inspect)
            }
        case .unavailable:
            EmptyPanel("Run a fresh search", symbol: "lock",
                       message: "The evidence, access or connection changed. This window cleared the question, passages and replies.")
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
        case .select where !profiles.isEmpty, .draft:
            let checkingDraft = session.stage == .draft
            Picker(checkingDraft ? "Reviewer" : "Connection", selection: checkingDraft ? $session.reviewerID : $session.profileID) {
                Text(checkingDraft ? "Choose a reviewer" : "Choose a connection").tag(nil as UUID?)
                ForEach(profiles) { choice in
                    Text(verbatim: choice.name).tag(Optional(choice.id))
                }
            }.labelsHidden().frame(maxWidth: 245, alignment: .leading).disabled(session.busy)
            Spacer(minLength: 4)
            if session.busy { ProgressView().controlSize(.small) }
            Button(checkingDraft ? "Preview check" : "Review request") {
                if checkingDraft {
                    if let reviewer { session.previewReview(reviewer) }
                } else if let profile { session.preview(profile) }
            }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                .disabled(checkingDraft ? reviewer == nil || session.busy : profile == nil || !session.canPreview)
        case .review:
            Toggle("Allow this request once", isOn: $session.approved).toggleStyle(.checkbox)
            Spacer()
            Button(verifying ? "Send for check" : "Send question") { session.send() }.buttonStyle(.borderedProminent)
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!session.approved || session.busy || model.isPreview)
        case .sending:
            Button("Stop waiting") { session.back() }.keyboardShortcut(.cancelAction)
        case .finished:
            Button("Refine search", systemImage: "magnifyingglass", action: refine)
                .help("Clear this answer and return to the original search field")
            Spacer()
            Button("Edit question or passages") { session.edit() }
            Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
        case .unavailable:
            Button("Refine search", action: refine).keyboardShortcut(.defaultAction)
        default: Button("Close") { dismiss() }.keyboardShortcut(.defaultAction)
        }
    }
}

struct MemoryAnswerTrust: View {
    let source: MemoryAnswer.Source
    var body: some View {
        HStack(spacing: 6) {
            if source.conflicting { InfoTag("Conflicting evidence", symbol: "arrow.triangle.branch", color: .coral, dense: true) }
            if source.fact.trust == .inference { InfoTag("Inference", symbol: "questionmark.circle", color: .amber, dense: true) }
        }
    }
}
