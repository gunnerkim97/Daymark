import SwiftUI
import DaymarkCore

struct CanvasCardFacts: View {
    let record: CanvasRecord
    let color: Color
    var body: some View {
        HStack(spacing: 5) {
            switch record.id.kind {
            case .task:
                InfoTag(record.status, color: record.completed == true ? .good : color, dense: true)
                    .fixedSize()
                if let minutes = record.minutes {
                    InfoTag(Display.minutes(minutes), symbol: "clock", color: .mutedInk, dense: true)
                        .fixedSize()
                }
                if let count = record.count, let total = record.total {
                    Text("\(count)/\(total)").font(.caption).lineLimit(1).foregroundStyle(.mutedInk).monospacedDigit()
                } else if let day = record.date {
                    date(day)
                }
            case .project:
                InfoTag(record.status, color: color, dense: true)
                if let count = record.count, let total = record.total {
                    InfoTag("\(count) of \(total)", symbol: "flag", color: .mutedInk, dense: true)
                }
            case .note:
                if let topic = record.topic, !topic.isEmpty {
                    InfoTag(topic, symbol: "number", color: color, dense: true)
                } else {
                    InfoTag(record.status, color: color, dense: true)
                }
                if let day = record.date { date(day) }
            case .question:
                if let count = record.count, let total = record.total {
                    InfoTag("\(count) of \(total) reviewed", symbol: "book", color: color, dense: true)
                }
                if record.status == "Answer saved" {
                    Image(systemName: "checkmark.seal").foregroundStyle(.good)
                        .help("Answer saved").accessibilityLabel("Answer saved")
                }
            default: EmptyView()
            }
        }
        .monospacedDigit()
    }

    private func date(_ day: Date) -> some View {
        Text(day, format: .dateTime.month(.abbreviated).day())
            .foregroundStyle(.mutedInk).font(.caption).lineLimit(1).fixedSize()
    }
}

struct CanvasCardTile: View {
    let data: CanvasCardData
    let selected: Bool
    let accented: Bool
    let hovering: Bool
    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let paper: Color = data.card.reference == nil ? data.card.ink.paper : .paper
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: data.symbol)
                    .font(.system(size: 12, weight: .medium))
                Text(data.kind).font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 2)
                if !data.unavailable {
                    Image(systemName: data.card.reference == nil ? "pencil" : "arrow.up.right")
                        .font(.system(size: 11, weight: .medium)).opacity(hovering ? 1.0 : 0.72)
                }
            }
            .foregroundStyle(data.color)
            .padding(.bottom, 8)
            Text(verbatim: data.title)
                .font(.system(size: data.card.reference == nil ? 15 : 14, weight: .medium))
                .lineLimit(data.card.reference == nil ? 3 : 2).multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(.ink)
            Spacer(minLength: 3)
            if let record = data.record {
                CanvasCardFacts(record: record, color: data.color)
            } else if data.unavailable {
                Text(data.disabled ? "Enable in Modules" : "Check the original item")
                    .font(.caption).foregroundStyle(.mutedInk)
            }
        }
        .padding(.horizontal, 15).padding(.vertical, 13)
        .frame(width: CGFloat(CanvasBoard.width), height: CGFloat(CanvasBoard.height), alignment: .topLeading)
        .background(paper, in: shape)
        .overlay(shape.strokeBorder(stroke, lineWidth: selected || accented ? 2 : 1))
        .shadow(color: .black.opacity(selected ? 0.095 : 0.045), radius: selected ? 8 : 4, y: 2)
        .contentShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .help(data.title)
    }
    private var stroke: Color {
        if selected { return .brand }
        if accented { return .tide }
        if hovering { return data.color.opacity(0.63) }
        return data.card.reference == nil ? data.color.opacity(0.20) : .line
    }
}

/// Preserve an actual readable point size when a compact window fits a
/// whole board. Lower-priority facts return as the person zooms in.
struct CanvasSmallTile: View {
    let data: CanvasCardData
    let size: CGSize
    let selected: Bool
    let accented: Bool
    let hovering: Bool
    var body: some View {
        let paper: Color = data.card.reference == nil ? data.card.ink.paper : .paper
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        let line: Color = selected ? .brand : accented ? .tide :
            (hovering ? data.color.opacity(0.65) : data.color.opacity(0.2))
        let compact = size.height < 64
        return VStack(alignment: .leading, spacing: compact ? 3 : 5) {
            HStack(spacing: 4) {
                Image(systemName: data.symbol)
                Text(data.card.reference == nil ? "Sticky" : data.kind).lineLimit(1)
                Spacer(minLength: 1)
                if !data.unavailable {
                    Image(systemName: data.card.reference == nil ? "pencil" : "arrow.up.right")
                }
            }.font(.system(size: compact ? 10 : 11, weight: .semibold)).foregroundStyle(data.color)
            Text(verbatim: data.title).font(.system(size: compact ? 11 : 12, weight: .medium))
                .lineLimit(size.height >= 82 ? 3 : 2).multilineTextAlignment(.leading)
        }
        .padding(compact ? 7 : 9).frame(width: size.width, height: size.height, alignment: .topLeading)
        .background(paper, in: shape)
        .overlay(shape.strokeBorder(line, lineWidth: selected || accented ? 2 : 1))
        .shadow(color: .black.opacity(0.045), radius: 3, y: 2)
        .accessibilityElement(children: .combine).accessibilityAddTraits(selected ? [.isSelected,.isButton] : .isButton)
        .help(data.title)
    }
}
