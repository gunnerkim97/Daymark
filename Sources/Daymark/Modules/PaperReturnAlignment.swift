import DaymarkCore
import SwiftUI

/// Fine adjustment remains subject to the same optical tests. Picking an
/// arbitrary part of the picture can never select a page or a task.
struct PaperReturnAlignment: View {
    let raster: PaperRaster
    let align: ([CGPoint]) -> Void
    private let original: CGImage?

    init(raster: PaperRaster, align: @escaping ([CGPoint]) -> Void) {
        self.raster = raster
        self.align = align
        original = PaperReturnFile.bitmap(raster.pixels, width: raster.width, height: raster.height)
    }

    @State private var points: [Int: CGPoint] = [:]
    @State private var active = 0
    @FocusState private var focus: Bool
    private let names = ["Upper left", "Upper right", "Lower right", "Lower left"]

    var body: some View {
        if let original {
            HStack(spacing: 16) {
                canvas(original).focusable().focused($focus)
                    .onMoveCommand(perform: nudge)
                    .accessibilityLabel("Scan with four targets")
                    .accessibilityHint("Arrow keys fine-tune the selected target")
                VStack(alignment: .leading, spacing: 9) {
                    Text("Click the center of a target, then choose Next. Follow the corners in printed order.")
                        .font(.callout).fixedSize(horizontal: false, vertical: true)
                    Picker("Adjust", selection: $active) {
                        ForEach(0..<4, id: \.self) { index in Text("\(index + 1)  \(names[index])").tag(index) }
                    }.labelsHidden()
                    HStack(spacing: 14) {
                        loupe(original)
                        VStack(spacing: 1) {
                            IconButton("Up one pixel", "arrow.up") { nudge(.up) }
                            HStack(spacing: 0) {
                                IconButton("Left one pixel", "arrow.left") { nudge(.left) }
                                IconButton("Right one pixel", "arrow.right") { nudge(.right) }
                            }
                            IconButton("Down one pixel", "arrow.down") { nudge(.down) }
                        }.disabled(points[active] == nil)
                    }
                    Text("Center the cross on the dark dot. Use the arrows to adjust.")
                        .font(.caption).foregroundStyle(.mutedInk).fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Next") { active = (active + 1) % 4 }
                        Spacer()
                        Button("Check \(points.count)/4") { align((0..<4).compactMap { points[$0] }) }
                            .disabled(points.count != 4).buttonStyle(.borderedProminent)
                    }
                }.frame(width: 204)
            }.padding(.horizontal, 18).padding(.vertical, 12)
        }
    }

    private func canvas(_ image: CGImage) -> some View {
        GeometryReader { area in
            let scale = min(area.size.width / CGFloat(image.width), area.size.height / CGFloat(image.height))
            let w = CGFloat(image.width) * scale, h = CGFloat(image.height) * scale
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1).resizable().frame(width: w, height: h)
                ForEach(0..<4, id: \.self) { index in
                    if let point = points[index] {
                        ZStack {
                            Circle().strokeBorder(active == index ? Color.coral : .brand, lineWidth: 2).frame(width: 16, height: 16)
                            Text("\(index + 1)").font(.caption.bold()).foregroundStyle(.white)
                                .frame(width: 15, height: 15).background(.brand, in: Circle())
                                .offset(y: point.y > CGFloat(image.height) / 2 ? -15 : 15)
                        }.position(x: point.x * scale, y: point.y * scale)
                    }
                }
            }.frame(width: w, height: h).contentShape(Rectangle())
                .overlay {
                    // CanvasPad reports flipped, view-local coordinates
                    // for both short taps and continuous pen movements.
                    CanvasPad(card: true) { input in
                        switch input {
                        case .click(let point, _): place(point, scale: scale)
                        case .drag(let start, let offset, _):
                            place(CGPoint(x: start.x + offset.width, y: start.y + offset.height), scale: scale)
                        default: break
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func place(_ point: CGPoint, scale: CGFloat) {
        guard scale > 0 else { return }
        points[active] = bounded(CGPoint(x: point.x / scale, y: point.y / scale))
        focus = true
    }

    private func loupe(_ image: CGImage) -> some View {
        ZStack {
            if let point = points[active] {
                Image(decorative: image, scale: 1).resizable().interpolation(.none)
                    .frame(width: CGFloat(image.width) * 1.8, height: CGFloat(image.height) * 1.8)
                    .offset(x: (CGFloat(image.width) / 2 - point.x) * 1.8, y: (CGFloat(image.height) / 2 - point.y) * 1.8)
                Group {
                    Rectangle().frame(width: 20, height: 1)
                    Rectangle().frame(width: 1, height: 20)
                }.foregroundStyle(.coral)
            } else {
                Image(systemName: "scope").font(.title).foregroundStyle(.mutedInk)
            }
        }.frame(width: 86, height: 86)
            .background(.paper).clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.line))
    }

    private func bounded(_ point: CGPoint) -> CGPoint {
        CGPoint(x: min(max(0, point.x), CGFloat(raster.width - 1)), y: min(max(0, point.y), CGFloat(raster.height - 1)))
    }

    private func nudge(_ direction: MoveCommandDirection) {
        var point = points[active] ?? CGPoint(x: CGFloat(raster.width) * (active == 0 || active == 3 ? 0.08 : 0.92),
                                             y: CGFloat(raster.height) * (active < 2 ? 0.08 : 0.92))
        switch direction {
        case .left: point.x -= 1
        case .right: point.x += 1
        case .up: point.y -= 1
        case .down: point.y += 1
        @unknown default: return
        }
        points[active] = bounded(point)
    }
}
