import SwiftUI
import DaymarkCore

/// The horizontal scale spans the entire goal, so a new goal cannot look
/// complete simply because its latest observation is on the right edge.
struct GoalTrace: View {
    let progress: GoalProgress
    var compact = false
    var highlighted: Int?
    var choose: ((Int) -> Void)?

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let count = max(1, progress.period)
            let samples = progress.series
            let dx = size.width / CGFloat(count)
            Canvas { context, size in
                let top: CGFloat = 6, bottom = size.height - 6
                let height = bottom - top
                func line(_ from: CGPoint, _ to: CGPoint, color: Color, style: StrokeStyle) {
                    var path = Path()
                    path.move(to: from)
                    path.addLine(to: to)
                    context.stroke(path, with: .color(color), style: style)
                }
                func point(_ index: Int) -> CGPoint {
                    let sample = samples[index]
                    return CGPoint(x: CGFloat(index + 1) * dx, y: bottom - height * sample.fraction)
                }
                for i in 0...2 {
                    let y = top + height * CGFloat(i) / 2
                    line(CGPoint(x: 0, y: y), CGPoint(x: size.width, y: y), color: .mutedInk.opacity(0.14),
                         style: StrokeStyle(lineWidth: 0.7))
                }
                line(CGPoint(x: 0,y: bottom), CGPoint(x: size.width,y: top), color: .mutedInk.opacity(0.65),
                     style: StrokeStyle(lineWidth: 1.1, dash: [4,4]))
                guard let last = samples.indices.last, progress.ratio != nil else { return }
                var plot = Path()
                plot.move(to: CGPoint(x: 0, y: bottom))
                for i in samples.indices { plot.addLine(to: point(i)) }
                var area = plot
                area.addLine(to: CGPoint(x: point(last).x, y: bottom))
                area.closeSubpath()
                let hue: Color = progress.state == .achieved ? .good : .iris
                context.fill(area, with: .linearGradient(Gradient(colors: [hue.opacity(0.32), hue.opacity(0.02)]),
                                                        startPoint: .zero, endPoint: CGPoint(x: 0, y: bottom)))
                context.stroke(plot, with: .color(hue), style: StrokeStyle(lineWidth: compact ? 1.8 : 2.5,
                                                                          lineCap: .round, lineJoin: .round))
                let chosen = min(last, max(0, highlighted ?? last))
                let mark = point(chosen)
                if !compact {
                    line(CGPoint(x: mark.x, y: top), CGPoint(x: mark.x, y: bottom),
                         color: hue.opacity(0.38), style: StrokeStyle(lineWidth: 1))
                }
                let r: CGFloat = compact ? 3 : 4.5
                context.fill(Path(ellipseIn: CGRect(x: mark.x-r-2, y: mark.y-r-2, width: r * 2+4, height: r * 2+4)),
                             with: .color(.paper))
                context.fill(Path(ellipseIn: CGRect(x: mark.x-r, y: mark.y-r, width: r * 2, height: r * 2)), with: .color(hue))
            }
            .contentShape(Rectangle())
            .overlay {
                if let choose, !samples.isEmpty {
                    Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        choose(min(samples.count-1, max(0, Int((value.location.x / max(dx, 0.001)).rounded())-1)))
                    })
                    .accessibilityLabel("Daily progress")
                    .accessibilityValue(progress.percent)
                    .accessibilityAdjustableAction { direction in
                        let index = highlighted ?? samples.count-1
                        choose(max(0, min(samples.count-1, index + (direction == .increment ? 1 : -1))))
                    }
                }
            }
        }.padding(.horizontal, 4)
    }
}

struct GoalChart: View {
    let progress: GoalProgress
    @Binding var index: Int?
    private var selection: Int { min(max(0, index ?? progress.series.count - 1), max(0,progress.series.count - 1)) }
    private var selected: GoalProgress.Sample? { progress.series.isEmpty ? nil : progress.series[selection] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                Label("Progress", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
                if let sample = selected {
                    Spacer()
                    IconButton("Previous day", "chevron.left") { index = max(0, selection - 1) }.disabled(selection == 0)
                    Button {
                        index = nil
                    } label: {
                        HStack(spacing: 8) {
                            Text(sample.id, format: .dateTime.month().day())
                            Text(GoalProgress.percentage(sample.fraction)).fontWeight(.semibold).foregroundStyle(.iris)
                        }.monospacedDigit().fixedSize()
                    }.buttonStyle(.plain).help("Return to the latest reading")
                    IconButton("Next day", "chevron.right") { index = min(progress.series.count-1,selection+1) }
                        .disabled(selection == progress.series.count-1)
                }
            }
            GoalTrace(progress: progress, highlighted: index) { value in
                index = value == progress.series.count-1 ? nil : value
            }.frame(height: 102)
            HStack(spacing: 12) {
                Text(progress.goal.start, format: .dateTime.month().day())
                Spacer()
                Label("Actual", systemImage: "circle.fill").foregroundStyle(.iris)
                Label("Even pace", systemImage: "line.diagonal")
                Spacer()
                Text(progress.goal.end, format: .dateTime.month().day())
            }.font(.caption).foregroundStyle(.mutedInk)
            if let sample = selected, index != nil {
                let columns = GoalColumns(progress)
                Divider()
                HStack {
                    Text(sample.id, format: .dateTime.weekday(.wide).month().day()).fontWeight(.medium)
                    Spacer()
                    Button("Show latest") { index = nil }
                }
                ForEach(progress.readings) { reading in
                    if reading.values.indices.contains(selection) {
                        HStack {
                            Image(systemName: reading.target.source.symbol).foregroundStyle(reading.target.source.color)
                                .frame(width: 20)
                            Text(reading.target.name).lineLimit(1).help(reading.target.name)
                            Spacer()
                            columns.value(reading.values[selection], for: reading.target)
                        }.font(.callout)
                    }
                }
            }
        }.panel()
    }
}
