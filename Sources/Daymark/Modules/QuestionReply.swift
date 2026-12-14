import SwiftUI
import DaymarkCore

struct QuestionReply: View {
    let group: QuestionIndex.Group
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var selected: Set<UUID>
    @State private var option: String?
    @State private var text = ""
    @State private var review: QuestionReview?
    @State private var error: String?
    @State private var submitted = false

    init(_ group: QuestionIndex.Group, highlight: UUID? = nil) {
        self.group = group
        let focus = highlight ?? (group.posts.count == 1 ? group.first.id : nil)
        _selected = State(initialValue: focus.map { [$0] } ?? [])
    }

    private var recipients: [WorkerQuestion] { group.posts.filter { selected.contains($0.id) } }
    private var answer: String? {
        if group.first.choice != nil { return option }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }
    private var hasChanged: Bool {
        let snapshot = model.questionIndex
        return group.posts.contains { post in
            guard selected.contains(post.id) else { return false }
            return snapshot.byID[post.id]?.post != post || snapshot.byID[post.id]?.state != .waiting
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(review == nil ? "Choose recipients" : "Review reply").font(.title3.weight(.semibold))
                Spacer()
                InfoTag("On this Mac", symbol: "desktopcomputer", color: .tide)
            }
            if let choice = group.first.choice {
                Text(choice.title).font(.system(size: 16, weight: .semibold)).lineLimit(2).help(choice.title)
            }
            if let review {
                receipt(review)
            } else {
                editor
            }
            if hasChanged {
                Text("Someone in this selection moved on. Close this sheet and review the current list.")
                    .font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            } else if let error {
                Text(error).font(.callout).foregroundStyle(.coral).fixedSize(horizontal: false, vertical: true)
            } else {
                Text(review == nil ? "Use ordinary work details. Keep secrets, permissions and commands out of replies." :
                         "Questions routes replies by run and request ID. Use trusted clients only. Worker names are self-reported.")
                    .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                if let review {
                    Button("Back") { self.review = nil; error = nil }
                    Spacer()
                    Button(review.reply.text == nil ? "Confirm decline" : "Save reply for \(selected.count)") { send(review) }
                        .buttonStyle(.borderedProminent).disabled(hasChanged || submitted)
                } else {
                    Spacer()
                    Button("Decline…") { prepare(nil) }.disabled(selected.isEmpty || hasChanged)
                    Button("Review reply") { prepare(answer) }.keyboardShortcut(.return, modifiers: .command)
                        .disabled(selected.isEmpty || answer == nil || hasChanged)
                }
            }
        }.padding(20).frame(width: 548, height: 495).foregroundStyle(.ink).background(.canvas).tint(.brand)
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("\(selected.count) of \(group.posts.count) selected").font(.headline).monospacedDigit()
                Spacer()
                if group.posts.count > 1 && group.posts.count <= 50 {
                    Button("Select all") { selected = Set(group.posts.map(\.id)) }.controlSize(.small)
                }
                Button("Clear") { selected.removeAll() }.disabled(selected.isEmpty).controlSize(.small)
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 11) {
                    if let choice = group.first.choice { context(choice) }
                    ForEach(group.posts) { post in
                        Toggle(isOn: Binding(get: { selected.contains(post.id) }, set: { active in
                            if active { selected.insert(post.id) } else { selected.remove(post.id) }
                            error = nil
                        })) {
                            person(post)
                        }.toggleStyle(.checkbox).disabled(selected.count >= 50 && !selected.contains(post.id))
                        if post.id != group.posts.last?.id { Divider() }
                    }
                }.padding(.trailing, 7)
            }.frame(maxWidth: .infinity, maxHeight: .infinity).panel(padding: 12)
            if let choice = group.first.choice {
                HStack {
                    Text("Reply").font(.headline)
                    Spacer()
                    Picker("Reply", selection: $option) {
                        Text("Choose an answer").tag(nil as String?)
                        ForEach(choice.options, id: \.self) { value in Text(value).tag(Optional(value)) }
                    }.labelsHidden().frame(maxWidth: 345, alignment: .trailing)
                }
            } else {
                TextField("Type a reply", text: $text, axis: .vertical).textFieldStyle(.roundedBorder)
                    .lineLimit(2...4)
            }
        }
    }

    private func context(_ choice: WorkerChoice) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            InfoTag(model.choiceProject(choice), symbol: "folder", color: .tide, dense: true)
            if !choice.context.isEmpty {
                Text(choice.context).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
        }
    }

    private func person(_ post: WorkerQuestion) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(post.agent).fontWeight(.semibold).lineLimit(2).help(post.agent)
                Spacer(minLength: 5)
                Text(String(post.runID.uuidString.prefix(8))).font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.mutedInk).help(post.runID.uuidString).fixedSize()
            }
            Text(post.title).font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            Text(verbatim: post.message).font(.system(size: 13.5)).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func receipt(_ review: QuestionReview) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 13) {
                VStack(alignment: .leading, spacing: 8) {
                    if let text = review.reply.text {
                        Label("Your exact reply", systemImage: "text.bubble").font(.headline).foregroundStyle(.tide)
                        Text(verbatim: text).font(.system(size: 15, weight: .medium))
                            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    } else {
                        Label("Decline without a reply", systemImage: "minus.circle").font(.headline).foregroundStyle(.amber)
                        Text("Each selected worker can collect a decline. This leaves its run paused.").fixedSize(horizontal: false, vertical: true)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 13)
                HStack {
                    Text("Recipients").font(.headline)
                    InfoTag("\(review.audience.count)", color: .tide, dense: true)
                    Spacer()
                    let excluded = group.posts.count - review.audience.count
                    if excluded > 0 { Text("\(excluded) left waiting").foregroundStyle(.mutedInk) }
                }
                ForEach(review.audience) { post in person(post).panel(padding: 13) }
            }.padding(.trailing, 7)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func prepare(_ next: String?) {
        guard !hasChanged, !submitted else { return }
        do {
            error = nil
            review = try QuestionReview(selected: recipients, answer: next)
        } catch { self.error = error.localizedDescription }
    }
    private func send(_ confirmed: QuestionReview) {
        guard !submitted, !hasChanged, confirmed == review else { return }
        submitted = true
        do {
            try model.sendReplies(confirmed)
            dismiss()
        } catch {
            model.reload()
            submitted = false
            self.error = error.localizedDescription
        }
    }
}
