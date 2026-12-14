import SwiftUI
import DaymarkCore

struct DraftReview: View {
    @EnvironmentObject private var model: Workspace
    @ObservedObject var session: PrivateDraftSession
    let review: DraftExchange.Review
    @State private var originalOnly = false
    private enum Comparison { case original, revision, changes }

    private var mode: Binding<Comparison> {
        Binding(get: { session.showChanges ? .changes : originalOnly ? .original : .revision }, set: { value in
            session.showChanges = value == .changes
            originalOnly = value == .original
        })
    }

    var body: some View {
        GeometryReader { proxy in
            let narrow = proxy.size.width < 730
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Picker("Review", selection: mode) {
                        if narrow { Text("Original").tag(Comparison.original) }
                        Text(narrow ? "Revision" : "Full text").tag(Comparison.revision)
                        Text("Changes \(review.changes.count)").tag(Comparison.changes)
                    }.pickerStyle(.segmented).fixedSize().labelsHidden()
                    Spacer(minLength: 0)
                    if proxy.size.width >= 560 {
                        InfoTag("\(session.count) verified", symbol: "checkmark.shield", color: .tide)
                            .help("Marker order and line positions match. Compare the meaning yourself.")
                    }
                    Toggle("Show values", isOn: $session.showValues).toggleStyle(.switch).controlSize(.small)
                }
                if session.showChanges {
                    edits(narrow: narrow)
                } else {
                    comparison(narrow: narrow).id(originalOnly)
                }
                if session.showChanges || narrow && originalOnly {
                    HStack {
                        let count = session.kept.count
                        Text(count == 1 ? "1 original passage kept" : "\(count) original passages kept")
                            .font(.callout).foregroundStyle(.mutedInk)
                        Spacer()
                        Button(narrow ? "Check revision" : "Check full text", systemImage: "text.alignleft") {
                            mode.wrappedValue = .revision
                        }.buttonStyle(.borderedProminent)
                    }.frame(minHeight: 30)
                } else {
                    finish
                }
            }
            .onChange(of: narrow) { _, small in if !small { originalOnly = false } }
        }
    }

    private var guide: String {
        if session.example {
            if session.kept.contains(3) {
                return "You kept the original deadline. Check the rest of the wording before copying."
            }
            return session.showValues
                ? "The deadline changed from “by Friday” to “after Friday.” Open Changes to fix it."
                : "Show values, then use Changes to fix the altered deadline in this example."
        }
        return session.showValues
            ? "Check names, amounts and timing in context. Clipboard managers may keep a copy."
            : "Show values to compare the restored details. Matching markers can still have the wrong meaning."
    }

    @ViewBuilder private var finish: some View {
        Text(guide)
            .font(.callout).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
        HStack {
            Toggle("I checked the wording and details", isOn: $session.checkedMeaning)
                .toggleStyle(.checkbox).disabled(!session.showValues)
            Spacer(minLength: 3)
            Button("Copy restored draft", systemImage: "doc.on.doc") { session.copyResult(in: model) }
                .buttonStyle(.borderedProminent).fixedSize().disabled(!session.canCopy)
        }.frame(minHeight: 30)
    }

    private func comparison(narrow: Bool) -> some View {
        ScrollView {
            HStack(alignment: .top, spacing: 15) {
                if !narrow || originalOnly {
                    passage("Original", parts: review.original, original: true)
                }
                if !narrow || !originalOnly {
                    passage("Your revision", parts: review.combining(keepOriginal: session.kept), original: false)
                }
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 4)
        }
    }

    private func passage(_ title: String, parts: [DraftExchange.Part], original: Bool) -> some View {
        let count = review.changes.count - session.kept.count
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(title).font(.system(size: 15, weight: .semibold))
                Spacer()
                if original { InfoTag("Local", symbol: "lock", color: .tide) }
                else if !review.changes.isEmpty {
                    Button { session.showChanges = true } label: {
                        InfoTag(count == 1 ? "1 edit" : "\(count) edits", symbol: "pencil", color: .brand)
                    }.buttonStyle(.plain).help("Choose which changes to keep")
                } else { InfoTag("Unchanged", color: .mutedInk) }
            }
            Divider()
            Text(styled(parts, original: original)).font(.system(size: 15)).lineSpacing(6)
                .fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .topLeading).panel()
    }

    private func styled(_ parts: [DraftExchange.Part], original: Bool) -> AttributedString {
        let edits = Dictionary(uniqueKeysWithValues: review.changes.map { ($0.id, $0.wording) })
        var output = AttributedString("")
        for (index, part) in parts.enumerated() {
            if part.index != nil { output += marker(part) }
            else if let wording = edits[index / 2], !session.kept.contains(index / 2) {
                output += highlighted(wording, original: original)
            } else { output += AttributedString(part.text) }
        }
        return output
    }

    private func marker(_ part: DraftExchange.Part) -> AttributedString {
        var value = AttributedString(session.showValues ? part.text : part.placeholder)
        value.foregroundColor = .tide
        value.backgroundColor = Color.tide.opacity(0.12)
        value.inlinePresentationIntent = .stronglyEmphasized
        return value
    }

    private func highlighted(_ wording: DraftWording, original: Bool) -> AttributedString {
        var output = AttributedString("")
        let color: Color = original ? .amber : .brand
        for span in original ? wording.before : wording.after {
            var text = AttributedString(span.text)
            if span.changed {
                text.foregroundColor = color
                text.underlineStyle = Text.LineStyle(pattern: .solid, color: color.opacity(0.48))
            }
            output += text
        }
        return output
    }

    @ViewBuilder private func edits(narrow: Bool) -> some View {
        if review.changes.isEmpty {
            EmptyPanel("The wording is unchanged", symbol: "equal.circle",
                       message: "Compare the full text before copying it.").panel()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 13) {
                    ForEach(Array(review.changes.enumerated()), id: \.element.id) { index, change in
                        VStack(alignment: .leading, spacing: 11) {
                            HStack {
                                Text("Passage \(index + 1)").font(.system(size: 13.5, weight: .semibold)).monospacedDigit()
                                Spacer()
                                if session.kept.contains(change.id) {
                                    InfoTag("Original kept", symbol: "checkmark", color: .tide, dense: true)
                                }
                            }
                            let layout = narrow ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                                                : AnyLayout(HStackLayout(alignment: .top, spacing: 11))
                            layout {
                                choice(change, original: true)
                                choice(change, original: false)
                            }
                        }.panel(padding: 15)
                    }
                }.padding(.bottom, 4)
            }
        }
    }

    private func context(_ change: DraftExchange.Review.Change, original: Bool) -> AttributedString {
        let position = change.id * 2
        var result = AttributedString("")
        if position > 0 { result += marker(review.original[position - 1]) }
        result += highlighted(change.wording, original: original)
        if position + 1 < review.original.count { result += marker(review.original[position + 1]) }
        return result
    }

    private func choice(_ change: DraftExchange.Review.Change, original: Bool) -> some View {
        let active = original == session.kept.contains(change.id)
        let title = original ? "Original" : "Revision"
        return Button {
            session.chooseOriginal(change.id, keep: original)
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Label(title, systemImage: active ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(active ? Color.brand : .mutedInk)
                Text(context(change, original: original))
                    .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true).lineSpacing(3)
            }.padding(11).frame(maxWidth: .infinity, alignment: .leading)
                .background(active ? Color.brand.opacity(0.06) : Color.canvas, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(active ? Color.brand.opacity(0.48) : Color.line))
                .contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(active ? .isSelected : [])
    }
}
