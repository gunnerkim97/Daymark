import SwiftUI
import DaymarkCore

struct ReadingQueueSave: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    @State private var target: ResearchQuestion?
    @State private var issue: String?
    let item: ReadingQueue.Item
    private var available: Bool {
        model.enabled(.routines) && model.enabled(.library) && (target == nil || model.enabled(.research))
    }
    private var questions: [ResearchQuestion] {
        model.items(ResearchQuestion.self).sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            Label("Save to Library", systemImage: "bookmark").font(.system(size: 19, weight: .semibold))
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("This creates one linked note using the digest. Daymark won’t fetch the full page or change the read status.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    if let proposal = try? ReadingQueueService.preview(item) { preview(proposal) }
                    if model.enabled(.research) && (!questions.isEmpty || target != nil) {
                        destination
                    } else if target != nil {
                        Text("Research is disabled. Remove the question to save this source in Library.")
                            .font(.callout).foregroundStyle(.amber)
                        Button("Remove question") { target = nil }
                    }
                }.padding(1).frame(maxWidth: .infinity, alignment: .leading)
            }
            if let issue {
                Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.coral)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            Divider()
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(target == nil ? "Save source" : "Save and attach", systemImage: "checkmark", action: save)
                    .buttonStyle(.borderedProminent).keyboardShortcut("s", modifiers: .command)
                    .disabled(!available || !targetAvailable).help("Save the reviewed source (⌘S)")
            }
        }.padding(22).frame(width: 526, height: 490)
    }

    private func preview(_ value: ReadingQueueService.Proposal) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            TagFlow {
                InfoTag(value.origin, symbol: "doc.text", color: .tide)
                InfoTag("reading", symbol: "tag", color: .iris)
                if target != nil { InfoTag("research", symbol: "tag", color: .iris) }
            }
            Text(value.title).font(.system(size: 17, weight: .semibold)).textSelection(.enabled)
            Text(item.article.detail.isEmpty ? "No description was supplied." : item.article.detail)
                .lineSpacing(3).textSelection(.enabled)
            if let address = value.address {
                Text(verbatim: address).foregroundStyle(.brand).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true).font(.callout)
            } else {
                Label("The digest contains no website link.", systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(.amber)
            }
            Divider()
            if let source = item.source { fact("From", source) }
            if let language = item.article.language { fact("Language", language) }
            fact("Digest", item.digestTitle)
        }.frame(maxWidth: .infinity, alignment: .leading).panel(padding: 14)
    }

    private func fact(_ label: String, _ value: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(label).frame(width: 65, alignment: .leading).foregroundStyle(.mutedInk)
            Text(value).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }.font(.callout)
    }

    private var targetAvailable: Bool {
        guard let target else { return true }
        return target == model.item(ResearchQuestion.self, id: target.id) &&
               target.sourceIDs.count < ResearchService.sourceLimit
    }

    private var destination: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Research question").font(.headline)
            Picker("Also attach to", selection: Binding<UUID?>(get: { target?.id }, set: { id in
                target = id.flatMap { model.item(ResearchQuestion.self, id: $0) }
                issue = nil
            })) {
                Text("Library only").tag(nil as UUID?)
                ForEach(questions) { question in Text(question.title).tag(Optional(question.id)) }
                if let target, !questions.contains(where: { $0.id == target.id }) {
                    Text("Question removed").tag(Optional(target.id))
                }
            }.labelsHidden().frame(maxWidth: .infinity, alignment: .leading)
            if !targetAvailable {
                Text("That question changed or is full. Choose another destination.").foregroundStyle(.amber)
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button("Remove question") { target = nil; issue = nil }
            }
        }
    }

    private func save() {
        guard available, targetAvailable else { return }
        do {
            let proposal = try ReadingQueueService.preview(item, question: target)
            let receipt = try ReadingQueueService(database: model.db).save(proposal)
            model.reload()
            dismiss()
            model.toast(target == nil ? "Source saved in Library" : "Source saved and attached") { [weak model] in
                model?.write { try ReadingQueueService(database: $0).undo(receipt) }
            }
        } catch {
            model.reload()
            issue = error.localizedDescription
        }
    }
}
