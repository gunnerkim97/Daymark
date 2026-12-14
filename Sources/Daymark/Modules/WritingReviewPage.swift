import SwiftUI
import DaymarkCore

struct WritingReviewPage: View {
    @EnvironmentObject var model: Workspace
    @ObservedObject var room: WritingSession
    let book: Manuscript
    let section: ManuscriptSection
    let width: CGFloat
    @State private var full = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let review = room.review, let proposal = review.proposal {
                submitted(review, text: proposal)
            } else if let review = room.review, review.expires > max(model.now, Date()), review.matches(book),
                      let shared = book.draft.section(review.sectionID) {
                active(review, section: shared)
            } else {
                invitation
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: width < 700 ? 14 : 19)
    }

    private var invitation: some View {
        Group {
            HStack {
                Text("Section review").font(.title3.bold())
                Spacer()
                InfoTag("Private", symbol: "lock", color: .good)
            }
            Text("Any CLI or MCP client with workspace access can read the title and text below for 30 minutes. A client with write access can propose one revision.")
                .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
            preview(title: section.title, body: section.body)
            HStack(spacing: 12) {
                Text("Markers stay literal. Sharing sends no request. A client may pass the text to a model.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button("Share for 30 minutes", systemImage: "person.2") {
                    room.perform { try room.service.invite(book, sectionID: section.id) }
                }.buttonStyle(.borderedProminent).fixedSize()
                    .disabled(section.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    @ViewBuilder
    private func active(_ review: WritingReview, section: ManuscriptSection) -> some View {
        HStack {
            Text("Section review").font(.title3.bold())
            Spacer()
            InfoTag("Shared until \(review.expires.formatted(date: .omitted, time: .shortened))", symbol: "clock", color: .amber)
        }
        Text("Ask a trusted client to use writing invitations, writing read and writing suggest. Editing the manuscript or receiving a proposal closes access.")
            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
        HStack {
            Text("Invitation token").font(.caption).foregroundStyle(.mutedInk)
            Text(verbatim: review.token.uuidString).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
        }
        preview(title: section.title, body: section.body)
        HStack {
            Text("No proposal yet").font(.callout).foregroundStyle(.mutedInk)
            Spacer()
            Button("Refresh") { model.reload() }
            Button("Stop sharing") { room.perform { try room.service.close(review) } }
        }
    }

    @ViewBuilder
    private func submitted(_ review: WritingReview, text: String) -> some View {
        let valid = review.matches(book)
        let original = book.draft.section(review.sectionID)
        HStack {
            Text("Proposed rewrite").font(.title3.bold())
            Spacer()
            if valid {
                Picker("View", selection: $full) {
                    Text("Changes").tag(false)
                    Text("Full text").tag(true)
                }.labelsHidden().pickerStyle(.segmented).frame(width: 196)
            } else {
                InfoTag("Draft changed", symbol: "lock", color: .amber)
            }
        }
        if let original, valid, !full {
            WritingComparison(changes: WritingChange.prose(original, replacement: text), width: width)
                .id(review.token)
        } else {
            preview(title: original?.title ?? "Previous section", body: text)
        }
        HStack(spacing: 10) {
            Button("Discard…") {
                room.confirmation = WritingConfirmation(title: "Discard this proposal?",
                    message: "Your current draft stays intact.", button: "Discard") { [weak room] in
                    guard let room else { return }
                    room.perform { try room.service.close(review) }
                }
            }
            Text(valid ? "Applying saves your prior version and reopens this section as a draft."
                       : "The manuscript changed. Request another review to apply a revision.")
                .foregroundStyle(.mutedInk).font(.callout).fixedSize(horizontal: false, vertical: true)
            Spacer()
            if valid {
                Button("Apply rewrite", systemImage: "checkmark") { room.apply(review) }
                    .buttonStyle(.borderedProminent).fixedSize()
            }
        }
    }

    private func preview(title: String, body: String) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(verbatim: title).font(.system(size: 19, weight: .semibold, design: .serif))
                if body.isEmpty {
                    Text("Write some text before sharing this section.").foregroundStyle(.mutedInk)
                } else {
                    Text(verbatim: body).font(.system(size: 15, design: .serif)).lineSpacing(4)
                }
            }.textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding(13)
        }.background(.canvas, in: RoundedRectangle(cornerRadius: 10))
    }
}
