import DaymarkCore
import SwiftUI

struct ReturnDiagram: View {
    let first: Date
    let left: Date
    let ready: Date
    let latest: Date
    let second: Date
    let finish: Date
    var compact: Bool

    init(_ pair: ReturnPair, compact: Bool = false) {
        first = pair.launch.start
        left = pair.launch.end
        ready = pair.ready
        latest = pair.latest
        second = pair.check.start
        finish = pair.check.end
        self.compact = compact
    }

    init(_ window: ReturnWindow, compact: Bool = false) {
        first = window.launch.start
        left = window.launch.end
        ready = window.ready
        latest = window.latest
        second = window.check.start
        finish = window.check.end
        self.compact = compact
    }

    var body: some View {
        Canvas { context, size in
            let right = max(latest, finish)
            let total = max(1, right.timeIntervalSince(first))
            let y = compact ? 10.0 : 19.0
            let height = compact ? 13.0 : 22.0
            let toleranceY = size.height - 5
            let rail = Color.mutedInk.opacity(0.68)
            let accent: Color = second < ready || second > latest ? .amber : .returnInk
            func x(_ date: Date) -> CGFloat {
                4 + (size.width - 8) * min(1, max(0, date.timeIntervalSince(first) / total))
            }
            func line(_ a: CGFloat, _ b: CGFloat, _ color: Color, at y: CGFloat, width: CGFloat = 1, dashed: Bool = false) {
                var path = Path()
                path.move(to: CGPoint(x: a, y: y))
                path.addLine(to: CGPoint(x: b, y: y))
                context.stroke(path, with: .color(color),
                               style: StrokeStyle(lineWidth: width, lineCap: .round, dash: dashed ? [4, 5] : []))
            }
            func visit(_ a: Date, _ b: Date, color: Color) {
                let width = max(1, x(b) - x(a))
                let frame = CGRect(x: x(a), y: y - height / 2, width: width, height: height)
                context.fill(Path(roundedRect: frame, cornerRadius: min(5, width / 2)), with: .color(color))
            }
            line(x(first), x(right), .line, at: y)
            line(x(left), x(second), rail, at: y, width: 1.6, dashed: true)
            visit(first, left, color: .tide)
            visit(second, finish, color: accent)
            // This band is a range of *start* times. It can end before the
            // final visit finishes. A zero-width window is one point.
            line(x(ready), x(latest), .returnInk.opacity(0.48), at: toleranceY, width: 4)
            for date in [ready, latest] {
                let dot = CGRect(x: x(date) - 3.5, y: toleranceY - 3.5, width: 7, height: 7)
                context.fill(Path(ellipseIn: dot), with: .color(.returnInk))
            }
            let selected = x(second)
            var triangle = Path()
            triangle.move(to: .init(x: selected - 4, y: toleranceY - 10))
            triangle.addLine(to: .init(x: selected + 4, y: toleranceY - 10))
            triangle.addLine(to: .init(x: selected, y: toleranceY - 4))
            triangle.closeSubpath()
            context.fill(triangle, with: .color(accent))
        }
        .frame(height: compact ? 35 : 52)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Two visits")
        .accessibilityValue(summary)
    }

    private var summary: String {
        func stamp(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .standard) }
        return "First visit \(stamp(first)) to \(stamp(left)). Return between \(stamp(ready)) and \(stamp(latest)). " +
               "Second visit \(stamp(second)) to \(stamp(finish))."
    }
}

struct ReturnLegend: View {
    let outside: Bool

    var body: some View {
        HStack(spacing: 15) {
            Label("First visit", systemImage: "square.fill").foregroundStyle(.tide)
            HStack(spacing: 5) {
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { _ in Capsule().frame(width: 4, height: 1.6) }
                }.accessibilityHidden(true)
                Text("Between visits")
            }.foregroundStyle(.mutedInk)
            Label("Return", systemImage: "square.fill").foregroundStyle(outside ? Color.amber : .returnInk)
            HStack(spacing: 5) {
                HStack(spacing: -1) {
                    Circle().frame(width: 6, height: 6)
                    Capsule().opacity(0.48).frame(width: 10, height: 3)
                    Circle().frame(width: 6, height: 6)
                }.accessibilityHidden(true).foregroundStyle(.returnInk)
                Text("Start window").foregroundStyle(.mutedInk)
            }
        }.font(.caption)
    }
}

struct ReturnAllowance: View {
    let margin: ReturnFlexibility

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            allowance("Can finish early by", margin.early)
            Divider()
            allowance("Can finish late by", margin.late)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func allowance(_ label: String, _ seconds: TimeInterval) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(.mutedInk)
            Text(Display.minutes(Int(seconds / 60))).fontWeight(.semibold).monospacedDigit()
                .foregroundStyle(seconds == 0 ? Color.amber : .ink)
        }.frame(maxWidth: .infinity, alignment: .leading).accessibilityElement(children: .combine)
    }
}

struct ReturnMeasurements: View {
    let first: Date
    let ready: Date
    let latest: Date
    let booked: Date
    var reported = false

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            mark(reported ? "Ready at" : "Ready estimate", time: ready)
            Divider()
            mark("Latest start", time: latest)
            Divider()
            mark("Return", time: booked, color: booked < ready || booked > latest ? .amber : .returnInk)
        }.fixedSize(horizontal: false, vertical: true)
    }

    private func mark(_ label: String, time: Date, color: Color = .ink) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.callout).foregroundStyle(.mutedInk)
            Text(ReturnText.time(time, seconds: true)).monospacedDigit()
                .font(.system(size: 20, weight: .semibold)).foregroundStyle(color)
            if !Calendar.current.isDate(first, inSameDayAs: time) {
                Text(ReturnText.day(time)).font(.caption).foregroundStyle(.mutedInk)
            }
        }.lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
    }
}
