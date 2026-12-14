import SwiftUI
import DaymarkCore

struct PackDetail: View {
    @EnvironmentObject private var model: Workspace
    let row: PackShelf.Row
    let edit: () -> Void
    let preview: () -> Void
    let remove: () -> Void
    @State private var comparing: PackClip?
    @State private var writing: PackReceipt?
    private var pack: PackReceipt { row.pack }
    private var reply: Bool { model.location.section == .packAnswer }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ModuleToolbar {
                Button("All packs", systemImage: "chevron.left") { model.go(.packs) }.buttonStyle(.plain)
                Spacer(minLength: 0)
                Picker("Inspect", selection: Binding(get: { reply }, set: {
                    model.location = Location(page: .packs, id: pack.id, section: $0 ? .packAnswer : .main)
                })) {
                    Text("Sources").tag(false)
                    Text("Reply").tag(true)
                }.labelsHidden().pickerStyle(.segmented).fixedSize()
                Spacer(minLength: 0)
                Button("Preview reader", action: preview).buttonStyle(.borderedProminent)
                Menu {
                    Button("Duplicate as new edition", systemImage: "doc.on.doc", action: edit)
                    Button("Delete local copy", systemImage: "trash", role: .destructive, action: remove)
                } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).fixedSize().menuIndicator(.hidden).accessibilityLabel("More pack actions")
            }
            PageScroll {
                VStack(alignment: .leading, spacing: 14) {
                    HStack(alignment: .center, spacing: 12) {
                        Image(systemName: "books.vertical").font(.system(size: 22, weight: .medium)).foregroundStyle(.iris)
                            .frame(width: 45, height: 45).background(Color.iris.opacity(0.11), in: RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 4) {
                            Text(pack.title).font(.system(size: 20, weight: .semibold)).lineLimit(2)
                            Text(pack.createdAt.formatted(date: .long, time: .shortened))
                                .foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 4)
                        if reply {
                            Button(pack.answer.isEmpty ? "Add reply" : "Edit reply") { writing = pack }
                        } else {
                            InfoTag(pack.clips.count == 1 ? "1 excerpt" : "\(pack.clips.count) excerpts", symbol: "text.quote", color: .iris)
                        }
                    }.padding(.vertical, 5)
                    if reply { answer }
                    else {
                        Text("The reader is a fixed copy. Open an excerpt to compare it with the current source.")
                            .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                        LazyVStack(alignment: .leading, spacing: 11) {
                            ForEach(Array(pack.clips.enumerated()), id: \.element.id) { i, clip in
                                card(clip, i: i)
                            }
                        }
                    }
                }.padding(.bottom, 8)
            }
        }
        .sheet(item: $writing) { PackAnswerEditor(receipt: $0) }
        .sheet(item: $comparing) { PackComparison(clip: $0) }
    }

    private func card(_ clip: PackClip, i: Int) -> some View {
        let check = row.reviews[i]
        return Button { comparing = clip } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 9) {
                    InfoTag("E\(i + 1)", symbol: "text.quote", color: .iris)
                    Text(clip.localTitle).font(.headline).lineLimit(1)
                    Spacer(minLength: 2)
                    InfoTag(check.rawValue, symbol: check.needsReview ? "exclamationmark.circle" : nil, color: check.tint)
                    Image(systemName: "chevron.right").foregroundStyle(.mutedInk).imageScale(.small)
                }
                Text(verbatim: clip.text).font(.system(size: 14)).multilineTextAlignment(.leading)
                    .lineLimit(5).lineSpacing(3).frame(maxWidth: .infinity, alignment: .leading)
                Label(clip.origin.label, systemImage: clip.origin.module.symbol)
                    .font(.callout).foregroundStyle(.mutedInk)
            }.panel().contentShape(Rectangle())
        }.buttonStyle(.plain).help("Inspect E\(i + 1) and compare the current source")
    }

    @ViewBuilder private var answer: some View {
        if pack.answer.isEmpty {
            VStack(spacing: 10) {
                EmptyPanel("Check a cited reply", symbol: "text.quote",
                           message: "Ask the reader to cite labels like [E1]. Paste its reply here to follow each reference.")
                    .frame(height: 112)
                Button("Add reply") { writing = pack }
            }.frame(maxWidth: .infinity).padding(.vertical, 22).panel()
        } else {
            let references = pack.references(in: pack.answer)
            VStack(alignment: .leading, spacing: 10) {
                Text("Cited excerpts").font(.headline)
                if references.isEmpty {
                    Text("No references like [E1] found.").foregroundStyle(.mutedInk)
                } else {
                    Text("Open a label to check whether the passage supports the claim. A matching label only identifies the source.")
                        .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    TagFlow {
                        ForEach(references.prefix(80)) { ref in
                            if let clip = ref.clip {
                                Button { comparing = clip } label: {
                                    InfoTag("[\(ref.id)]  ×\(ref.uses)", symbol: "text.quote", color: .iris)
                                }.buttonStyle(.plain).help(clip.localTitle)
                            } else {
                                InfoTag("Unknown [\(String(ref.id.prefix(14)))]", symbol: "questionmark.circle", color: .amber)
                            }
                        }
                    }
                    if references.count > 80 { Text("Showing the first 80 distinct labels.").font(.callout).foregroundStyle(.mutedInk) }
                }
            }.frame(maxWidth: .infinity, alignment: .leading).panel()
            Text(verbatim: pack.answer).font(.system(size: 14)).lineSpacing(4).textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading).panel()
        }
    }
}

struct PackAnswerEditor: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let receipt: PackReceipt
    @State private var answer: String
    @State private var issue: String?
    @FocusState private var focused: Bool
    init(receipt: PackReceipt) {
        self.receipt = receipt
        _answer = State(initialValue: receipt.answer)
    }

    var body: some View {
        let references = receipt.references(in: answer)
        let missing = references.filter { $0.clip == nil }
        VStack(alignment: .leading, spacing: 12) {
            Text("Check a reply").font(.title3.weight(.semibold))
            Text("Paste an answer with references like [E1]. The reply stays with this edition on your Mac.")
                .foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
            TextEditor(text: $answer).font(.system(size: 14)).scrollContentBackground(.hidden)
                .focused($focused).accessibilityLabel("Cited reply").panel(padding: 11)
            HStack {
                InfoTag("\(references.count - missing.count) matched", color: .iris)
                if !missing.isEmpty { InfoTag("\(missing.count) unknown", color: .amber) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(answer.isEmpty ? "Clear reply" : "Save reply") {
                    do {
                        try receipt.update(in: model.db, answer: answer)
                        model.reload()
                        dismiss()
                    } catch { issue = error.localizedDescription }
                }.keyboardShortcut("s").disabled(answer == receipt.answer).buttonStyle(.borderedProminent)
            }
            if let issue { Text(issue).foregroundStyle(.coral).font(.callout) }
        }.padding(20).frame(width: 516, height: 413)
            .foregroundStyle(.ink).background(.canvas).tint(.brand)
            .onAppear { focused = true }
    }
}

struct PackComparison: View {
    @EnvironmentObject private var model: Workspace
    @Environment(\.dismiss) private var dismiss
    let clip: PackClip
    @State private var selection = NSRange(location: 0, length: 0)

    var body: some View {
        let source = model.packSource(clip.origin)
        let match: PackClip.Match = model.enabled(clip.origin.module) ? clip.compare(source) : .hidden
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text(clip.localTitle).font(.title3.weight(.semibold)).lineLimit(1)
                Spacer()
                InfoTag(match.rawValue, color: match.tint)
            }
            Text("Original excerpt").font(.headline)
            ScrollView {
                Text(verbatim: clip.text).font(.system(size: 14)).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).lineSpacing(3)
            }.frame(maxHeight: 128).panel(padding: 12)
            if let source {
                let focus = source.body.range(of: clip.text, options: .literal).map { NSRange($0, in: source.body) }
                Text("Current source").font(.headline)
                ResearchText(text: source.body, highlights: [], selected: $selection, focus: focus)
                    .id(source.body).panel(padding: 8)
                if match == .earlier {
                    Text("This finding uses an earlier revision. Check the latest table before reusing it.")
                        .font(.callout).foregroundStyle(.amber)
                }
            } else {
                EmptyPanel("Source unavailable", symbol: "doc", message: "This copy keeps the original wording.")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            HStack {
                if source != nil { Button("Open source") { dismiss(); model.openSource(clip) } }
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.cancelAction)
            }
        }.padding(20).frame(width: 543, height: 486)
            .foregroundStyle(.ink).background(.canvas).tint(.brand)
    }
}
