import SwiftUI
import DaymarkCore

/// A draft is owned by the parent editor so clicking Save while the insertion
/// point is still in the field includes the last tag.
struct TagInput: View {
    @Binding var tags: [String]
    @Binding var pending: String
    let candidates: [String]
    @State private var visible = false
    @FocusState private var focused: Bool

    static func includingDraft(_ tags: [String], _ pending: String) -> [String] {
        var known = Set(tags.map { $0.lowercased() })
        return tags + LibraryDocuments.tags(pending).filter { known.insert($0.lowercased()).inserted }
    }

    private var suggestions: [String] {
        var known = Set(tags.map { $0.lowercased() })
        let term = pending.trimmingCharacters(in: .whitespacesAndNewlines)
        return candidates.filter { candidate in
            (term.isEmpty || candidate.localizedCaseInsensitiveContains(term)) && known.insert(candidate.lowercased()).inserted
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    var body: some View {
        HStack(spacing: 6) {
            if !tags.isEmpty {
                ViewThatFits(in: .horizontal) {
                    chips(limit: 3)
                    chips(limit: 2)
                    chips(limit: 1)
                    more(tags.count)
                }.layoutPriority(1)
            }
            TextField("Add tag", text: $pending)
                .textFieldStyle(.plain).focused($focused)
                .frame(minWidth: 85, maxWidth: .infinity)
                .accessibilityLabel("Add tag").help("Use Return or a comma to add a tag")
                .onSubmit { commit() }
                .onChange(of: pending) { _, value in
                    if value.last == "," || value.last == "，" || value.contains(where: \.isNewline) { commit() }
                }
            if !pending.isEmpty {
                Button { commit() } label: { Image(systemName: "return").foregroundStyle(.brand) }
                    .buttonStyle(.plain).accessibilityLabel("Add tag")
            }
            IconButton("Browse tags", "tag") { visible = true }
        }.padding(.leading, 8).padding(.trailing, 2).padding(.vertical, 2)
            .background(.paper, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(focused ? Color.brand : .line).allowsHitTesting(false))
            .popover(isPresented: $visible) { picker }
    }

    private func chips(limit: Int) -> some View {
        HStack(spacing: 5) {
            ForEach(Array(tags.prefix(limit).enumerated()), id: \.offset) { index, value in
                chip(value, at: index)
            }
            if tags.count > limit { more(tags.count - limit) }
        }.fixedSize(horizontal: true, vertical: false)
    }

    private func more(_ count: Int) -> some View {
        Button { visible = true } label: { InfoTag("+\(count)", color: .tide).fixedSize() }
            .buttonStyle(.plain).accessibilityLabel("Show \(count) more tags")
    }

    private func chip(_ tag: String, at index: Int) -> some View {
        Button {
            guard tags.indices.contains(index), tags[index] == tag else { return }
            tags.remove(at: index)
        } label: {
            HStack(spacing: 5) {
                Text(tag).lineLimit(1).truncationMode(.middle).frame(maxWidth: 106).fixedSize(horizontal: true, vertical: false)
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold))
            }.font(.system(size: 12, weight: .medium)).foregroundStyle(.tide)
                .padding(.horizontal, 8).frame(height: 22)
                .background(.tide.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
        }.buttonStyle(.plain).help("Remove " + tag).accessibilityLabel("Remove " + tag)
    }

    private var picker: some View {
        let available = suggestions
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Tags").font(.headline)
                Spacer()
                Button("Done") { visible = false }.keyboardShortcut(.defaultAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if !tags.isEmpty {
                        TagFlow {
                            ForEach(Array(tags.enumerated()), id: \.offset) { index, tag in
                                chip(tag, at: index)
                            }
                        }
                        Divider()
                    }
                    if available.isEmpty {
                        Text(tags.isEmpty ? "Type a new tag in the field and press Return." : "No other matching tags.")
                            .fixedSize(horizontal: false, vertical: true).foregroundStyle(.mutedInk)
                    } else {
                        Text("Add an existing tag").font(.system(size: 12, weight: .medium)).foregroundStyle(.mutedInk)
                        TagFlow {
                            ForEach(available.prefix(150), id: \.self) { value in
                                Button {
                                    tags.append(value)
                                    if value.localizedCaseInsensitiveContains(pending) { pending = "" }
                                } label: { InfoTag(value, symbol: "plus", color: .mutedInk) }
                                .buttonStyle(.plain).accessibilityLabel("Add " + value)
                            }
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 185)
        }.frame(width: 320).padding(16)
    }
    private func commit() {
        tags = Self.includingDraft(tags, pending)
        pending = ""
        focused = true
    }
}
