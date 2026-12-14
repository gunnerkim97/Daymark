import SwiftUI
import DaymarkCore

struct PrivateDraftPage: View {
    @EnvironmentObject private var model: Workspace
    var body: some View { DraftWorkspace(session: model.privateDraft) }
}

private struct DraftWorkspace: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.narrowPage) private var narrow
    @ObservedObject var session: PrivateDraftSession
    @State private var discarding = false
    @State private var leaving = false
    @State private var help = false

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            toolbar
            if let issue = session.issue {
                HStack(spacing: 10) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.coral)
                    Text(verbatim: issue).font(.callout).lineLimit(3).help(issue)
                    Spacer()
                    IconButton("Dismiss warning", "xmark", action: session.dismissIssue)
                }.padding(.vertical, 5).padding(.horizontal, 10)
                    .background(Color.coral.opacity(0.075), in: RoundedRectangle(cornerRadius: 9))
            }
            switch session.stage {
            case .compose: compose
            case .marking:
                if let document = session.document {
                    DraftMarking(session: session, document: document)
                }
            case .preview:
                if let packet = session.exchange {
                    DraftPreview(session: session, exchange: packet)
                }
            case .waiting: waiting
            case .paste: paste
            case .review:
                if let review = session.review {
                    DraftReview(session: session, review: review)
                }
            }
        }
        .id(session.generation)
        .onDisappear { session.showValues = false; session.checkedMessage = false }
        .confirmationDialog("Discard this private draft?", isPresented: $discarding, titleVisibility: .visible) {
            Button("Discard draft", role: .destructive) { session.clear() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The original and its local restoration key will be lost. Previously copied text and masked agent runs stay available separately.")
        }
        .confirmationDialog("Return to the original draft?", isPresented: $leaving, titleVisibility: .visible) {
            Button("Return to original", role: .destructive) { session.back() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The current reply and your wording choices will be cleared. The next request will use different markers.")
        }
    }

    private var toolbar: some View {
        ModuleToolbar {
            if session.stage != .compose && session.stage != .waiting {
                IconButton("Back", "chevron.left") {
                    if session.stage == .review || session.stage == .paste { leaving = true }
                    else { session.back() }
                }
            }
            let steps = ["Write", "Protect", "Preview", "Review"]
            HStack(spacing: narrow ? 6 : 11) {
                ForEach(steps.indices, id: \.self) { i in
                    let current = session.stage.step
                    HStack(spacing: 5) {
                        if i < current {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.tide)
                        } else {
                            Text("\(i + 1)").font(.system(size: 11, weight: .semibold)).monospacedDigit()
                                .foregroundStyle(i == current ? Color.paper : Color.mutedInk).frame(width: 18, height: 18)
                                .background(i == current ? Color.tide : Color.line, in: Circle())
                        }
                        Text(steps[i]).font(.system(size: 12.5, weight: i == current ? .semibold : .regular))
                            .foregroundStyle(i == current ? Color.tide : Color.mutedInk)
                    }.fixedSize().accessibilityElement(children: .ignore)
                        .accessibilityLabel("\(steps[i]), step \(i + 1) of 4")
                        .accessibilityAddTraits(i == current ? .isSelected : [])
                    if i < 3 && !narrow { Image(systemName: "chevron.right").imageScale(.small).foregroundStyle(.mutedInk) }
                }
            }
            Spacer(minLength: 0)
            if session.example, !narrow { InfoTag("Offline example", color: .iris) }
            else if session.active, !narrow {
                InfoTag("Until close", symbol: "clock", color: .mutedInk)
                    .help("Closing this window discards the original draft and its restoration values.")
            }
            IconButton("What stays private?", "questionmark.circle") { help = true }
                .popover(isPresented: $help, arrowEdge: .bottom) { DraftPrivacyGuide() }
            if session.active {
                if narrow { IconButton("Discard draft", "trash") { discarding = true } }
                else { Button("Discard…", systemImage: "trash") { discarding = true } }
            }
        }
    }

    private var compose: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Text("Original draft").font(.system(size: 16, weight: .semibold))
                InfoTag("On this Mac", symbol: "lock", color: .tide)
                Spacer()
                if session.text.isEmpty {
                    Button("Try an example", systemImage: "play.circle", action: session.tryExample)
                        .help("See an entirely offline rewrite with sample text")
                }
            }
            Text(session.count > 0
                 ? "Editing this text clears the current marks. Continue unchanged to keep them."
                 : "Write or paste plain text. Next, select the details to hide from the assistant.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            ZStack(alignment: .topLeading) {
                PrivateDraftEditor(text: Binding(get: { session.text }, set: session.editOriginal),
                                   label: "Original draft", focus: true)
                if session.text.isEmpty {
                    Text("Paste a message or start writing…").font(.system(size: 15)).foregroundStyle(.mutedInk)
                        .padding(6).allowsHitTesting(false).accessibilityHidden(true)
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("\(session.text.count.formatted()) / \(PrivateDraft.limit.formatted()) characters")
                    .font(.callout).monospacedDigit()
                    .foregroundStyle(session.text.count > PrivateDraft.limit ? Color.coral : .mutedInk)
                Spacer()
                Button("Choose details", systemImage: "arrow.right", action: session.start)
                    .buttonStyle(.borderedProminent).keyboardShortcut(.return, modifiers: .command)
                    .disabled(session.text.isEmpty || session.text.count > PrivateDraft.limit)
                    .help("Choose what to protect  ⌘Return")
            }
        }.panel()
        .safeAreaInset(edge: .bottom, spacing: 12) {
            Label("Closing this window, quitting or turning off Private drafts discards the original.", systemImage: "clock")
                .foregroundStyle(.mutedInk).font(.callout).frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var waiting: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Waiting for a masked reply").font(.title3.weight(.semibold))
            Text("You can switch pages and return through the Dashboard. Leave the Daymark window open.")
                .foregroundStyle(.mutedInk).multilineTextAlignment(.center).frame(maxWidth: 355)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let id = session.runID, model.enabled(.agents) {
                    Button("View run", systemImage: "bubble.left.and.bubble.right") { model.go(.agents, id: id) }
                }
                Button("Stop request", systemImage: "stop.circle") { session.stopWaiting(); model.reload() }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel()
    }

    private var paste: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(session.runID == nil ? "Paste the reply" : "Reply needs attention")
                    .font(.system(size: 16, weight: .semibold))
                Spacer()
                if let id = session.runID, model.enabled(.agents) {
                    Button("View run", systemImage: "arrow.up.forward.square") { model.go(.agents, id: id) }
                }
            }
            Text(session.runID == nil
                 ? "Use the copied request in a new chat. Paste only the response block here, including the first and last marker lines."
                 : "You can adjust this local copy, then check the markers again. The saved run will keep its original reply.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Divider()
            PrivateDraftEditor(text: $session.pasted, label: "Reply including markers", focus: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack {
                Text("Checks stay on this Mac.").font(.callout).foregroundStyle(.mutedInk)
                Spacer()
                Button("Check reply", systemImage: "checkmark.shield", action: session.checkReply)
                    .keyboardShortcut(.return, modifiers: .command).buttonStyle(.borderedProminent)
                    .disabled(session.pasted.isEmpty)
            }
        }.panel()
    }
}

private struct DraftPrivacyGuide: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("What stays private?").font(.headline)
            explanation("lock.doc", "In this window",
                        "The original and the list of protected values are held in memory. Close the window or turn this module off to discard them.")
            explanation("eye", "Outside the window",
                        "Unmarked details and context can still reveal identities. Clipboard managers can keep copies. Check every word before sharing.")
            explanation("bubble.left.and.bubble.right", "In Agents",
                        "Using a connection saves the masked message and reply in run history, tools and full backups. Requests can incur charges. Servers can forward them.")
            explanation("text.magnifyingglass", "Before copying",
                        "A valid marker can still be in a sentence with the wrong meaning. Compare names, timing and amounts in context.")
        }.padding(18).frame(width: 353).foregroundStyle(.ink)
    }

    private func explanation(_ symbol: String, _ heading: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Label(heading, systemImage: symbol).fontWeight(.medium).foregroundStyle(.tide)
            Text(detail).font(.callout).fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
        }
    }
}
