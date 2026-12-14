import SwiftUI
import DaymarkCore

/// Small pieces of categorical information. Quantities and times generally
/// belong in a fixed aligned column, separate from the tags.
struct InfoTag: View {
    let text: String
    let symbol: String?
    let color: Color
    var dense: Bool
    init(_ text: String, symbol: String? = nil, color: Color = .brand, dense: Bool = false) {
        self.text = text; self.symbol = symbol; self.color = color; self.dense = dense
    }
    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).imageScale(.small) }
            Text(verbatim: text).lineLimit(1)
        }.font(.system(size: dense ? 11.5 : 12, weight: .medium))
            .foregroundStyle(color)
            .padding(.horizontal, dense ? 6 : 8).padding(.vertical, dense ? 2 : 4)
            .background(color.opacity(0.1), in: RoundedRectangle(cornerRadius: dense ? 5 : 7, style: .continuous))
            .accessibilityElement(children: .combine)
            .help(text)
    }
}

/// Wrap at a semantic boundary. An unusually long label is measured a second
/// time with the available line width and does not push its neighbors offscreen.
struct TagFlow: Layout {
    var gap: CGFloat = 6
    private func plan(_ width: CGFloat, items: Subviews) -> ([CGRect], CGSize) {
        var x: CGFloat = 0, y: CGFloat = 0, height: CGFloat = 0, maxX: CGFloat = 0
        var frames = [CGRect]()
        var rowStart = 0
        func centerRow() {
            // A compact tag, a plain label and a button can have different
            // heights. Share a center on each row without moving later rows.
            for i in rowStart..<frames.count {
                let offset = (height - frames[i].height) / 2
                frames[i].origin.y += offset
            }
            rowStart = frames.count
        }
        for item in items {
            var size = item.sizeThatFits(.unspecified)
            if size.width > width { size = item.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0 && x + size.width > width {
                centerRow()
                y += height + gap
                height = 0
                x = 0
            }
            frames.append(CGRect(x: x, y: y, width: min(width, size.width), height: size.height))
            maxX = max(maxX, x + size.width)
            height = max(height, size.height)
            x += size.width + gap
        }
        centerRow()
        return (frames, CGSize(width: min(width, maxX), height: y + height))
    }
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        plan(proposal.width ?? .greatestFiniteMagnitude, items: subviews).1
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = plan(bounds.width, items: subviews).0
        for (view, frame) in zip(subviews, frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), anchor: .topLeading,
                       proposal: ProposedViewSize(frame.size))
        }
    }
}

struct Fact: View {
    let label: String
    let value: String
    let symbol: String
    var color: Color = .mutedInk
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(label, systemImage: symbol).font(.system(size: 11.5, weight: .medium)).foregroundStyle(color)
            Text(value).font(.system(size: 13.5, weight: .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

extension WorkItem {
    var priorityName: String { ["None", "Low", "Medium", "High"][min(3, max(0, priority))] }
    var priorityTint: Color { priority >= 3 ? .coral : priority == 2 ? .amber : .brand }
}
