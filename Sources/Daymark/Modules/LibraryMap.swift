import SwiftUI
import DaymarkCore

extension LibraryConnection {
    var symbol: String {
        switch kind {
        case .link: return "arrow.up.right"
        case .reference: return "text.quote"
        case .backlink, .mentionedBy: return "arrow.down.left"
        case .reciprocal: return "arrow.left.arrow.right"
        case .sharedTag: return "tag"
        case .sharedTask: return "checkmark.circle"
        }
    }
    var tint: Color { isSuggestion ? .mutedInk : .tide }
    var caption: String {
        switch kind {
        case .link: return "Linked"
        case .reference: return "In text"
        case .backlink, .mentionedBy: return "Links here"
        case .reciprocal: return "Two-way"
        case .sharedTag: return "Same tag"
        case .sharedTask: return "Same task"
        }
    }
}

struct LibraryMap: View {
    let root: Note
    let connections: [LibraryConnection]
    let open: (UUID) -> Void
    let read: () -> Void
    @State private var page = 0
    private let capacity = 6

    var body: some View {
        let pages = max(1, (connections.count + capacity - 1) / capacity)
        let current = min(page, pages - 1)
        let visible = Array(connections.dropFirst(current * capacity).prefix(capacity))
        VStack(spacing: 6) {
            GeometryReader { geometry in
                let size = geometry.size
                let width = min(184, (size.width - 62) / 3)
                let middle = CGPoint(x: size.width / 2, y: size.height / 2)
                let positions = layout(visible.count, size: size, width: width)

                Canvas { context, _ in
                    for (index, point) in positions.enumerated() {
                        let suggested = visible[index].isSuggestion
                        var path = Path()
                        path.move(to: middle)
                        let x = (point.x + middle.x) / 2
                        path.addCurve(to: point, control1: CGPoint(x: x, y: middle.y),
                                      control2: CGPoint(x: x, y: point.y))
                        context.stroke(path, with: .color(visible[index].tint.opacity(0.55)),
                                       style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: suggested ? [4, 4] : []))
                    }
                }.allowsHitTesting(false).accessibilityHidden(true)

                Button(action: read) {
                    VStack(spacing: 5) {
                        Image(systemName: "doc.text").font(.system(size: 16, weight: .medium))
                        Text(root.title).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                    }
                    .multilineTextAlignment(.center)
                    .frame(width: max(10, width - 16), height: 67).padding(8)
                    .background(.paper, in: RoundedRectangle(cornerRadius: 13))
                    .background(.tide.opacity(0.08), in: RoundedRectangle(cornerRadius: 13).inset(by: -6))
                    .overlay(RoundedRectangle(cornerRadius: 13).stroke(.tide.opacity(0.62), lineWidth: 1.5))
                    .foregroundStyle(.tide)
                }
                .buttonStyle(.plain).help("Read \(root.title)")
                .accessibilityLabel("Read \(root.title)")
                .position(middle)

                ForEach(Array(visible.enumerated()), id: \.element.id) { offset, connection in
                    Button { open(connection.id) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Label(connection.caption, systemImage: connection.symbol)
                                .font(.system(size: 11, weight: .medium)).foregroundStyle(connection.tint)
                                .lineLimit(1)
                            Text(connection.title).font(.system(size: 13, weight: .medium)).lineLimit(2)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(width: max(10, width - 20), height: 48, alignment: .leading).padding(10)
                        .background(.paper, in: RoundedRectangle(cornerRadius: 11))
                        .overlay(RoundedRectangle(cornerRadius: 11).stroke(.line, lineWidth: 1))
                        .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
                    }
                    .buttonStyle(.plain).position(positions[offset])
                    .help("\(connection.reason)\n\(connection.title)")
                    .accessibilityLabel("\(connection.title), \(connection.reason)")
                }
            }
            .padding(.horizontal, 8).frame(height: 264)
            .background(.canvas, in: RoundedRectangle(cornerRadius: 15))

            HStack(spacing: 12) {
                key(dashed: false, label: "Linked")
                key(dashed: true, label: "Suggested")
                Spacer(minLength: 0)
                if pages > 1 {
                    IconButton("Previous connections", "chevron.left") { page = current - 1 }
                        .disabled(current == 0)
                    Text("\(current + 1) of \(pages)").monospacedDigit()
                    IconButton("Next connections", "chevron.right") { page = current + 1 }
                        .disabled(current + 1 >= pages)
                }
            }
            .font(.system(size: 12)).foregroundStyle(.mutedInk).frame(minHeight: 28)
        }
    }

    private func key(dashed: Bool, label: String) -> some View {
        HStack(spacing: 5) {
            Path { path in
                path.move(to: .init(x: 0, y: 3))
                path.addLine(to: .init(x: 19, y: 3))
            }
            .stroke(dashed ? Color.mutedInk : .tide,
                    style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: dashed ? [4, 4] : []))
            .frame(width: 19, height: 6)
            Text(label)
        }
    }

    /// Fixed slots keep labels distinct when the graph is dense or a title wraps.
    private func layout(_ count: Int, size: CGSize, width: CGFloat) -> [CGPoint] {
        (0..<count).map { offset in
            let left = offset.isMultiple(of: 2)
            let sideCount = left ? (count + 1) / 2 : count / 2
            let y = size.height * (CGFloat(offset / 2) + 0.5) / CGFloat(sideCount)
            return CGPoint(x: left ? width / 2 : size.width - width / 2, y: y)
        }
    }
}

/// A short branch attached to the most recent note shows real local relationships.
/// With no connections, the lower rows show other recent notes without a joining line.
struct LibraryWidget: View {
    @EnvironmentObject private var model: Workspace
    @State private var draft: LibraryDraft?

    var body: some View {
        let index = model.libraryIndex
        VStack(alignment: .leading, spacing: 0) {
            if let note = index.notes.first {
                let connections = index.related(to: note.id, limit: 2)
                Button { model.go(.library, id: note.id) } label: {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: note.meeting != nil ? "person.2" : note.sourceURL == nil ? "doc.text" : "globe")
                            .font(.system(size: 15, weight: .medium)).foregroundStyle(.tide)
                            .frame(width: 30, height: 30)
                            .background(.tide.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
                        VStack(alignment: .leading, spacing: 3) {
                            Text(note.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            if let meeting = note.meeting {
                                HStack(spacing: 7) {
                                    Text(meeting.day.formatted(.dateTime.month(.abbreviated).day()))
                                        .font(.callout).foregroundStyle(.mutedInk)
                                    if !meeting.actions.isEmpty {
                                        InfoTag(meeting.actions.count == 1 ? "1 action" : "\(meeting.actions.count) actions",
                                                color: .tide, dense: true)
                                    } else {
                                        InfoTag("Meeting", color: .tide, dense: true)
                                    }
                                }
                            } else {
                                Text(note.libraryPreview())
                                    .font(.system(size: 12)).foregroundStyle(.mutedInk)
                                    .multilineTextAlignment(.leading).lineLimit(2)
                            }
                        }
                        Spacer(minLength: 0)
                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(note.title)
                .frame(height: 55, alignment: .top)

                if connections.isEmpty {
                    ForEach(index.notes.dropFirst().prefix(2)) { other in
                        row(id: other.id, title: other.title, reason: other.updatedAt.formatted(date: .abbreviated, time: .omitted),
                            symbol: other.sourceURL == nil ? "doc.text" : "globe")
                    }
                } else {
                    VStack(spacing: 0) {
                        ForEach(connections) { connection in
                            row(id: connection.id, title: connection.title, reason: connection.reason,
                                symbol: connection.symbol, linked: true)
                        }
                    }
                    .background {
                        Canvas { context, size in
                            for (index, edge) in connections.enumerated() {
                                let y = CGFloat(index) * 45 + 22.5
                                var path = Path()
                                path.move(to: CGPoint(x: 15, y: -16))
                                path.addLine(to: CGPoint(x: 15, y: y - 8))
                                path.addQuadCurve(to: CGPoint(x: 23, y: y), control: CGPoint(x: 15, y: y))
                                path.addLine(to: CGPoint(x: 28, y: y))
                                context.stroke(path, with: .color(edge.tint.opacity(0.42)),
                                               style: StrokeStyle(lineWidth: 1.25, dash: edge.isSuggestion ? [3, 3] : []))
                            }
                        }.allowsHitTesting(false)
                    }
                }
            } else {
                EmptyPanel("Start your library", symbol: "books.vertical", message: "Keep a thought, source or decision close to your work.")
            }
            Spacer(minLength: 5)
            HStack {
                Button("New note", systemImage: "square.and.pencil") { draft = LibraryDraft() }
                    .buttonStyle(.plain).foregroundStyle(.brand).frame(height: 28)
                Spacer()
                if !index.notes.isEmpty {
                    Text(index.notes.count == 1 ? "1 note" : "\(index.notes.count) notes")
                        .font(.system(size: 12)).foregroundStyle(.mutedInk)
                }
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .sheet(item: $draft) { draft in
            LibraryEditor(draft) { model.go(.library, id: $0) }.environmentObject(model)
        }
    }

    private func row(id: UUID, title: String, reason: String, symbol: String, linked: Bool = false) -> some View {
        Button { model.go(.library, id: id) } label: {
            HStack(spacing: 9) {
                Image(systemName: symbol).foregroundStyle(.tide).frame(width: linked ? 15 : 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                    Text(reason).font(.system(size: 12)).foregroundStyle(.mutedInk).lineLimit(1)
                }
                Spacer(minLength: 0)
            }.padding(.leading, linked ? 34 : 0).frame(height: 45).contentShape(Rectangle())
        }.buttonStyle(.plain).help("\(title)\n\(reason)")
    }
}

extension Note {
    func libraryPreview(query: String = "") -> String {
        guard !body.isEmpty else { return origin }
        if query.isEmpty, let meeting {
            if let action = meeting.actions.first { return action.title }
            for section in [meeting.decisions, meeting.agenda, meeting.discussion] {
                if let line = section.split(whereSeparator: \.isNewline).first { return String(line.prefix(200)) }
            }
            return meeting.day.formatted(date: .long, time: .omitted)
        }
        if query.isEmpty, let digest = displayDigest { return digest.summary }
        // Keep provenance fields in the reader. A dashboard preview of a
        // saved article should lead with the actual excerpt.
        let excerpt = readingItemID != nil && query.isEmpty ? String(body.prefix { !$0.isNewline }) : body
        let snippet = LibraryIndex.snippet(excerpt.isEmpty ? body : excerpt, query: query)
            .replacingOccurrences(of: "[[", with: "").replacingOccurrences(of: "]]", with: "")
        if let plain = try? AttributedString(markdown: snippet, options: .init(interpretedSyntax: .inlineOnly)) {
            return String(plain.characters)
        }
        return snippet
    }
}
