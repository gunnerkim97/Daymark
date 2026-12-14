import SwiftUI
import DaymarkCore

struct WritingProgress: View {
    let completed: Int
    let total: Int
    let label: String
    let value: String

    var body: some View {
        GeometryReader { space in
            let ratio = CGFloat(min(max(0, completed), max(1, total))) / CGFloat(max(1, total))
            ZStack(alignment: .leading) {
                Capsule().fill(.wash)
                Capsule().fill(.writingInk).frame(width: space.size.width * ratio)
            }
        }.frame(height: 6).accessibilityElement().accessibilityLabel(label).accessibilityValue(value)
    }
}

struct WritingWidget: View {
    @EnvironmentObject var model: Workspace

    var body: some View {
        if let book = model.items(Manuscript.self).first {
            GeometryReader { area in
                HStack(spacing: 18) {
                    summary(book)
                    if area.size.width >= 460 {
                        Divider()
                        sections(book)
                    }
                }
            }
        } else {
            GeometryReader { area in
                if area.size.width >= 460 {
                    HStack(spacing: 24) {
                        welcome(wide: true)
                        Spacer(minLength: 0)
                        ManuscriptArtwork().frame(width: 146)
                    }.frame(maxWidth: 618).frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 12) {
                        ManuscriptArtwork().scaleEffect(0.62).frame(width: 94, height: 67)
                        welcome(wide: false)
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }

    private func welcome(wide: Bool) -> some View {
        VStack(alignment: wide ? .leading : .center, spacing: wide ? 13 : 8) {
            Text("Start with one section")
                .font(.system(size: wide ? 22 : 17, weight: .semibold, design: .serif))
            Text(wide && model.enabled(.library) ?
                 "Draft beside passages from your Library. Export Markdown with a bibliography." :
                 "Compare drafts and export Markdown.")
                .multilineTextAlignment(wide ? .leading : .center)
                .font(.system(size: 13)).foregroundStyle(.mutedInk)
                .fixedSize(horizontal: false, vertical: true)
            Button("New manuscript…", systemImage: "plus") {
                model.go(.writing, section: .writingNew)
            }.buttonStyle(.borderedProminent)
        }.frame(maxWidth: 330, alignment: wide ? .leading : .center)
    }

    private func summary(_ book: Manuscript) -> some View {
        let proof = model.writingRoom.proof(of: book)
        let review = model.enabled(.agents) ? model.item(WritingReview.self, id: book.id) : nil
        return VStack(alignment: .leading, spacing: 10) {
            Button { model.go(.writing, id: book.id, section: .writingRead) } label: {
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: book.draft.title).font(.system(size: 17, weight: .semibold, design: .serif))
                        .lineLimit(1).help(book.draft.title)
                    HStack(spacing: 4) {
                        Text(model.writingRoom.wordLabel(book.draft)).monospacedDigit()
                        Spacer(minLength: 0)
                        Text("\(book.draft.ready) of \(book.draft.sections.count) ready").monospacedDigit()
                    }.font(.caption).foregroundStyle(.mutedInk).lineLimit(1)
                    WritingProgress(completed: book.draft.ready, total: book.draft.sections.count,
                                    label: "Ready sections", value: "\(book.draft.ready) of \(book.draft.sections.count)")
                }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
            }.buttonStyle(.plain).help("Read the manuscript")
            if let next = book.draft.nextSection {
                action(book, target: .writingSection(next.id), label: "Continue writing", title: next.title, symbol: "pencil")
            } else {
                action(book, target: .writingCheck, label: "All sections ready", title: "Preview Markdown", symbol: "doc.text")
            }
            HStack(spacing: 5) {
                if !proof.issues.isEmpty {
                    Button { model.go(.writing, id: book.id, section: .writingCheck) } label: {
                        InfoTag(proof.issues.count == 1 ? "1 citation issue" : "\(proof.issues.count) issues",
                                symbol: "exclamationmark.triangle", color: .coral, dense: true)
                    }.buttonStyle(.plain).help("Check unresolved citations")
                }
                if review?.proposal != nil {
                    Button { model.go(.writing, id: book.id, section: .writingReview) } label: {
                        InfoTag("Rewrite", symbol: "person.2", color: .good, dense: true)
                    }.buttonStyle(.plain).help("Review the proposed section")
                } else if let review, review.expires > Date(), review.matches(book) {
                    Button { model.go(.writing, id: book.id, section: .writingReview) } label: {
                        InfoTag("Shared", symbol: "person.2", color: .amber, dense: true)
                    }.buttonStyle(.plain).help("Check or close the active section invitation")
                } else if proof.issues.isEmpty {
                    Button { model.go(.writing, id: book.id, section: .writingCheck) } label: {
                        InfoTag(proof.references.count == 1 ? "1 linked source" : "\(proof.references.count) linked sources",
                                symbol: "text.quote", color: .tide, dense: true)
                    }.buttonStyle(.plain).help("Preview the bibliography")
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func sections(_ book: Manuscript) -> some View {
        let first = book.draft.sections.firstIndex { !$0.finished } ?? book.draft.sections.count - 1
        let start = max(0, min(first - 1, book.draft.sections.count - 3))
        return VStack(alignment: .leading, spacing: 8) {
            Text("Outline").font(.callout.weight(.semibold)).foregroundStyle(.mutedInk)
            ForEach(Array(book.draft.sections.enumerated().dropFirst(start).prefix(3)), id: \.element.id) { index, section in
                Button { model.go(.writing, id: book.id, section: .writingSection(section.id)) } label: {
                    HStack(spacing: 8) {
                        Text(String(format: "%02d", index + 1))
                            .font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.writingInk)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: section.title).font(.callout.weight(.medium)).lineLimit(1)
                            Text(model.writingRoom.wordLabel(section)).font(.caption).foregroundStyle(.mutedInk)
                        }
                        Spacer(minLength: 0)
                        if section.finished {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.good).accessibilityLabel("Ready")
                        }
                    }.frame(height: 37).contentShape(Rectangle())
                }.buttonStyle(.plain).help("Open “\(section.title)”")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func action(_ book: Manuscript, target: PageSection, label: String, title: String, symbol: String) -> some View {
        Button { model.go(.writing, id: book.id, section: target) } label: {
            HStack(spacing: 8) {
                Image(systemName: symbol).foregroundStyle(.writingInk)
                VStack(alignment: .leading, spacing: 3) {
                    Text(label).font(.caption).foregroundStyle(.writingInk)
                    Text(verbatim: title).font(.callout.weight(.medium)).lineLimit(1)
                }
                Spacer(minLength: 1)
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.mutedInk)
            }.padding(10).frame(maxWidth: .infinity)
                .background(Color.writingInk.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).help(label + " — " + title)
    }
}
