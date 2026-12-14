import SwiftUI
import DaymarkCore

struct MemoryIntervalChart: View {
    let value: MemoryIntervals
    @Binding var offset: Int
    private var span: MemoryIntervals.Span { value.spans[offset] }
    private var range: TimeInterval { value.end.timeIntervalSince(value.start) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(value.anchor.subject.name).font(.headline).lineLimit(2).help(value.anchor.subject.name)
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                Text(value.anchor.predicate.label).font(.callout.weight(.medium)).lineLimit(2)
                Spacer(minLength: 4)
                Text(value.rows.count == 1 ? "1 claim" : "\(value.rows.count) claims")
                    .monospacedDigit().foregroundStyle(.mutedInk).font(.callout).fixedSize()
            }
            GeometryReader { proxy in
                let width = proxy.size.width
                let center = (span.start.timeIntervalSince(value.start) + span.seconds / 2) / range
                ZStack(alignment: .topLeading) {
                    Canvas { context, size in
                        for (index, item) in value.spans.enumerated() {
                            let x = width * item.start.timeIntervalSince(value.start) / range
                            let w = width * item.seconds / range
                            let rect = CGRect(x: x, y: 0, width: w, height: 26)
                            let fill = item.coverage.tint.opacity(item.coverage == .gap ? 0.13 : index == offset ? 1 : 0.72)
                            context.fill(Path(rect), with: .color(fill))
                            if w > 22 {
                                let icon = Image(systemName: item.coverage.symbol)
                                let ink: Color = item.coverage == .gap ? .mutedInk : .canvas
                                context.draw(Text(icon).font(.caption.bold()).foregroundColor(ink),
                                             at: CGPoint(x: x + w / 2, y: 13))
                            }
                            if w > 2 {
                                context.fill(Path(CGRect(x: x, y: 0, width: 1, height: 26)), with: .color(.canvas))
                            }
                        }
                    }.frame(height: 26).clipShape(RoundedRectangle(cornerRadius: 6))
                    Image(systemName: "arrowtriangle.up.fill").font(.system(size: 10))
                        .foregroundStyle(.ink).position(x: max(5, min(width - 5, width * center)), y: 33)
                }
                .contentShape(Rectangle())
                .onTapGesture { point in
                    let fraction = min(1, max(0, point.x / max(1, width)))
                    let when = value.start.addingTimeInterval(fraction * range)
                    offset = value.spans.firstIndex { when < $0.end } ?? (value.spans.count - 1)
                }
            }
            .frame(height: 39)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Periods by duration")
            .accessibilityValue("\(offset + 1) of \(value.spans.count), \(span.coverage.label)")
            .accessibilityAdjustableAction { direction in
                if direction == .increment { offset = min(value.spans.count - 1, offset + 1) }
                if direction == .decrement { offset = max(0, offset - 1) }
            }
            HStack(spacing: 0) {
                total(.covered)
                total(.overlap)
                total(.conflict)
                total(.gap)
            }
        }.panel(padding: 14)
    }

    private func total(_ kind: MemoryIntervals.Coverage) -> some View {
        let seconds = value.duration(of: kind)
        return VStack(alignment: .leading, spacing: 4) {
            Label(kind.label, systemImage: kind.symbol).foregroundStyle(kind.tint).font(.callout.weight(.medium))
            Text(seconds == 0 ? "—" : duration(seconds)).monospacedDigit().font(.callout)
                .help("\(Int(seconds).formatted()) seconds")
        }.frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
    }

    private func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds],
                                                    width: .abbreviated, maximumUnitCount: 2))
    }
}

struct MemoryIntervalDetail: View {
    let value: MemoryIntervals
    let span: MemoryIntervals.Span
    let open: (MemoryFact) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            InfoTag(span.coverage.label, symbol: span.coverage.symbol, color: span.coverage.tint)
            HStack {
                Text(clock(span.start))
                Image(systemName: "arrow.right").foregroundStyle(.mutedInk)
                Text(clock(span.end))
            }.monospacedDigit().font(.callout.weight(.medium)).help("Local times. The end is exclusive.")
            if span.members.isEmpty {
                Text("No matching claim covers this period.").font(.callout).foregroundStyle(.mutedInk)
            }
            ForEach(span.members, id: \.self) { index in
                Divider()
                let row = value.rows[index]
                Button {
                    open(row.fact)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(row.fact.statement).fontWeight(.medium)
                                .multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                            TagFlow {
                                InfoTag(row.fact.trust.label, color: row.fact.trust.tint)
                                if span.disputed.contains(index) { InfoTag("Disputed", color: .coral) }
                                if row.id == value.anchor.id { InfoTag("Selected claim", color: .memoryInk) }
                            }
                            Text((row.usesRecordDate ? "First shown record   " : "Effective from   ") + clock(row.begins))
                                .foregroundStyle(.mutedInk).font(.callout).monospacedDigit()
                        }
                        Spacer(minLength: 1)
                        Text(row.fact.evidenceCount.formatted()).monospacedDigit().foregroundStyle(.memoryInk)
                            .frame(width: 48, alignment: .trailing)
                            .accessibilityLabel("\(row.fact.evidenceCount) citations")
                        Image(systemName: "doc.text.magnifyingglass").foregroundStyle(.memoryInk)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain).help("See effective dates and all sources")
            }
        }.panel(padding: 14)
    }

    private func clock(_ date: Date) -> String {
        date.formatted(.dateTime.year().month(.abbreviated).day().hour().minute().second().timeZone(.specificName(.short)))
    }
}
