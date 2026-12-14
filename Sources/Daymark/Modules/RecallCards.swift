import SwiftUI
import DaymarkCore

struct RecallMark: View {
    let text: String
    let ranges: [RecallRange]

    var body: some View {
        Text(attributed)
    }

    private var attributed: AttributedString {
        var output = AttributedString()
        var start = text.startIndex
        for value in ranges {
            guard let range = Range(value.nsRange, in: text), range.lowerBound >= start else { continue }
            output.append(AttributedString(String(text[start..<range.lowerBound])))
            var match = AttributedString(String(text[range]))
            match.backgroundColor = Color.adaptive(0xFFE8A3, 0x634B1F)
            match.foregroundColor = .ink
            match.inlinePresentationIntent = .stronglyEmphasized
            output.append(match)
            start = range.upperBound
        }
        output.append(AttributedString(String(text[start...])))
        return output
    }
}

struct RecallCard: View {
    let hit: RecallHit
    let current: Bool
    @Binding var selected: Bool
    let canAdd: Bool
    var reviewing = false
    let inspect: () -> Void

    var body: some View {
        let source = hit.citation
        HStack(alignment: .top, spacing: 10) {
            Toggle("Select passage in \(source.title), \(source.position)", isOn: $selected)
                .labelsHidden().padding(.top, 2).disabled(!selected && !canAdd)
                .help(selected ? "Remove from selection" : canAdd ? "Include this passage" : "Choose up to six passages")
            Button(action: inspect) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        RecallMark(text: source.field == .title ? source.quote : source.title,
                                   ranges: source.field == .title ? hit.highlights : hit.titleHighlights)
                            .font(.system(size: 14, weight: .semibold)).lineLimit(reviewing ? nil : 2)
                        Spacer(minLength: 0)
                        if hit.kind == .titleAndText {
                            InfoTag("Title and text", color: .mutedInk, dense: true)
                        } else if hit.kind == .tag {
                            InfoTag("Tag match", symbol: "number", color: .mutedInk, dense: true)
                        }
                        InfoTag(source.position, color: .tide, dense: true).fixedSize()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
                    }
                    if source.field == .body {
                        RecallMark(text: source.quote, ranges: hit.highlights)
                            .font(.system(size: 13)).lineSpacing(2).lineLimit(reviewing ? nil : 4)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let link = hit.link {
                        RecallRelation(link: link)
                    }
                }.frame(maxWidth: .infinity, alignment: .leading).multilineTextAlignment(.leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain).help("Inspect \(source.position.lowercased()) in \(source.title)")
        }.padding(.horizontal, 13).padding(.vertical, 11)
            .background(.paper, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(
                current ? Color.brand : selected ? Color.tide : .line, lineWidth: current ? 1.4 : 1))
            .accessibilityElement(children: .contain)
    }
}

private struct RecallRelation: View {
    let link: RecallHit.Link
    private var direction: String {
        switch link.kind {
        case .link: return "Linked from"
        case .backlink: return "Links to"
        case .reciprocal: return "Linked both ways with"
        case .reference: return "Mentioned by"
        case .mentionedBy: return "Mentions"
        case .sharedTask, .sharedTag: return link.reason
        }
    }
    var body: some View {
        HStack(spacing: 6) {
            InfoTag(direction, symbol: "link", color: .iris, dense: true).fixedSize()
            Text(link.fromTitle).lineLimit(1).foregroundStyle(.mutedInk).font(.callout)
        }
    }
}

struct RecallReader: View {
    @EnvironmentObject private var model: Workspace
    let hit: RecallHit
    @Binding var selected: Bool
    let canAdd: Bool
    let copy: (Bool) -> Void
    let open: () -> Void
    @State private var verified: RecallInspection?
    @State private var issue: String?
    @State private var checkedVersion: UUID?
    @State private var rehearsal: RehearsalDraft?

    var body: some View {
        let version = model.stamp(Note.self)
        VStack(alignment: .leading, spacing: 12) {
            if checkedVersion == version, let verified {
                source(verified)
                HStack(spacing: 12) {
                    Toggle("Select", isOn: $selected).disabled(!selected && !canAdd)
                    Spacer()
                    Button("Copy citation", systemImage: "doc.on.doc") { copy(false) }
                        .help("Copy the passage, title, position and source links")
                    Menu {
                        if model.enabled(.rehearsal) {
                            Button("Make study card…", systemImage: ModuleID.rehearsal.symbol) {
                                guard let note = model.item(Note.self, id: verified.citation.noteID) else { return }
                                do { rehearsal = RehearsalDraft(passage: try RehearsalPassage(verified.citation, in: note)) }
                                catch { self.verified = nil; issue = error.localizedDescription }
                            }
                        }
                        Button("Copy verification anchor") { copy(true) }
                    } label: { Image(systemName: "ellipsis.circle") }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                        .help("Copy a verification anchor for the CLI or MCP")
                        .accessibilityLabel("More citation actions")
                    Button("Open note", systemImage: "arrow.up.right", action: open)
                        .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            } else if let issue, checkedVersion == version {
                EmptyPanel("Check the source", symbol: "exclamationmark.triangle", message: issue)
            } else {
                ProgressView("Checking the passage…").frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }.sheet(item: $rehearsal) { RehearsalEditor($0) }
        .task(id: version) {
            let db = model.db
            let anchor = hit.id
            let result = await Task.detached(priority: .userInitiated) {
                Result { try RecallInspection(anchor: anchor, in: db) }
            }.value
            guard !Task.isCancelled else { return }
            checkedVersion = version
            switch result {
            case .success(let value): verified = value; issue = nil
            case .failure(let error): verified = nil; issue = error.localizedDescription
            }
        }
    }

    private func source(_ inspection: RecallInspection) -> some View {
        let citation = inspection.citation
        return VStack(alignment: .leading, spacing: 10) {
            Text(citation.title).font(.system(size: 17, weight: .semibold)).lineLimit(2)
            HStack(spacing: 7) {
                if let page = citation.page { InfoTag("Page \(page)", color: .tide) }
                if let line = citation.line { InfoTag("Line \(line)", color: .tide) }
                else { InfoTag("Title", color: .tide) }
                InfoTag(citation.origin, color: .mutedInk).lineLimit(1)
                Spacer(minLength: 2)
                InfoTag("Matches saved note", symbol: "checkmark.circle.fill", color: .good)
                    .fixedSize().help("The passage matches this local version of the note.")
            }
            if let link = hit.link { RecallRelation(link: link) }
            if let url = citation.sourceURL {
                Text(url).lineLimit(1).truncationMode(.middle).font(.callout).foregroundStyle(.mutedInk)
                    .textSelection(.enabled).help(url)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if !inspection.before.isEmpty {
                            Text((inspection.clippedBefore ? "…" : "") + inspection.before)
                                .foregroundStyle(.mutedInk)
                        }
                        RecallMark(text: citation.quote, ranges: hit.highlights)
                            .padding(.leading, 12).frame(maxWidth: .infinity, alignment: .leading)
                            .overlay(alignment: .leading) { Capsule().fill(.tide).frame(width: 3) }
                            .id("quote")
                        if !inspection.after.isEmpty {
                            Text(inspection.after + (inspection.clippedAfter ? "…" : ""))
                                .foregroundStyle(.mutedInk)
                        }
                    }.font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(15)
                }.background(.paper, in: RoundedRectangle(cornerRadius: 12))
                    .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(.line))
                    .onAppear { proxy.scrollTo("quote", anchor: .center) }
            }
        }
    }
}
