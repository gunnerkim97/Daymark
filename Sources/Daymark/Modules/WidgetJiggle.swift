import SwiftUI
import DaymarkCore

/// Animate only the transform. The underlying timer, notes and other
/// live views keep their identity when selection or motion settings change.
struct WidgetJiggle: ViewModifier {
    let phase: Int
    let enabled: Bool

    func body(content: Content) -> some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !enabled)) { clock in
            let seconds = clock.date.timeIntervalSinceReferenceDate
            let sample = seconds * (18.0 + Double(phase % 5) * 0.65) + Double(phase) * 2.4
            let angle = enabled ? sin(sample) * 0.52 : 0
            content.rotationEffect(.degrees(angle))
                .offset(y: enabled ? cos(sample) * 0.65 : 0)
        }
    }
}

struct PlacementGuides: View {
    let grid: WidgetMosaic
    let offset: Double
    let viewHeight: Double

    var body: some View {
        Canvas { context, size in
            let pitch = WidgetMosaic.pitch
            let start = max(0, Int(offset / pitch) - 1)
            let end = min(Int(ceil(size.height / pitch)), Int(ceil((offset + viewHeight) / pitch)) + 1)
            guard end > start else { return }
            for row in start..<end {
                for column in 0..<grid.columns {
                    let rect = CGRect(x: Double(column) * (grid.unit + WidgetMosaic.gap),
                                      y: Double(row) * pitch,
                                      width: grid.unit, height: pitch - WidgetMosaic.gap)
                    let frame = Path(roundedRect: rect.insetBy(dx: 1, dy: 1), cornerRadius: 16)
                    context.fill(frame, with: .color(Color.brand.opacity(0.025)))
                    context.stroke(frame, with: .color(Color.brand.opacity(0.26)),
                                   style: StrokeStyle(lineWidth: 1, dash: [4, 5]))
                    let center = Path(ellipseIn: CGRect(x: rect.midX - 2.5, y: rect.midY - 2.5, width: 5, height: 5))
                    context.fill(center, with: .color(Color.brand.opacity(0.30)))
                }
            }
        }.accessibilityHidden(true)
    }
}
